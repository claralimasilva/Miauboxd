import test from 'node:test'
import {rootCertificates} from 'node:tls'
import assert from 'node:assert/strict'
import {MAX_BYTES} from '../../supabase/functions/_shared/social-media.ts'
import {createMediaHandler} from './handler.mjs'
import sharp from 'sharp'
import {gatewayAdapter,cleanupAdapter,mediaAccess} from './vercel-adapter.mjs'
import {runtimeConfig,verifyOidc} from './vercel-runtime.mjs'
const env={MIAU_SOCIAL_MEDIA_ENABLED:'true',SOCIAL_MEDIA_ACCESS_MODE:'public',MIAU_SOCIAL_CLEANUP_ENABLED:'true',SUPABASE_URL:'https://auth.invalid',SUPABASE_ANON_KEY:'fixture',SOCIAL_WEB_ORIGIN:'https://miauboxd.vercel.app'}
const request=(opts={})=>new Request('https://media.invalid/api/media?id=abc',{headers:{authorization:'Bearer a'},...opts})
test('limit 3.5 MiB, disabled flags, bad origins and missing auth fail before runtime',async()=>{
  let opened=0
  const open=()=>{opened++;throw Error('unexpected')}
  const h=gatewayAdapter(false,{env,open})
  assert.equal(MAX_BYTES,3670016)
  assert.equal((await h(request({method:'POST',headers:{'content-length':String(MAX_BYTES+1)}}))).status,413)
  assert.equal((await h(request({headers:{origin:'https://untrusted.invalid'}}))).status,403)
  assert.equal((await h(request({headers:{}}))).status,401)
  assert.equal((await gatewayAdapter(false,{env:{...env,MIAU_SOCIAL_GIPHY_ENABLED:'true'},open})(request())).status,503)
  assert.equal((await gatewayAdapter(false,{env:{},open})(request())).status,404)
  assert.equal(opened,0)
})
test('gateway chooses correct route, GIPHY off and closes after body is read',async()=>{
  let closed=false
  const open=async(_,kind)=>{assert.equal(kind,'gateway');return {async close(){closed=true}}}
  const create=opts=>{assert.equal(opts.giphy,false);return async req=>{
    assert.equal(new URL(req.url).pathname,'/functions/v1/miauboxd-social-media/presence')
    assert.equal(new URL(req.url).searchParams.get('id'),'abc')
    return new Response('ok')
  }}
  const res=await gatewayAdapter(true,{env,open,create,authRequest:async()=>Response.json({id:'10000000-0000-4000-a000-000000000001',role:'authenticated',is_anonymous:false})})(request())
  assert.equal(await res.text(),'ok');assert.equal(closed,true)
})
test('cleanup has distinct identity, private scheduler route and independent flag',async()=>{
  let entered=false,closed=false
  const open=async(_,kind)=>{entered=true;assert.equal(kind,'cleanup');return {
    pool:{async connect(){return {query:async()=>({rows:[{locked:true}]}),release(){}}}},
    async close(){closed=true}}}
  const h=cleanupAdapter({env:{...env,MIAU_SOCIAL_MEDIA_ENABLED:'false'},open,
    run:async()=>({processed:2,failed:0})})
  assert.equal((await h(request())).status,403);assert.equal(entered,false)
  const res=await h(request({method:'POST',headers:{'ce-type':'com.vercel.schedule.v1beta','ce-vssschedulename':'social-media-cleanup'}}))
  assert.deepEqual(await res.json(),{processed:2,failed:0})
  assert.equal(closed,true)
})
test('runtime configuration cannot mix mode, role, owner or environment',()=>{
  const vars={SOCIAL_RUNTIME_KIND:'gateway',VERCEL_ENV:'production',SOCIAL_DATABASE_ENV:'production',AWS_REGION:'us-east-2',
    SOCIAL_DATABASE_URL:'postgresql://miauboxd_media_gateway.abcdefghijklmnopqrst:fixture@aws-0-sa-east-1.pooler.supabase.com:5432/postgres?sslmode=verify-full',
    SOCIAL_DATABASE_CA_PEM:rootCertificates[0],
    SOCIAL_BUCKET:'fixture-miauboxd-private-bucket',ESTANTE_BUCKET:'fixture-miauboxd-private-bucket',
    SOCIAL_EXPECTED_BUCKET_OWNER:'123456789012',SOCIAL_REUSE_MIAUBOXD_BUCKET:'true',SOCIAL_VERCEL_TEAM:'fixture-team',
    SOCIAL_AWS_ROLE_ARN:'arn:aws:iam::123456789012:role/miau-social-media-gateway-production'}
  const config=runtimeConfig(vars,'gateway')
  assert.equal(config.ssl.rejectUnauthorized,true)
  assert.equal(config.ssl.servername,'aws-0-sa-east-1.pooler.supabase.com')
  assert.equal(config.ssl.ca,rootCertificates[0])
  assert.equal(new URL(config.database).search,'')
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_DATABASE_CA_PEM:undefined},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_DATABASE_CA_PEM:'invalid'},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_DATABASE_URL:vars.SOCIAL_DATABASE_URL+'&sslmode=require'},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_DATABASE_URL:vars.SOCIAL_DATABASE_URL.replace(':5432',':6543')},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_DATABASE_URL:vars.SOCIAL_DATABASE_URL.replace('pooler.supabase.com','invalid.test')},'gateway'))
  assert.throws(()=>runtimeConfig(vars,'cleanup'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_DATABASE_ENV:'preview'},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_EXPECTED_BUCKET_OWNER:'000000000000'},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,ESTANTE_BUCKET:'other-bucket'},'gateway'))
  assert.throws(()=>runtimeConfig({...vars,SOCIAL_AWS_ROLE_ARN:vars.SOCIAL_AWS_ROLE_ARN.replace('gateway','cleanup')},'gateway'))
  const token={sub:'owner:fixture-team:project:miauboxd-media-gateway:environment:production',aud:'https://vercel.com/fixture-team',iss:'https://oidc.vercel.com/fixture-team'}
  const jwt=claim=>'x.'+Buffer.from(JSON.stringify(claim)).toString('base64url')+'.x'
  verifyOidc(jwt(token),config,vars)
  assert.throws(()=>verifyOidc(jwt({...token,sub:token.sub.replace('gateway','cleanup')}),config,vars))
  assert.throws(()=>verifyOidc(jwt({...token,aud:'https://vercel.com/other-team'}),config,vars))
})

