function safeFilename(value) {
  const cleaned = String(value || "wedding-video").replace(/[\\r\\n"]/g, "_").replace(/[^\\w. ()-]/g, "_").slice(0, 180);
  return cleaned || "wedding-video";
}
async function control(env, payload) {
  if (!env.DOWNLOAD_WORKER_SECRET) throw new Error("DOWNLOAD_WORKER_SECRET_MISSING");
  const response = await fetch("https://mnaswhizatnwfwmjmtvm.supabase.co/functions/v1/wedding-share", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "apikey": "sb_publishable_BwuKkASTfQuapaf1vnIAig_6sR9AGpW",
      "x-download-worker-secret": env.DOWNLOAD_WORKER_SECRET
    },
    body: JSON.stringify(payload)
  });
  const data = await response.json().catch(() => null);
  if (!response.ok || !data || data.ok === false) throw new Error(data?.error || "DOWNLOAD_CONTROL_REQUEST_FAILED");
  return data;
}
function page(token, error = "", videos = null, pin = "") {
  const safeToken = encodeURIComponent(token);
  const esc = value => String(value ?? "").replace(/[&<>"']/g, c => ({ "&":"&amp;", "<":"&lt;", ">":"&gt;", '"':"&quot;", "'":"&#39;" }[c]));
  const bytes = value => { const n=Number(value)||0; return n>=1073741824?(n/1073741824).toFixed(2)+" GB":n>=1048576?(n/1048576).toFixed(1)+" MB":Math.round(n/1024)+" KB"; };
  const message = error ? '<p class="error">' + esc(error) + '</p>' : "";
  let content = "";
  if (videos) {
    const completed = videos.filter(v => v.completed === true).length;
    const allDone = videos.length > 0 && completed === videos.length;
    content = '<p>Your private wedding videos are ready. Download them one by one.</p>' +
      '<p class="size">Completed: <b>'+completed+' / '+videos.length+'</b></p><div class="videos">' +
      videos.map((v,i) => '<div class="video"><b>'+(i+1)+'. '+esc(v.filename)+'</b><p class="size">'+bytes(v.expectedBytes)+'</p>' +
        (v.completed ? '<p style="color:#16794b;font-weight:bold">✓ Download transfer completed</p>' :
        '<form method="POST" action="/?token='+safeToken+'"><input type="hidden" name="pin" value="'+esc(pin)+'"><input type="hidden" name="videoId" value="'+esc(v.id)+'"><button class="btn" type="submit">Download this video</button></form>') +
        '</div>').join("") +
      '</div><p class="small">'+(allDone ? 'All videos have been transferred. This share link is now blocked.' : 'If a transfer is interrupted, return to the link and enter the same password again. The link remains active until every video is transferred.')+'</p>';
  } else {
    content = '<p>Enter the 6-digit download password shared with you by the sender.</p><form method="POST" action="/?token='+safeToken+'"><input class="pin" name="pin" type="text" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" minlength="6" placeholder="••••••" autocomplete="one-time-code" required><button class="btn" type="submit">Verify & View Videos</button></form>';
  }
  return '<!doctype html><html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Wedding Video Share</title><style>*{box-sizing:border-box}body{margin:0;min-height:100vh;background:#f7f1eb;color:#33252a;font-family:Arial,sans-serif;display:grid;place-items:center;padding:20px}.card{background:white;width:min(100%,480px);padding:30px;border-radius:22px;box-shadow:0 12px 40px #45202a18;text-align:center}.heart{font-size:34px;color:#6f2438}h1{font-size:24px;color:#6f2438;margin:12px 0}p{line-height:1.5;color:#66575b}.pin{width:100%;padding:16px;border:1px solid #d8c7c3;border-radius:12px;font-size:25px;text-align:center;letter-spacing:10px;margin:12px 0}.btn{width:100%;border:0;background:#6f2438;color:white;padding:14px;border-radius:12px;font-size:15px;font-weight:bold}.error{color:#b42318;font-size:14px}.videos{text-align:left}.video{border:1px solid #eadfd9;border-radius:14px;padding:14px;margin:12px 0}.size,.small{font-size:12px;color:#88777b;margin:6px 0 12px}.small{text-align:center;margin-top:18px}</style><body><main class="card"><div class="heart">♥</div><h1>Your wedding memories</h1>'+message+content+'<p style="font-size:11px;color:#8a7a7d;margin-top:18px">Wedding Video Share · Keep this password private</p></main></body></html>';
}
export default {
 async fetch(request, env) {
  const url = new URL(request.url);
  const token = url.searchParams.get("token") || "";
  if (!/^[a-f0-9]{64}$/.test(token)) return new Response("Invalid or expired share link.", {status:404});
  if (request.method === "GET") return new Response(page(token), {headers:{"content-type":"text/html; charset=utf-8","cache-control":"no-store","x-content-type-options":"nosniff"}});
  if (request.method !== "POST") return new Response("Method not allowed.",{status:405});
  let pin = "", videoId = "";
  try { const form = await request.formData(); pin = String(form.get("pin") || ""); videoId = String(form.get("videoId") || ""); } catch (_) {}
  if (!/^\d{6}$/.test(pin)) return new Response(page(token,"Please enter the 6-digit password."),{status:400,headers:{"content-type":"text/html; charset=utf-8","cache-control":"no-store"}});
  if (!videoId) {
    try {
      const listing = await control(env,{action:"worker_list",token,pin});
      return new Response(page(token,"",listing.videos || [],pin),{headers:{"content-type":"text/html; charset=utf-8","cache-control":"no-store","x-content-type-options":"nosniff"}});
    } catch (e) {
      const msg = String(e.message || "");
      const userMessage = msg === "PIN_INVALID_OR_LOCKED" ? "Password is incorrect or temporarily locked. Check with the sender." : "This link is invalid or the videos are unavailable.";
      return new Response(page(token,userMessage),{status:403,headers:{"content-type":"text/html; charset=utf-8","cache-control":"no-store"}});
    }
  }
  let session;
  try { session = await control(env,{action:"worker_prepare",token,pin,videoId}); }
  catch (e) {
    const msg = String(e.message || "");
    const userMessage = msg === "PIN_INVALID_OR_LOCKED" ? "Password is incorrect or temporarily locked. Check with the sender." : "This link is invalid or the video is unavailable.";
    return new Response(page(token,userMessage),{status:403,headers:{"content-type":"text/html; charset=utf-8","cache-control":"no-store"}});
  }
  const expected = Number(session.expectedBytes);
  if (!Number.isSafeInteger(expected) || expected <= 0 || expected > 40000000000) {
    await control(env,{action:"worker_complete",downloadId:session.downloadId,shareLinkId:session.shareLinkId,bytesTransferred:0,completed:false}).catch(()=>{});
    return new Response("The video size could not be verified.",{status:502});
  }
  // Probe byte-range support before opening parallel connections. Google Drive
  // documents Range support for binary files downloaded with alt=media.
  const driveUrl = "https://www.googleapis.com/drive/v3/files/"+encodeURIComponent(session.fileId)+"?alt=media";
  const authHeaders = {authorization:"Bearer "+session.googleAccessToken};
  const failSession = async () => control(env,{action:"worker_complete",downloadId:session.downloadId,shareLinkId:session.shareLinkId,bytesTransferred:0,completed:false}).catch(()=>{});
  let parallelReaders = [];
  let mode = "single";
  try {
    const probe = await fetch(driveUrl,{headers:{...authHeaders,range:"bytes=0-0"}});
    const probeRange = probe.headers.get("content-range") || "";
    if (probe.status === 206 && probeRange === `bytes 0-0/${expected}` && probe.body) {
      const probeReader = probe.body.getReader();
      const probePart = await probeReader.read();
      await probeReader.cancel().catch(()=>{});
      if (probePart.value?.byteLength === 1) {
        const connectionCount = Math.min(4, expected);
        const ranges = Array.from({length:connectionCount},(_,i)=>({
          start:Math.floor(expected*i/connectionCount),
          end:Math.floor(expected*(i+1)/connectionCount)-1
        }));
        const settled = await Promise.allSettled(ranges.map(range=>fetch(driveUrl,{
          headers:{...authHeaders,range:`bytes=${range.start}-${range.end}`}
        })));
        const responses = settled.filter(item=>item.status==="fulfilled").map(item=>item.value);
        const valid = settled.length===ranges.length && responses.length===ranges.length && responses.every((response,i)=>{
          const expectedRange = `bytes ${ranges[i].start}-${ranges[i].end}/${expected}`;
          return response.status===206 && response.headers.get("content-range")===expectedRange && !!response.body;
        });
        if (valid) {
          parallelReaders = responses.map(response=>response.body.getReader());
          mode = "parallel";
        } else {
          await Promise.all(responses.map(response=>response.body?.cancel().catch(()=>{})));
        }
      }
    } else {
      await probe.body?.cancel().catch(()=>{});
    }
  } catch (_) {
    await Promise.all(parallelReaders.map(reader=>reader.cancel().catch(()=>{})));
    parallelReaders = [];
    mode = "single";
  }

  // Fall back to one ordinary stream if the Drive file/server does not honour
  // byte ranges. Never stitch partial responses unless every range is verified.
  let singleReader = null;
  if (mode === "single") {
    let upstream;
    try {
      upstream = await fetch(driveUrl,{headers:authHeaders});
    } catch (_) {
      await failSession();
      return new Response("Google Drive could not provide the video.",{status:502});
    }
    if (!upstream.ok || !upstream.body || upstream.status !== 200) {
      await failSession();
      return new Response("Google Drive could not provide the video.",{status:502});
    }
    const upstreamLength = Number(upstream.headers.get("content-length") || 0);
    if (upstreamLength > 0 && upstreamLength !== expected) {
      await upstream.body.cancel().catch(()=>{});
      await failSession();
      return new Response("The video size did not match the saved file.",{status:502});
    }
    singleReader = upstream.body.getReader();
  }

  let transferred=0, finished=false, readerIndex=0, lastProgressBytes=0, lastProgressAt=Date.now();
  const reportProgress=async(force=false)=>{
    const now=Date.now();
    if(!force && transferred-lastProgressBytes<32*1024*1024 && now-lastProgressAt<5000)return;
    lastProgressBytes=transferred; lastProgressAt=now;
    await control(env,{action:"worker_progress",downloadId:session.downloadId,shareLinkId:session.shareLinkId,bytesTransferred:transferred}).catch(()=>{});
  };
  const finish=async(completed)=>{
    if(finished)return; finished=true;
    const result=await control(env,{action:"worker_complete",downloadId:session.downloadId,shareLinkId:session.shareLinkId,bytesTransferred:transferred,completed});
    if(completed&&result.completed!==true)throw new Error("DOWNLOAD_COMPLETION_NOT_RECORDED");
  };
  const stream=new ReadableStream({
    async pull(controller){
      try{
        while (true) {
          const reader = mode === "parallel" ? parallelReaders[readerIndex] : singleReader;
          const part=await reader.read();
          if(part.done){
            if(mode === "parallel" && readerIndex < parallelReaders.length-1) {
              readerIndex++;
              continue;
            }
            const complete=transferred===expected; await finish(complete);
            if(complete)controller.close(); else controller.error(new Error("The full video was not streamed."));
            return;
          }
          transferred+=part.value.byteLength;
          if(transferred>expected){await finish(false).catch(()=>{});controller.error(new Error("More bytes than expected."));return;}
          await reportProgress();
          controller.enqueue(part.value);
          return;
        }
      }catch(error){
        await finish(false).catch(()=>{});
        controller.error(error);
      }
    },
    async cancel(reason){
      if(singleReader) await singleReader.cancel(reason).catch(()=>{});
      await Promise.all(parallelReaders.map(reader=>reader.cancel(reason).catch(()=>{})));
      await finish(false).catch(()=>{});
    }
  });
  return new Response(stream,{status:200,headers:{
    "content-type":session.mimeType||"application/octet-stream",
    "content-length":String(expected),
    "content-disposition":'attachment; filename="'+safeFilename(session.filename)+'"',
    "cache-control":"private, no-store",
    "x-content-type-options":"nosniff",
    "x-wvs-download-mode":mode==="parallel"?"parallel-4":"single"
  }});
 }
};