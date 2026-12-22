import test from 'node:test'
import assert from 'node:assert/strict'
import {MAX_BYTES} from '../../supabase/functions/_shared/social-media.ts'
import {gatewayAdapter,cleanupAdapter} from './vercel-adapter.mjs'
import {runtimeConfig,verifyOidc} from './vercel-runtime.mjs'
const env={MIAU_SOCIAL_MEDIA_ENABLED:'true',MIAU_SOCIAL_CLEANUP_ENABLED:'true',SOCIAL_WEB_ORIGIN:'https://miauboxd.vercel.app'}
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
  const res=await gatewayAdapter(true,{env,open,create})(request())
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
    SOCIAL_DATABASE_URL:'postgresql://miauboxd_media_gateway:fixture@db.invalid/test?sslmode=verify-full',
    SOCIAL_BUCKET:'fixture-miauboxd-private-bucket',ESTANTE_BUCKET:'fixture-miauboxd-private-bucket',
    SOCIAL_EXPECTED_BUCKET_OWNER:'123456789012',SOCIAL_REUSE_MIAUBOXD_BUCKET:'true',SOCIAL_VERCEL_TEAM:'fixture-team',
    SOCIAL_AWS_ROLE_ARN:'arn:aws:iam::123456789012:role/miau-social-media-gateway-production'}
  const config=runtimeConfig(vars,'gateway')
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