test('pilot allowlist must be explicit and exactly two distinct UUIDs; invalid config opens no runtime',async()=>{
  const a='10000000-0000-4000-a000-000000000001',b='10000000-0000-4000-a000-00000000000B'
  const valid={...env,SOCIAL_MEDIA_ACCESS_MODE:'pilot',SOCIAL_MEDIA_PILOT_USERS:a+','+b}
  assert.deepEqual(mediaAccess(valid).allowedUserIds,[a,b.toLowerCase()])
  assert.equal(mediaAccess(env).allowedUserIds,undefined)
  let opened=0
  for(const bad of [
    {...env,SOCIAL_MEDIA_ACCESS_MODE:undefined},
    {...env,SOCIAL_MEDIA_ACCESS_MODE:'pilot'},
    {...valid,SOCIAL_MEDIA_PILOT_USERS:a},
    {...valid,SOCIAL_MEDIA_PILOT_USERS:a+','+a.toUpperCase()},
    {...valid,SOCIAL_MEDIA_PILOT_USERS:a+','+b+',*'},
    {...valid,SOCIAL_MEDIA_PILOT_USERS:a+',not-a-uuid'},
    {...valid,SOCIAL_MEDIA_ACCESS_MODE:'public'},
    {...valid,SOCIAL_MEDIA_ACCESS_MODE:'PUBLIC'},
  ]){
    for(const presence of [false,true]){
      const h=gatewayAdapter(presence,{env:bad,open:async()=>{opened++;throw Error('must not open')}})
      assert.equal((await h(request())).status,503)
      assert.equal((await h(request({method:'OPTIONS'}))).status,503)
    }
  }
  assert.equal(opened,0)
})
test('Supabase Auth returned user is allowlisted on read, upload, retire and presence; no DB or S3 for outsiders',async()=>{
  const a='10000000-0000-4000-a000-000000000001',b='10000000-0000-4000-a000-000000000002',outside='10000000-0000-4000-a000-000000000003'
  const post='20000000-0000-4000-a000-000000000001',id='30000000-0000-4000-a000-000000000001'
  let dbCalls=0,s3Calls=0,authCalls=0,opens=0
  const runtime={bucket:'fixture',expectedOwner:'123456789012',s3:{send(){s3Calls++;throw Error('unexpected S3')}},pool:{
    async query(sql){dbCalls++;if(sql.includes('social_media_limits'))return {rowCount:1};if(sql.includes('attachment_reserve'))return {rows:[{result:null}]};return {rows:[]}},
    async connect(){return {async query(sql){dbCalls++;return {rows:sql.includes('select a.id')?[{id:null}]:[]}},release(){}}}
  },async close(){}}
  const make=(presence,mode='pilot')=>gatewayAdapter(presence,{env:{...env,SUPABASE_URL:'https://auth.invalid',SUPABASE_ANON_KEY:'fixture',SOCIAL_MEDIA_ACCESS_MODE:mode,...(mode==='pilot'?{SOCIAL_MEDIA_PILOT_USERS:a+','+b}:{})},open:async()=>{opens++;return runtime},authRequest:async(_,o)=>{
      authCalls++;const token=o.headers.Authorization
      const user={'Bearer a':a,'Bearer b':b,'Bearer outsider':outside,['Bearer '+a]:outside,'Bearer anonymous':a}[token]
      return Response.json({id:user,is_anonymous:token==='Bearer anonymous',role:'authenticated'},{status:user?200:401})
    }})
  const png=await sharp({create:{width:4,height:4,channels:3,background:'blue'}}).png().toBuffer()
  const route='?kind=publication&id='+post+'&attachmentId='+id
  const target='?kind=publication&id='+post
  const send=(handler,token,path,method='GET',body,type='application/json')=>handler(new Request('https://fixture.invalid/api/media'+path,{method,body,headers:{authorization:'Bearer '+token,'content-type':type,'x-user-id':a}}))
  for(const token of ['outsider',a,'anonymous','invalid']){
    assert.equal((await send(make(false),token,route)).status,401)
    assert.equal((await send(make(false),token,target,'POST',png,'image/png')).status,401)
    assert.equal((await send(make(false),token,route,'DELETE')).status,401)
    assert.equal((await send(make(true),token,'','POST',JSON.stringify({targets:[{kind:'publication',id:post}]}))).status,401)
  }
  assert.equal(authCalls,16);assert.equal(opens,0);assert.equal(dbCalls,0);assert.equal(s3Calls,0)
  // The allowlisted users pass Auth and reach the real authorization path.
  for(const token of ['a','b']){
    assert.equal((await send(make(false),token,target,'POST',png,'image/png')).status,404)
    assert.equal((await send(make(false),token,route)).status,404)
    assert.equal((await send(make(true),token,'','POST',JSON.stringify({targets:[{kind:'publication',id:post}]}))).status,200)
  }
  assert.ok(dbCalls>0)
  assert.equal((await send(make(false,'public'),'outsider',route)).status,404)
  assert.equal(s3Calls,0);assert.equal(authCalls,23);assert.equal(opens,7)
})
