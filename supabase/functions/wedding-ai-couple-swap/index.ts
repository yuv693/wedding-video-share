import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,apikey,content-type,x-client-info","Access-Control-Allow-Methods":"POST,OPTIONS","Cache-Control":"no-store"};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
const b64=(s:string)=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const unhex=(s:string)=>Uint8Array.from((s.match(/.{1,2}/g)??[]).map(x=>parseInt(x,16)));
const MAX_VIDEO=200*1024*1024;
const MAX_IMAGE=10*1024*1024;

function admin(){
 const url=Deno.env.get("SUPABASE_URL");
 let key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")??Deno.env.get("SERVICE_ROLE_KEY");
 const raw=Deno.env.get("SUPABASE_SECRET_KEYS");
 if(!key&&raw){try{key=JSON.parse(raw).default}catch{}}
 if(!url||!key)throw new Error("BACKEND_CONFIG");
 return createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
}

async function driveContext(a:any,owner:string){
 const clientId=Deno.env.get("GOOGLE_CLIENT_ID"),clientSecret=Deno.env.get("GOOGLE_CLIENT_SECRET"),encryptionKey=Deno.env.get("GOOGLE_TOKEN_ENCRYPTION_KEY");
 if(!clientId||!clientSecret||!encryptionKey)throw new Error("GOOGLE_OAUTH_NOT_CONFIGURED");
 const {data,error}=await a.rpc("gdrive_connection_get",{p_customer_id:owner});
 const row=Array.isArray(data)?data[0]:null;
 if(error||!row?.encrypted_refresh_token_hex)throw new Error("GOOGLE_DRIVE_NOT_CONNECTED");
 const keyBytes=b64(encryptionKey);
 if(keyBytes.length!==32)throw new Error("GOOGLE_ENCRYPTION_KEY_INVALID");
 const packed=unhex(row.encrypted_refresh_token_hex);
 const key=await crypto.subtle.importKey("raw",keyBytes,{name:"AES-GCM"},false,["decrypt"]);
 const plain=await crypto.subtle.decrypt({name:"AES-GCM",iv:packed.slice(0,12)},key,packed.slice(12));
 const refresh=new TextDecoder().decode(plain);
 const response=await fetch("https://oauth2.googleapis.com/token",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams({client_id:clientId,client_secret:clientSecret,refresh_token:refresh,grant_type:"refresh_token"})});
 const token=await response.json();
 if(!response.ok||!token.access_token)throw new Error("GOOGLE_TOKEN_REFRESH_FAILED");
 return {token:token.access_token as string,email:String(row.google_account_email??""),folderId:row.google_drive_folder_id??null};
}
async function driveFetch(url:string,token:string,init:RequestInit={}){
 const headers=new Headers(init.headers);headers.set("Authorization","Bearer "+token);
 return fetch(url,{...init,headers});
}
async function downloadCustomerDriveFile(a:any,editorId:string,projectId:string,owner:string,fileId:string,drive:any,maxBytes:number,kind:"video"|"image"){
 const {data:asset,error}=await a.from("wedding_editor_media_assets")
  .select("drive_file_id,original_filename,mime_type,file_size_bytes,media_kind")
  .eq("editor_project_id",editorId).eq("project_id",projectId).eq("owner_customer_id",owner)
  .eq("drive_file_id",fileId).is("deleted_at",null).maybeSingle();
 if(error||!asset)throw new Error("DRIVE_MEDIA_NOT_FOUND");
 if(asset.media_kind!==kind||Number(asset.file_size_bytes)>maxBytes)throw new Error("DRIVE_MEDIA_INVALID");
 const metaResponse=await driveFetch("https://www.googleapis.com/drive/v3/files/"+encodeURIComponent(fileId)+"?fields=id,name,mimeType,size,trashed,owners(emailAddress)",drive.token);
 const meta=await metaResponse.json();
 if(!metaResponse.ok||meta.trashed||String(meta.size)!==String(asset.file_size_bytes)||
   !Array.isArray(meta.owners)||!meta.owners.some((o:any)=>String(o.emailAddress).toLowerCase()===drive.email.toLowerCase()))throw new Error("DRIVE_FILE_NOT_VERIFIED");
 const response=await driveFetch("https://www.googleapis.com/drive/v3/files/"+encodeURIComponent(fileId)+"?alt=media",drive.token);
 if(!response.ok)throw new Error("DRIVE_MEDIA_DOWNLOAD_FAILED");
 const bytes=new Uint8Array(await response.arrayBuffer());
 if(bytes.byteLength>maxBytes||String(bytes.byteLength)!==String(asset.file_size_bytes))throw new Error("DRIVE_MEDIA_SIZE_MISMATCH");
 return {bytes,mime:String(meta.mimeType),name:String(meta.name)};
}
async function uploadResultToCustomerDrive(a:any,editorId:string,projectId:string,owner:string,jobId:string,bytes:Uint8Array,drive:any){
 const name="wedding-couple-reel-"+jobId+".mp4",mime="video/mp4";
 const metadata:any={name,mimeType:mime};if(drive.folderId)metadata.parents=[drive.folderId];
 const init=await driveFetch("https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=id,name,mimeType,size,owners(emailAddress)",drive.token,{
  method:"POST",headers:{"Content-Type":"application/json; charset=UTF-8","X-Upload-Content-Type":mime,"X-Upload-Content-Length":String(bytes.byteLength)},body:JSON.stringify(metadata)
 });
 const uploadUrl=init.headers.get("Location");
 if(!init.ok||!uploadUrl||!uploadUrl.startsWith("https://www.googleapis.com/"))throw new Error("DRIVE_RESULT_UPLOAD_INIT_FAILED");
 const put=await fetch(uploadUrl,{method:"PUT",headers:{"Content-Type":mime,"Content-Length":String(bytes.byteLength),"Content-Range":"bytes 0-"+(bytes.byteLength-1)+"/"+bytes.byteLength},body:bytes});
 if(!put.ok)throw new Error("DRIVE_RESULT_UPLOAD_FAILED");
 const uploaded=await put.json();
 const fileId=String(uploaded.id??"");
 if(!fileId)throw new Error("DRIVE_RESULT_UPLOAD_FAILED");
 const verify=await driveFetch("https://www.googleapis.com/drive/v3/files/"+encodeURIComponent(fileId)+"?fields=id,name,mimeType,size,owners(emailAddress),trashed",drive.token);
 const meta=await verify.json();
 if(!verify.ok||meta.trashed||String(meta.size)!==String(bytes.byteLength)||meta.name!==name||meta.mimeType!==mime||
  !Array.isArray(meta.owners)||!meta.owners.some((o:any)=>String(o.emailAddress).toLowerCase()===drive.email.toLowerCase()))throw new Error("DRIVE_RESULT_NOT_VERIFIED");
 const {error}=await a.from("wedding_editor_media_assets").insert({
  editor_project_id:editorId,project_id:projectId,owner_customer_id:owner,drive_file_id:fileId,
  original_filename:name,mime_type:mime,file_size_bytes:bytes.byteLength,media_kind:"video"
 });
 if(error)throw new Error("DRIVE_RESULT_INDEX_FAILED");
 return fileId;
}
async function uploadToVidMage(apiKey:string,capability:string,parameter:string,fileName:string,contentType:string,bytes:Uint8Array){
 const meta=await fetch("https://vidmage.ai/api/v1/files/upload",{
  method:"POST",headers:{"Authorization":"Bearer "+apiKey,"Content-Type":"application/json"},
  body:JSON.stringify({capability,parameter,fileName,localPath:fileName,contentType,fileSize:bytes.byteLength})
 });
 const m=await meta.json();
 if(!meta.ok||!m.uploadUrl||!m.fileUrl)throw new Error("PROVIDER_UPLOAD_INIT_FAILED");
 const headers:Record<string,string>={};
 if(m.headers&&typeof m.headers==="object")for(const [k,v] of Object.entries(m.headers))headers[k]=String(v);
 const put=await fetch(m.uploadUrl,{method:"PUT",headers,body:bytes});
 if(!put.ok)throw new Error("PROVIDER_MEDIA_TRANSFER_FAILED");
 return String(m.fileUrl);
}

Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return json({error:"POST_REQUIRED"},405);
 const auth=req.headers.get("Authorization")??"",jwt=auth.replace(/^Bearer\\s+/i,"");
 if(!jwt||jwt===auth)return json({error:"AUTH_REQUIRED"},401);
 let body:any;try{body=await req.json()}catch{return json({error:"INVALID_JSON"},400)}
 const a=admin(),{data:ud,error:ue}=await a.auth.getUser(jwt),user=ud?.user;
 if(ue||!user)return json({error:"INVALID_SESSION"},401);
 const apiKey=Deno.env.get("VIDMAGE_API_KEY");
 if(!apiKey)return json({error:"AI_PROVIDER_NOT_CONFIGURED"},503);
 const action=String(body.action??"");
 if(action==="submit"){
  const projectId=String(body.projectId??""),editorId=String(body.editorProjectId??"");
  const templateId=String(body.templateDriveFileId??""),brideId=String(body.brideDriveFileId??""),groomId=String(body.groomDriveFileId??"");
  if(!/^[0-9a-f-]{36}$/i.test(projectId)||!/^[0-9a-f-]{36}$/i.test(editorId)||
   !templateId||!brideId||!groomId||body.brideConsent!==true||body.groomConsent!==true)return json({error:"CONSENT_AND_DRIVE_INPUTS_REQUIRED"},400);
  const {data:project}=await a.from("wedding_projects").select("id,owner_customer_id").eq("id",projectId).maybeSingle();
  if(!project)return json({error:"PROJECT_NOT_FOUND"},404);
  if(project.owner_customer_id!==user.id)return json({error:"PROJECT_OWNER_ONLY"},403);
  const {data:editor}=await a.from("wedding_editor_projects").select("id,project_id,owner_customer_id").eq("id",editorId).eq("project_id",projectId).eq("owner_customer_id",user.id).maybeSingle();
  if(!editor)return json({error:"EDITOR_PROJECT_NOT_FOUND"},404);
  const drive=await driveContext(a,user.id);
  const [video,bride,groom]=await Promise.all([
   downloadCustomerDriveFile(a,editorId,projectId,user.id,templateId,drive,MAX_VIDEO,"video"),
   downloadCustomerDriveFile(a,editorId,projectId,user.id,brideId,drive,MAX_IMAGE,"image"),
   downloadCustomerDriveFile(a,editorId,projectId,user.id,groomId,drive,MAX_IMAGE,"image")
  ]);
  if(!video.mime.startsWith("video/")||!bride.mime.startsWith("image/")||!groom.mime.startsWith("image/"))return json({error:"DRIVE_MEDIA_TYPE_INVALID"},400);
  const {data:job,error:je}=await a.from("wedding_ai_couple_swap_jobs").insert({
   project_id:projectId,owner_customer_id:user.id,editor_project_id:editorId,
   template_drive_file_id:templateId,bride_drive_file_id:brideId,groom_drive_file_id:groomId,
   bride_consent:true,groom_consent:true,status:"uploading"
  }).select("id").single();
  if(je||!job)return json({error:"JOB_CREATE_FAILED"},500);
  try{
   const [videoUrl,brideUrl,groomUrl]=await Promise.all([
    uploadToVidMage(apiKey,"multiple-face-swap-video","targetVideoUrl",video.name,video.mime,video.bytes),
    uploadToVidMage(apiKey,"multiple-face-swap-video","referenceFaceImageUrl",bride.name,bride.mime,bride.bytes),
    uploadToVidMage(apiKey,"multiple-face-swap-video","referenceFaceImageUrl",groom.name,groom.mime,groom.bytes)
   ]);
   const submit=await fetch("https://vidmage.ai/api/v1/multiple-face-swap-video/submit",{
    method:"POST",headers:{"Authorization":"Bearer "+apiKey,"Content-Type":"application/json","Idempotency-Key":job.id},
    body:JSON.stringify({targetVideoUrl:videoUrl,faceMappings:[{referenceFaceImageUrl:brideUrl},{referenceFaceImageUrl:groomUrl}]})
   });
   const result=await submit.json();
   if(!submit.ok||result.success!==true||!result.taskId)throw new Error("PROVIDER_SUBMIT_FAILED");
   await a.from("wedding_ai_couple_swap_jobs").update({provider_task_id:result.taskId,status:"processing",updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({ok:true,jobId:job.id,status:"processing",provider:"VidMage",creditsRequired:result.creditsRequired??null});
  }catch(e){
   const code=e instanceof Error?e.message:"SUBMISSION_FAILED";
   await a.from("wedding_ai_couple_swap_jobs").update({status:"failed",error_code:code,updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({error:"FACE_SWAP_SUBMISSION_FAILED"},503);
  }
 }
 if(action==="status"){
  const jobId=String(body.jobId??"");
  if(!/^[0-9a-f-]{36}$/i.test(jobId))return json({error:"INVALID_JOB"},400);
  const {data:job}=await a.from("wedding_ai_couple_swap_jobs").select("*").eq("id",jobId).eq("owner_customer_id",user.id).maybeSingle();
  if(!job)return json({error:"JOB_NOT_FOUND"},404);
  if(job.status==="ready"&&job.result_drive_file_id)return json({jobId,status:"ready",resultDriveFileId:job.result_drive_file_id});
  if(!job.provider_task_id)return json({jobId,status:job.status,error:job.error_code});
  const q=await fetch("https://vidmage.ai/api/v1/multiple-face-swap-video/query",{
   method:"POST",headers:{"Authorization":"Bearer "+apiKey,"Content-Type":"application/json"},
   body:JSON.stringify({taskId:job.provider_task_id})
  });
  const state=await q.json();
  if(!q.ok||state.success!==true)return json({error:"PROVIDER_STATUS_FAILED"},502);
  const data=state.data??state,s=String(data.status??state.status??"").toLowerCase();
  if(s==="needs_input"){
   await a.from("wedding_ai_couple_swap_jobs").update({status:"needs_face_selection",updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({jobId,status:"needs_face_selection",previews:Array.isArray(data.previews)?data.previews:[]});
  }
  if(["failed","error","cancelled","canceled"].includes(s)){
   await a.from("wedding_ai_couple_swap_jobs").update({status:"failed",error_code:"PROVIDER_PROCESSING_FAILED",updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({jobId,status:"failed"});
  }
  const videoUrl=data.videoUrl??state.videoUrl??data.result?.videoUrl;
  if(["completed","success","succeeded"].includes(s)&&typeof videoUrl==="string"&&videoUrl.length>0){
   const output=await fetch(videoUrl);if(!output.ok)throw new Error("RESULT_DOWNLOAD_FAILED");
   const bytes=new Uint8Array(await output.arrayBuffer());
   if(bytes.byteLength>MAX_VIDEO)throw new Error("RESULT_TOO_LARGE");
   const drive=await driveContext(a,user.id);
   const resultDriveFileId=await uploadResultToCustomerDrive(a,job.editor_project_id,job.project_id,user.id,job.id,bytes,drive);
   await a.from("wedding_ai_couple_swap_jobs").update({status:"ready",result_drive_file_id:resultDriveFileId,updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({jobId,status:"ready",resultDriveFileId});
  }
  return json({jobId,status:"processing",providerStatus:s});
 }
 return json({error:"INVALID_ACTION"},400);
});
