import { createClient } from "npm:@supabase/supabase-js@2";
const cors = {"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,apikey,content-type,x-client-info","Access-Control-Allow-Methods":"POST,OPTIONS","Cache-Control":"no-store"};
const json=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
function admin(){
 const url=Deno.env.get("SUPABASE_URL");
 let key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")??Deno.env.get("SERVICE_ROLE_KEY");
 const raw=Deno.env.get("SUPABASE_SECRET_KEYS");
 if(!key&&raw){try{key=JSON.parse(raw).default}catch{}}
 if(!url||!key)throw new Error("BACKEND_CONFIG");
 return createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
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
  const projectId=String(body.projectId??""),templatePath=String(body.templatePath??""),bridePath=String(body.brideImagePath??""),groomPath=String(body.groomImagePath??"");
  if(!/^[0-9a-f-]{36}$/i.test(projectId)||!templatePath||!bridePath||!groomPath||body.brideConsent!==true||body.groomConsent!==true)return json({error:"CONSENT_AND_INPUTS_REQUIRED"},400);
  const {data:project}=await a.from("wedding_projects").select("id,owner_customer_id").eq("id",projectId).maybeSingle();
  if(!project)return json({error:"PROJECT_NOT_FOUND"},404);
  let allowed=project.owner_customer_id===user.id;
  if(!allowed){const {data:member}=await a.from("wedding_project_invitations").select("id").eq("project_id",projectId).eq("invitee_user_id",user.id).eq("status","accepted").eq("can_edit",true).gt("expires_at",new Date().toISOString()).maybeSingle();allowed=!!member;}
  if(!allowed)return json({error:"PROJECT_ACCESS_DENIED"},403);
  const prefix=user.id+"/";
  if(![templatePath,bridePath,groomPath].every(p=>p.startsWith(prefix)&&!p.includes("..")))return json({error:"INVALID_MEDIA_PATH"},400);
  const {data:job,error:je}=await a.from("wedding_ai_couple_swap_jobs").insert({
   project_id:projectId,owner_customer_id:project.owner_customer_id,template_video_path:templatePath,
   bride_image_path:bridePath,groom_image_path:groomPath,bride_consent:true,groom_consent:true,status:"uploading"
  }).select("id").single();
  if(je||!job)return json({error:"JOB_CREATE_FAILED"},500);
  try{
   const paths=[templatePath,bridePath,groomPath];
   const signed=await Promise.all(paths.map(async path=>{
    const {data,error}=await a.storage.from("wedding-ai-couple-swap").createSignedUrl(path,3600);
    if(error||!data?.signedUrl)throw new Error("INPUT_SIGNING_FAILED");
    return data.signedUrl;
   }));
   const files=await Promise.all(signed.map(async url=>{
    const r=await fetch(url);if(!r.ok)throw new Error("INPUT_DOWNLOAD_FAILED");
    const len=Number(r.headers.get("content-length")??0);
    if(len>200*1024*1024)throw new Error("INPUT_TOO_LARGE");
    return new Uint8Array(await r.arrayBuffer());
   }));
   if(files[0].byteLength>200*1024*1024||files[1].byteLength>10*1024*1024||files[2].byteLength>10*1024*1024)throw new Error("INPUT_TOO_LARGE");
   const [videoUrl,brideUrl,groomUrl]=await Promise.all([
    uploadToVidMage(apiKey,"multiple-face-swap-video","targetVideoUrl","wedding-template.mp4","video/mp4",files[0]),
    uploadToVidMage(apiKey,"multiple-face-swap-video","referenceFaceImageUrl","bride.jpg","image/jpeg",files[1]),
    uploadToVidMage(apiKey,"multiple-face-swap-video","referenceFaceImageUrl","groom.jpg","image/jpeg",files[2])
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
   return json({error:code==="AI_PROVIDER_NOT_CONFIGURED"?code:"FACE_SWAP_SUBMISSION_FAILED"},503);
  }
 }
 if(action==="status"){
  const jobId=String(body.jobId??"");
  if(!/^[0-9a-f-]{36}$/i.test(jobId))return json({error:"INVALID_JOB"},400);
  const {data:job}=await a.from("wedding_ai_couple_swap_jobs").select("*").eq("id",jobId).eq("owner_customer_id",user.id).maybeSingle();
  if(!job)return json({error:"JOB_NOT_FOUND"},404);
  if(!job.provider_task_id)return json({jobId,status:job.status,error:job.error_code});
  const q=await fetch("https://vidmage.ai/api/v1/multiple-face-swap-video/query",{
   method:"POST",headers:{"Authorization":"Bearer "+apiKey,"Content-Type":"application/json"},
   body:JSON.stringify({taskId:job.provider_task_id})
  });
  const state=await q.json();
  if(!q.ok||state.success!==true)return json({error:"PROVIDER_STATUS_FAILED"},502);
  const data=state.data??state;\n  const s=String(data.status??"").toLowerCase();
  if(s==="needs_input"){
   await a.from("wedding_ai_couple_swap_jobs").update({status:"needs_face_selection",updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({jobId,status:"needs_face_selection",previews:data.previews??[]});
  }
  if(["failed","error","cancelled","canceled"].includes(s)){
   await a.from("wedding_ai_couple_swap_jobs").update({status:"failed",error_code:"PROVIDER_PROCESSING_FAILED",updated_at:new Date().toISOString()}).eq("id",job.id);
   return json({jobId,status:"failed"});
  }
  const videoUrl=state.data?.videoUrl;
  if(s==="COMPLETED"&&typeof videoUrl==="string"){
   const output=await fetch(videoUrl);if(!output.ok)throw new Error("RESULT_DOWNLOAD_FAILED");
   const bytes=new Uint8Array(await output.arrayBuffer());
   if(bytes.byteLength>200*1024*1024)throw new Error("RESULT_TOO_LARGE");
   const path=user.id+"/"+job.project_id+"/"+job.id+"/result.mp4";
   const {error:up}=await a.storage.from("wedding-ai-couple-swap").upload(path,bytes,{contentType:"video/mp4",upsert:true});
   if(up)throw new Error("RESULT_STORAGE_FAILED");
   await a.from("wedding_ai_couple_swap_jobs").update({status:"ready",result_storage_path:path,updated_at:new Date().toISOString()}).eq("id",job.id);
   const {data:signed}=await a.storage.from("wedding-ai-couple-swap").createSignedUrl(path,3600);
   return json({jobId,status:"ready",videoUrl:signed?.signedUrl??null});
  }
  return json({jobId,status:"processing",providerStatus:s});
 }
 return json({error:"INVALID_ACTION"},400);
});
