import webpush from "npm:web-push@3.6.7";
import {createECDH} from "node:crypto";
import {allowedEndpoint, notification} from "./rules.ts";

type Job = {job_id:number,user_id:string,endpoint:string,p256dh:string,auth_key:string,event_kind:string,event_key:string,claim_id:string,expires_at:string};
const env = (key:string) => Deno.env.get(key) ?? "";
function reply(status:number, body:unknown) {
  return Response.json(body,{status,headers:{"Cache-Control":"no-store"}});
}
async function db(path:string, method="GET", body?:unknown) {
  const key=env("SUPABASE_SERVICE_ROLE_KEY");
  const response=await fetch(env("SUPABASE_URL")+"/rest/v1/"+path,{
    method,headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},
    body:body===undefined?undefined:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(8000)
  });
  if(!response.ok)throw new Error("database_unavailable");
  const raw=await response.text();return raw?JSON.parse(raw):null;
}
async function finish(job:Job,result:string) {
  await db("rpc/miau_web_push_finish","POST",{p_job:job.job_id,p_claim:job.claim_id,p_result:result});
}
async function send(job:Job,vapidDetails:{subject:string,publicKey:string,privateKey:string}) {
  const endpoint=allowedEndpoint(job.endpoint);
  if(!endpoint || !/^[A-Za-z0-9_-]{87}$/.test(job.p256dh)||! /^[A-Za-z0-9_-]{22}$/.test(job.auth_key)) {
    await finish(job,"failed");return "failed";
  }
  // Re-check registration and lease immediately before external delivery.
  const q=new URLSearchParams({job_id:"eq."+job.job_id,claim_id:"eq."+job.claim_id,state:"eq.sending",select:"job_id,destination"});
  const current=await db("miau_web_push_jobs?"+q);
  if(!Array.isArray(current)||current.length!==1)return "cancelled";
  let status=0;
  try {
    const ttl=Math.min(900,Math.max(0,Math.floor((Date.parse(job.expires_at)-Date.now())/1000)));
    if(!ttl){await finish(job,"failed");return "failed";}
    const details=webpush.generateRequestDetails({endpoint:endpoint.href,keys:{p256dh:job.p256dh,auth:job.auth_key}},JSON.stringify(notification(job.event_kind,job.event_key,current[0].destination)),{vapidDetails,TTL:ttl,urgency:"normal"});
    const response=await fetch(endpoint.href,{method:details.method,headers:details.headers as HeadersInit,
      body:details.body ? new Uint8Array(details.body):undefined,redirect:"error",signal:AbortSignal.timeout(8000)});
    status=response.status;
    await response.body?.cancel();
  } catch { status=0; }
  if(status===404||status===410) {
    const params=new URLSearchParams({user_id:"eq."+job.user_id,app_id:"eq.miauboxd",endpoint:"eq."+job.endpoint,p256dh:"eq."+job.p256dh,auth_key:"eq."+job.auth_key});
    await db("miau_web_push_devices?"+params,"DELETE");
    return "expired";
  }
  const result=status>=200&&status<300?"sent":status===0||status===429||status>=500?"retry":"failed";
  await finish(job,result);return result;
}
Deno.serve(async request=>{
  const token=env("MIAU_WEB_PUSH_DISPATCH_TOKEN");
  const provided=request.headers.get("Authorization")??"";
  const expected="Bearer "+token;
  let mismatch=provided.length^expected.length;
  for(let i=0;i<expected.length;i++)mismatch|=(provided.charCodeAt(i)||0)^expected.charCodeAt(i);
  if(request.method!=="POST"||! /^[a-f0-9]{64}$/.test(token)||mismatch!==0)return reply(403,{error:"forbidden"});
  const vapidDetails={subject:env("MIAU_WEB_PUSH_SUBJECT"),publicKey:env("MIAU_WEB_PUSH_PUBLIC_KEY"),privateKey:env("MIAU_WEB_PUSH_PRIVATE_KEY")};
  const check=request.headers.get("X-Miau-Check")==="readiness";
  const validSubject=/^mailto:[^\s@]+@[^\s@]+$/.test(vapidDetails.subject);
  const validPublic=/^[A-Za-z0-9_-]{87}$/.test(vapidDetails.publicKey);
  const validPrivate=/^[A-Za-z0-9_-]{43}$/.test(vapidDetails.privateKey);
  if(!validSubject||!validPublic||!validPrivate)return reply(503,check?{error:"configuration",validSubject,validPublic,validPrivate}:{error:"configuration"});
  let keyMatches=false;
  try {
    const ecdh=createECDH("prime256v1");
    const decode=(value:string)=>Uint8Array.from(atob(value.replace(/-/g,"+").replace(/_/g,"/").padEnd(Math.ceil(value.length/4)*4,"=")),c=>c.charCodeAt(0));
    ecdh.setPrivateKey(decode(vapidDetails.privateKey));
    const actual=ecdh.getPublicKey();
    const configured=decode(vapidDetails.publicKey);
    keyMatches=actual.length===configured.length&&actual.every((byte,i)=>byte===configured[i]);
  }catch{return reply(503,{error:"key_validation"});}
  if(!keyMatches)return reply(503,{error:"key_mismatch"});
  if(request.headers.get("X-Miau-Check")==="readiness"){
    return reply(200,{ready:true,enabled:env("MIAU_WEB_PUSH_ENABLED")==="true",
      publicKeyMatches:request.headers.get("X-Miau-Public-Key")===vapidDetails.publicKey});
  }
  if(env("MIAU_WEB_PUSH_ENABLED")!=="true")return reply(503,{error:"disabled"});
  try {
    await db("rpc/miau_web_push_collect_social","POST",{});
    const jobs=await db("rpc/miau_web_push_claim","POST",{p_limit:10}) as Job[];
    const counts:Record<string,number>={};
    // Two concurrent sends at most. No endpoints, tokens or payloads in logs.
    for(let i=0;i<jobs.length;i+=2) {
      const results=await Promise.all(jobs.slice(i,i+2).map(job=>send(job,vapidDetails).catch(()=>"deferred")));
      for(const result of results)counts[result]=(counts[result]??0)+1;
    }
    return reply(200,{claimed:jobs.length,counts});
  }catch{return reply(503,{error:"temporarily_unavailable"});}
});
