import {MAX_BYTES} from '../../supabase/functions/_shared/social-media.ts'
import {createMediaHandler,verifyMediaUser} from './handler.mjs'
import {sweep} from './media.mjs'
import {openRuntime} from './vercel-runtime.mjs'
const response=(status)=>new Response(null,{status,headers:{'Cache-Control':'private, no-store'}})
// A gateway cannot serve real requests until an operator selects a mode explicitly.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
export function mediaAccess(env) {
  const mode=env.SOCIAL_MEDIA_ACCESS_MODE
  const raw=env.SOCIAL_MEDIA_PILOT_USERS
  if(mode==='public') {
    if(raw!==undefined && raw!=='')throw Error('Clear pilot allowlist before public activation')
    return {allowedUserIds:undefined}
  }
  if(mode!=='pilot'||typeof raw!=='string')throw Error('Explicit media access mode required')
  const ids=raw.split(',').map(x=>x.trim().toLowerCase())
  if(ids.length!==2||ids.some(x=>!UUID.test(x))||new Set(ids).size!==2)throw Error('Exactly two distinct pilot users required')
  return {allowedUserIds:Object.freeze(ids)}
}
export function gatewayAdapter(presence, {env=process.env, open=openRuntime, create=createMediaHandler, authRequest=fetch}={}) {
  return async req=>{
    if(env.MIAU_SOCIAL_MEDIA_ENABLED!=='true') return response(404)
    if(env.MIAU_SOCIAL_GIPHY_ENABLED==='true'||env.SOCIAL_GIPHY_ONLY==='true') return response(503)
    let access
    try{access=mediaAccess(env)}catch{return response(503)}
    const length=req.headers.get('content-length')
    if(length!==null&&(!/^\d{1,12}$/.test(length)||Number(length)>MAX_BYTES))return response(413)
    const origin=req.headers.get('origin')
    if(origin&&origin!==env.SOCIAL_WEB_ORIGIN)return response(403)
    const headers=req.headers
    if(req.method==='OPTIONS')return new Response(null,{status:204,headers:{
      Vary:'Origin','Access-Control-Allow-Origin':env.SOCIAL_WEB_ORIGIN,
      'Access-Control-Allow-Methods':'GET, POST, DELETE, OPTIONS',
      'Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info, prefer'}})
    if(!['GET','POST','DELETE'].includes(req.method))return response(405)
    if(!/^Bearer [A-Za-z0-9._-]{1,8192}$/.test(headers.get('authorization')??''))return response(401)
    let runtime
    try{
      // Reject outsiders before assuming the AWS role, querying S3 or opening a DB connection.
      const token=headers.get('authorization').slice(7)
      const user=await verifyMediaUser({token,authUrl:env.SUPABASE_URL,apiKey:env.SUPABASE_ANON_KEY,...access,request:authRequest})
      if(!user)return new Response(null,{status:401,headers:{'Cache-Control':'private, no-store',Vary:'Origin',...(origin?{'Access-Control-Allow-Origin':origin}:{})}})
      runtime=await open(req,'gateway',env)
      const handle=create({enabled:true,origin:env.SOCIAL_WEB_ORIGIN,authUrl:env.SUPABASE_URL,
        apiKey:env.SUPABASE_ANON_KEY,pool:runtime.pool,s3:runtime.s3,bucket:runtime.bucket,
        expectedOwner:runtime.expectedOwner,giphy:false,giphyOnly:false,...access,verifiedAuth:async candidate=>candidate===token?user:null})
      const url=new URL(req.url)
      url.pathname='/functions/v1/miauboxd-social-media'+(presence?'/presence':'')
      const request=new Request(url,{method:req.method,headers,
        ...(req.method==='POST'?{body:req.body,duplex:'half'}:{})})
      const r=await handle(request)
      // Keep runtime alive until bounded S3 response bytes have been consumed.
      if(!r.body)return r
      const parts=[];let length=0
      const reader=r.body.getReader()
      try{
        while(true){
          const {done,value}=await reader.read()
          if(done)break
          length+=value.byteLength
          if(length>MAX_BYTES){await reader.cancel();return response(503)}
          parts.push(value)
        }
      }finally{reader.releaseLock()}
      return new Response(Buffer.concat(parts),{status:r.status,headers:r.headers})
    }catch{return response(503)}
    finally{await runtime?.close().catch(()=>{})}
  }
}
export function cleanupAdapter({env=process.env,open=openRuntime,run=sweep}={}) {
  return async req=>{
    if(env.MIAU_SOCIAL_CLEANUP_ENABLED!=='true')return response(404)
    // The bundle declares the private schedule/v1beta trigger; there is no public URL.
    if(req.method!=='POST'||req.headers.get('ce-type')!=='com.vercel.schedule.v1beta'||
       req.headers.get('ce-vssschedulename')!=='social-media-cleanup')return response(403)
    let runtime,lock
    try{
      runtime=await open(req,'cleanup',env)
      lock=await runtime.pool.connect()
      const locked=(await lock.query("select pg_try_advisory_lock(hashtextextended('miauboxd-social-cleanup',0)) as locked")).rows[0]?.locked
      if(!locked)return response(204)
      const result=await run(lock,runtime.s3,runtime.bucket,{giphyOnly:false,expectedOwner:runtime.expectedOwner})
      return Response.json({processed:result.processed,failed:result.failed},{status:result.failed?503:200,headers:{'Cache-Control':'private, no-store'}})
    }catch{return response(503)}
    finally{
      if(lock){try{await lock.query("select pg_advisory_unlock(hashtextextended('miauboxd-social-cleanup',0))")}catch{}finally{lock.release()}}
      await runtime?.close().catch(()=>{})
    }
  }
}
