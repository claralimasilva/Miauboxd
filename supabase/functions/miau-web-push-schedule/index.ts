// Call only after Supabase Auth has verified this exact bearer and returned its user.
// Prevent the dedicated Viagens OAuth token from using this unrelated service.
function outsideViagensOAuth(authorization: string,verifiedId: string) {
  try {
    if(typeof authorization!=="string"||!authorization.startsWith("Bearer "))return false;
    const p=authorization.slice(7).split(".");
    if(p.length!==3||!p[1]||!/^[A-Za-z0-9_-]+$/.test(p[1]))return false;
    const b=p[1].replace(/-/g,"+").replace(/_/g,"/");
    const claims=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(b.padEnd(Math.ceil(b.length/4)*4,"=")),c=>c.charCodeAt(0))));
    return claims.sub===verifiedId && claims.client_id!=="3bee197a-a755-40b8-aee8-c755012e040e";
  }catch{return false;}
}
import {allowedEndpoint,workDestination} from "../miau-web-push/rules.ts";
const env=(name:string)=>Deno.env.get(name)??"";
const cors={"Access-Control-Allow-Origin":"https://miauboxd.vercel.app","Access-Control-Allow-Headers":"authorization,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS","Cache-Control":"no-store","Vary":"Origin"};
function reply(status:number,data:unknown){return Response.json(data,{status,headers:cors});}
async function db(path:string,body:unknown){
  const key=env("SUPABASE_SERVICE_ROLE_KEY");
  return await fetch(env("SUPABASE_URL")+"/rest/v1/rpc/"+path,{method:"POST",headers:{apikey:key,Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify(body),redirect:"error",signal:AbortSignal.timeout(8000)});
}
Deno.serve(async request=>{
  if(request.headers.has("origin")&&request.headers.get("origin")!=="https://miauboxd.vercel.app")return reply(403,{error:"origin"});
  if(request.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
  if(request.method!=="POST")return reply(405,{error:"method"});
  if(env("MIAU_WEB_PUSH_ENABLED")!=="true")return reply(503,{error:"disabled"});
  try {
    const bearer=request.headers.get("Authorization");
    if(!bearer?.startsWith("Bearer "))return reply(401,{error:"auth"});
    const verified=await fetch(env("SUPABASE_URL")+"/auth/v1/user",{headers:{apikey:env("SUPABASE_SERVICE_ROLE_KEY"),Authorization:bearer},redirect:"error",signal:AbortSignal.timeout(8000)});
    if(!verified.ok)return reply(401,{error:"auth"});
    const user=await verified.json();
    if(typeof user.id!=="string"||user.is_anonymous===true)return reply(401,{error:"auth"});
    if(!outsideViagensOAuth(bearer,user.id))return reply(403,{error:"app_not_allowed"});
    const raw=await request.text();
    if(raw.length>40000)return reply(413,{error:"size"});
    const data=JSON.parse(raw);
    if(!data||typeof data.endpoint!=="string"||!allowedEndpoint(data.endpoint)||!["episode","reminder"].includes(data.kind)||!Array.isArray(data.events)||data.events.length>100)return reply(400,{error:"schedule"});
    const now=Date.now();
    const events=[];
    for(const row of data.events){
      if(!row||typeof row.event_key!=="string"||! /^[a-f0-9]{64}$/.test(row.event_key)||typeof row.due_at!=="string")return reply(400,{error:"event"});
      const at=Date.parse(row.due_at);
      if(!Number.isFinite(at)||at<now-300000||at>now+30*86400000)return reply(400,{error:"time"});
      events.push({event_key:row.event_key,due_at:new Date(at).toISOString(),destination:workDestination(row.destination)});
    }
    if(new Set(events.map(row=>row.event_key)).size!==events.length)return reply(400,{error:"duplicate"});
    const reserve=await db("miau_catalog_reserve",{p_scope:"web-push-schedule:"+user.id+":"+data.kind,p_limit:120});
    if(!reserve.ok||await reserve.json()!==true)return reply(429,{error:"quota"});
    const response=await db("miau_web_push_replace_schedule",{p_user:user.id,p_endpoint:data.endpoint,p_kind:data.kind,p_events:events});
    if(!response.ok)return reply(409,{error:"schedule"});
    return reply(200,{saved:true});
  }catch{return reply(503,{error:"unavailable"});}
});
