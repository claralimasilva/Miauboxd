import { test } from 'node:test'
import assert from 'node:assert/strict'
import { socialMediaHttp } from './social-media-http.ts'
import { MAX_BYTES } from './social-media.ts'
const owner='10000000-0000-4000-a000-000000000001', other='10000000-0000-4000-a000-000000000002'
const post='20000000-0000-4000-a000-000000000001', id='30000000-0000-4000-a000-000000000001'
const key='social-media/'+id.replaceAll('-','')
const path='https://fixture.invalid/functions/v1/miauboxd-social-media'
const params='?kind=publication&id='+post
const gif=new TextEncoder().encode('GIF89a')
function fixture(){
 const called:string[]=[]
 const d:Parameters<typeof socialMediaHttp>[0]={
   authenticate:async tok=>tok==='owner'?owner:tok==='other'?other:null,
   permit:async ()=>true,
   reserve:async actor=>actor===owner?{id,key}:null,
   sanitize:async bytes=>bytes,
   putPrivate:async()=>{called.push('put');return 'v1'},
   finalize:async()=>true,abort:async()=>{},
   authorizedMedia:async()=>({id,key,type:'image/gif',version:'v1'}),
   getPrivate:async()=>{called.push('get');return new Response(gif).body!},
   presence:async(token,targets)=>targets.map(()=>token==='owner'?{id,type:'image/gif'}:null),
   retire:async actor=>actor===owner,
 }
 return {called,d,on:socialMediaHttp(d,true)}
}
function req(s:string, tok:string, method='GET', body?:BodyInit,type?:string){
 return new Request(path+s,{method,body,headers:{Authorization:'Bearer '+tok,...(type?{'Content-Type':type}:{})}})
}
test('downloads require caller RLS and are no-store; disabled by default', async ()=>{
 const {called,d,on}=fixture()
 assert.equal((await socialMediaHttp(d)(req(params,'owner'))).status,404)
 assert.equal((await on(req(params+'&attachmentId='+id,'invalid'))).status,401)
 assert.equal((await on(req(params+'&attachmentId='+id,'other'))).status,404)
 const r=await on(req(params+'&attachmentId='+id,'owner'))
 assert.equal(await r.text(),'GIF89a')
 assert.equal(r.headers.get('cache-control'),'private, no-store')
 assert.deepEqual(called,['get'])
})
test('batched presence is ordered, uses caller token and reveals only attachment metadata',async()=>{
 const {on}=fixture()
 const data={targets:[{kind:'review',owner,mediaKind:4,catalogId:'e-book',episode:0},{kind:'publication',id:post}]}
 for(const actor of ['owner','other']){
   const r=await on(req('/presence',actor,'POST',JSON.stringify(data),'application/json'))
   assert.equal(r.status,200)
   const entry=actor==='owner'?{id,type:'image/gif'}:null
   assert.deepEqual(await r.json(),{items:[entry,entry]})
 }
})
test('oversized streamed file cannot reach storage; own upload and delete are independent',async()=>{
 const {on,called}=fixture()
 const body=new ReadableStream({start(c){c.enqueue(new Uint8Array(MAX_BYTES));c.enqueue(gif);c.close()}})
 const rq=new Request(path+params,{method:'POST',headers:{Authorization:'Bearer owner','Content-Type':'image/gif'},body,duplex:'half'} as RequestInit)
 assert.equal((await on(rq)).status,413)
 assert.deepEqual(called,[])
 assert.equal((await on(req(params,'owner','POST',gif,'image/gif'))).status,201)
 assert.equal((await on(req(params+'&attachmentId='+id,'other','DELETE'))).status,404)
 assert.equal((await on(req(params+'&attachmentId='+id,'owner','DELETE'))).status,204)
 assert.deepEqual(called,['put'])
})
test('catalog GIF links store only the selected provider ID and never touch storage', async () => {
 const {called,d}=fixture()
 d.linkGif=async (actor,target,giphyId)=> {
   assert.equal(actor,owner)
   assert.deepEqual(target,{kind:'publication',id:post})
   assert.equal(giphyId,'MiauTest')
   return id
 }
 d.presence=async (token,targets)=>targets.map(()=>token==='owner'
   ? {id,type:'image/gif',giphyId:'MiauTest'} : null)
 const on=socialMediaHttp(d,true)
 const mime='application/vnd.miauboxd.giphy+json'
 assert.equal((await on(req(params,'owner','POST','{"giphyId":"https://bad.invalid"}',mime))).status,400)
 const response=await on(req(params,'owner','POST','{"giphyId":"MiauTest"}',mime))
 assert.equal(response.status,201)
 assert.deepEqual(await response.json(),{id,type:'image/gif',giphyId:'MiauTest'})
 assert.equal((await on(req(params+'&attachmentId='+id,'owner'))).status,404)
 assert.deepEqual(called,[])
})
test('variant query selects thumb or full and rejects invalid variants', async () => {
 const {d,on}=fixture()
 const webp = new Uint8Array([82, 73, 70, 70, 4, 0, 0, 0, 87, 69, 66, 80])
 d.authorizedMedia=async()=>({id,key,type:'image/gif',version:'v1',thumbVersion:'tv1',thumbType:'image/webp'})
 d.getPrivate=async(k)=>new Response(k.endsWith('-thumb') ? webp : gif).body!
 assert.equal((await on(req(params+'&attachmentId='+id+'&variant=bogus','owner'))).status,400)
 const thumb=await on(req(params+'&attachmentId='+id+'&variant=thumb','owner'))
 assert.equal(thumb.status,200)
 assert.equal(thumb.headers.get('content-type'),'image/webp')
 assert.equal(thumb.headers.get('x-miau-media-variant'),'thumb')
 const full=await on(req(params+'&attachmentId='+id+'&variant=full','owner'))
 assert.equal(full.status,200)
 assert.equal(full.headers.get('content-type'),'image/gif')
 assert.equal(full.headers.get('x-miau-media-variant'),'full')
})
