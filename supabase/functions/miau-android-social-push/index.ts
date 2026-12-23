// Android FCM HTTP v1 dispatcher. All credentials remain in Edge secrets.
const env = (key: string) => Deno.env.get(key) ?? "";
const reply = (status: number, body: unknown) => Response.json(body, {
  status, headers: {"Cache-Control": "no-store"},
});
type Claim = {job_id: number; claim_id: string};
type Target = {user_id: string; device_id: string; token: string; event_key: string; kind: number; expires_at: string};
type Credentials = {project_id: string; client_email: string; private_key: string};
async function rpc(name: string, body: unknown) {
  const key = env("SUPABASE_SERVICE_ROLE_KEY");
  const response = await fetch(env("SUPABASE_URL") + "/rest/v1/rpc/" + name, {
    method: "POST", headers: {apikey: key, Authorization: "Bearer " + key, "Content-Type": "application/json"},
    body: JSON.stringify(body), redirect: "error", signal: AbortSignal.timeout(8000),
  });
  if (!response.ok) throw new Error("database");
  return await response.json();
}
function b64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}
const encode = (value: unknown) => b64url(new TextEncoder().encode(JSON.stringify(value)));
let cached: {token: string; until: number; email: string} | undefined;
async function accessToken(creds: Credentials): Promise<string> {
  const now = Math.floor(Date.now()/1000);
  if (cached && cached.email === creds.client_email && cached.until > now+120) return cached.token;
  const pem = creds.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(pem), c => c.charCodeAt(0)),
    {name: "RSASSA-PKCS1-v1_5", hash: "SHA-256"}, false, ["sign"]);
  const unsigned = encode({alg:"RS256",typ:"JWT"}) + "." + encode({
    iss:creds.client_email, scope:"https://www.googleapis.com/auth/firebase.messaging",
    aud:"https://oauth2.googleapis.com/token",iat:now,exp:now+3600,
  });
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5",key,new TextEncoder().encode(unsigned));
  const response = await fetch("https://oauth2.googleapis.com/token", {
    method:"POST", body:new URLSearchParams({grant_type:"urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion:unsigned+"."+b64url(new Uint8Array(signature))}),
    redirect:"error",signal:AbortSignal.timeout(8000),
  });
  if (!response.ok) throw new Error("oauth");
  const data = await response.json();
  if (typeof data.access_token !== "string" || !Number.isFinite(data.expires_in)) throw new Error("oauth");
  cached={token:data.access_token,until:now+data.expires_in,email:creds.client_email};
  return cached.token;
}
async function finish(job:Claim, result:string, token:string|null=null) {
  await rpc("miauboxd_android_push_finish",{p_job:job.job_id,p_claim:job.claim_id,p_result:result,p_token:token});
}
async function deliver(job: Claim, creds: Credentials, access: string) {
  const targetRpc = env("MIAU_PRICE_ALERTS_ENABLED")==="true" ? "miauboxd_android_push_target_v2" : "miauboxd_android_push_target";
  const params={p_job:job.job_id,p_claim:job.claim_id};
  const legacyTargets=await rpc(targetRpc,params) as Target[];
  if(legacyTargets.length>1 || legacyTargets.some(target=>target.kind<0||target.kind>7)){
    await finish(job,"failed");return "cancelled";
  }
  const inviteEnabled=env("MIAU_FRIEND_INVITE_PUSH_ENABLED")==="true";
  const inviteTargets=legacyTargets.length===0&&inviteEnabled
    ? await rpc("miauboxd_android_friend_invite_target",params) as Target[]
    : [];
  const activityTargets=legacyTargets.length===0&&inviteTargets.length===0&&
    env("MIAU_FRIEND_ACTIVITY_PUSH_ENABLED")==="true"
    ? await rpc("miauboxd_android_friend_activity_target",params) as Target[]
    : [];
  const juntosTargets=legacyTargets.length===0&&inviteTargets.length===0&&activityTargets.length===0&&
    env("MIAU_JUNTOS_INVITE_PUSH_ENABLED")==="true"
    ? await rpc("miauboxd_android_juntos_invite_target",params) as Target[]
    : [];
  const targets=[...legacyTargets,...inviteTargets,...activityTargets,...juntosTargets];
  const isInvite=inviteTargets.length!==0, isFriendActivity=activityTargets.length!==0;
  if(targets.length!==1){await finish(job,"failed");return "cancelled";}
  const target=targets[0];
  if(isInvite&&(target.kind!==8||!/^friend:[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(target.event_key))){
    await finish(job,"failed");return "cancelled";
  }
  if(target.kind===7 && env("MIAU_PRICE_ALERTS_ENABLED")!=="true"){await finish(job,"failed");return "cancelled";}
  if(isFriendActivity&&(target.kind!==9||
    !/^friend-activity:(activity|post|review):[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}:[0-9]{1,18}$/.test(target.event_key))){
    await finish(job,"failed");return "cancelled";
  }
  if(juntosTargets.length!==0&&(target.kind!==10||
    !/^juntos:[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}:[0-9]{1,18}$/.test(target.event_key))){
    await finish(job,"failed");return "cancelled";
  }
  // Firebase gets an opaque dedup key, never the underlying event or work identifier.
  let deliveryKey=target.event_key;
  if(isFriendActivity){
    const bytes=new TextEncoder().encode(target.user_id+":"+target.device_id+":"+target.event_key);
    deliveryKey="friends-feed:"+b64url(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes)));
  }
  const expires=Math.min(Math.floor(Date.parse(target.expires_at)/1000),Math.floor(Date.now()/1000)+900);
  const ttl=expires-Math.floor(Date.now()/1000);
  if (!(ttl>0)) { await finish(job,"failed"); return "expired"; }
  let status=0, unregistered=false;
  try {
    const response=await fetch("https://fcm.googleapis.com/v1/projects/"+creds.project_id+"/messages:send",{
      method:"POST", headers:{Authorization:"Bearer "+access,"Content-Type":"application/json"},
      body:JSON.stringify({message:{
        token:target.token,
        data:{type:"miauboxd_social",recipient:target.user_id,device:target.device_id,
          event:deliveryKey,kind:String(target.kind),expires:String(expires)},
        android:{priority:"high",ttl:ttl+"s"},
      }}),redirect:"error",signal:AbortSignal.timeout(8000),
    });
    status=response.status;
    if (status===404) {
      const body=await response.json().catch(()=>null);
      unregistered=body?.error?.details?.some((d: {errorCode?:string})=>d.errorCode==="UNREGISTERED")===true;
    } else await response.body?.cancel();
  } catch {status=0;}
  if(unregistered){await finish(job,"expired",target.token);return "invalid_token";}
  const result=status>=200&&status<300?"sent":status===0||status===401||status===429||status>=500?"retry":"failed";
  if(status===401) cached=undefined;
  await finish(job,result);return result;
}
Deno.serve(async request=>{
  const secret=env("MIAU_ANDROID_PUSH_DISPATCH_TOKEN"),provided=request.headers.get("Authorization")??"";
  const expected="Bearer "+secret;
  let diff=provided.length^expected.length;
  for(let i=0;i<expected.length;i++)diff|=(provided.charCodeAt(i)||0)^expected.charCodeAt(i);
  if(request.method!=="POST"||! /^[a-f0-9]{64}$/.test(secret)||diff!==0)return reply(403,{error:"forbidden"});
  if(env("MIAU_ANDROID_PUSH_ENABLED")!=="true")return reply(503,{error:"disabled"});
  try {
    const creds=JSON.parse(env("MIAU_FIREBASE_SERVICE_ACCOUNT")) as Credentials;
    if(!/^[a-z][a-z0-9-]{4,29}$/.test(creds.project_id)||typeof creds.client_email!=="string"||typeof creds.private_key!=="string")
      return reply(503,{error:"configuration"});
    const access=await accessToken(creds);
    if(request.headers.get("X-Miau-Check")==="readiness")return reply(200,{ready:true});
    await rpc("miauboxd_android_push_collect",{});
    if(env("MIAU_PRICE_ALERTS_ENABLED")==="true"){
      // Never stop existing social notifications if the new collector is unavailable.
      try { await rpc("miauboxd_android_price_push_collect",{}); } catch { /* retry next scheduled dispatch */ }
    }
    if(env("MIAU_FRIEND_INVITE_PUSH_ENABLED")==="true"){
      // Existing notification kinds can still dispatch before the friendship migration.
      try { await rpc("miauboxd_android_friend_invite_collect",{}); } catch { /* retry next scheduled dispatch */ }
    }
    if(env("MIAU_FRIEND_ACTIVITY_PUSH_ENABLED")==="true"){
      // A disabled or not-yet-installed activity migration must not stop other notifications.
      try { await rpc("miauboxd_android_friend_activity_collect",{}); } catch { /* retry next scheduled dispatch */ }
    }
    if(env("MIAU_JUNTOS_INVITE_PUSH_ENABLED")==="true"){
      // The invitation stays in the app inbox even when it cannot be queued here.
      try { await rpc("miauboxd_android_juntos_invite_collect",{}); } catch { /* retry next scheduled dispatch */ }
    }
    const jobs=await rpc("miauboxd_android_push_claim",{p_limit:10}) as Claim[];
    const counts:Record<string,number>={};
    for(let i=0;i<jobs.length;i+=2){
      const results=await Promise.all(jobs.slice(i,i+2).map(job=>deliver(job,creds,access).catch(()=>"deferred")));
      for(const result of results)counts[result]=(counts[result]??0)+1;
    }
    return reply(200,{claimed:jobs.length,counts});
  }catch{return reply(503,{error:"temporarily_unavailable"});}
});
