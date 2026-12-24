import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import pg from 'pg'
import sharp from 'sharp'
import {createMediaHandler} from './handler.mjs'
import {makeThumbnail,sanitize,sweep} from './media.mjs'

test('reencode, remove EXIF, preserve animated GIF, reject malformed and wide input',async()=>{
  const pixels={create:{width:10,height:10,channels:3,background:'red'}}
  const jpg=await sharp(pixels).withMetadata().jpeg().toBuffer()
  assert.ok((await sharp(jpg).metadata()).exif)
  assert.equal((await sharp(await sanitize(jpg,'image/jpeg')).metadata()).exif,undefined)
  const raw=Buffer.concat([Buffer.alloc(300),Buffer.alloc(300,255)])
  const gif=await sharp(raw,{raw:{width:10,height:20,channels:3,pageHeight:10}}).gif({delay:[100,100]}).toBuffer()
  assert.equal((await sharp(await sanitize(gif,'image/gif')).metadata()).pages,2)
  await assert.rejects(sanitize(jpg.subarray(0,5),'image/jpeg'))
  await assert.rejects(sanitize(await sharp({...pixels,create:{...pixels.create,width:4097}}).png().toBuffer(),'image/png'))
})

test('makeThumbnail creates proportional WebP preview and static 1st-frame preview for animated GIF',async()=>{
  const wide=await sharp({create:{width:1200,height:600,channels:3,background:'teal'}}).png().toBuffer()
  const thumb=await makeThumbnail(wide,'image/png')
  assert.equal(thumb.type,'image/webp')
  assert.equal(thumb.width,1200)
  assert.equal(thumb.height,600)
  const thumbMeta=await sharp(thumb.bytes).metadata()
  assert.equal(thumbMeta.format,'webp')
  assert.equal(thumbMeta.width,512)
  assert.equal(thumbMeta.height,256)
  const raw=Buffer.concat([Buffer.alloc(300),Buffer.alloc(300,255)])
  const gif=await sharp(raw,{raw:{width:10,height:20,channels:3,pageHeight:10}}).gif({delay:[100,100]}).toBuffer()
  const gifThumb=await makeThumbnail(gif,'image/gif')
  assert.equal(gifThumb.type,'image/webp')
  assert.equal(gifThumb.width,10)
  assert.equal(gifThumb.height,10)
  const gifThumbMeta=await sharp(gifThumb.bytes,{animated:true}).metadata()
  assert.equal(gifThumbMeta.pages ?? 1,1)
})

test('cleanup recovers an unknown thumbnail version without touching other keys or known original versions',async()=>{
  const id='20000000-0000-4000-a000-000000000009'
  const key='social-media/'+id.replaceAll('-','')
  const thumb=key+'-thumb'
  let deletedRow=false
  const db={async query(sql) {
    if(sql.startsWith('select id,version,thumb_version')) return {rows:[{id,version:'orig-v1',thumb_version:null,giphy_id:null}]}
    if(sql.startsWith('delete from public.miauboxd_social_attachments')) deletedRow=true
    return {rows:[]}
  }}
  const removed=[]
  const s3={async send(cmd) {
    if(cmd.constructor.name==='ListObjectVersionsCommand') {
      assert.equal(cmd.input.Prefix,key)
      return {Versions:[
        {Key:key,VersionId:'orig-v1'},
        {Key:key,VersionId:'unrecorded-original'},
        {Key:thumb,VersionId:'thumb-v1'},
        {Key:key+'-another',VersionId:'unrelated'},
      ]}
    }
    assert.equal(cmd.constructor.name,'DeleteObjectCommand')
    removed.push([cmd.input.Key,cmd.input.VersionId])
  }}
  assert.deepEqual(await sweep(db,s3,'fixture'),{processed:1,failed:0})
  assert.deepEqual(removed,[[key,'orig-v1'],[thumb,'thumb-v1']])
  assert.equal(deletedRow,true)
})

const url=process.env.SOCIAL_FIXTURE_DATABASE_URL
test('isolated PostgreSQL with two simulated Auth identities and versioned storage',{skip:!url},async t=>{
  assert.equal(new URL(url).hostname,'127.0.0.1')
  assert.equal(new URL(url).pathname,'/social_fixture')
  const db=new pg.Pool({connectionString:url,max:1})
  t.after(()=>db.end())
  const sql=file=>readFileSync(new URL('../../supabase/sql/'+file+'.sql',import.meta.url),'utf8')
  const schema=sql('tests/social_attachments_fixture').split('set role service_role;')[0]
    .replace(/^create role .*$/gm,'').replaceAll('test.actor','request.jwt.claim.sub')
    .replace(/^\\ir .*$/m,()=>sql('batch_64_social_attachments')+'\n'+sql('batch_74_social_attachment_thumbnails'))
  await db.query(schema)
  const post='20000000-0000-4000-a000-000000000001'
  const owner='10000000-0000-4000-a000-000000000001'
  const origin='https://preview.invalid'
  const objects=new Map()
  const s3={async send({input:i}) {
    if(i.Body) {
      assert.equal(i.IfNoneMatch,'*')
      objects.set(i.Key,i.Body)
      return {VersionId:'exact'}
    }
    assert.equal(i.VersionId,'exact')
    if(!objects.has(i.Key)) throw Error('missing')
    const data=objects.get(i.Key)
    return {VersionId:'exact',ContentLength:data.length,Body:{transformToWebStream:()=>new Response(data).body}}
  }}
  const handler=createMediaHandler({enabled:true,origin,pool:db,s3,bucket:'fixture',giphy:true,
    authUrl:'https://auth.invalid',apiKey:'fixture',request:async(_,options)=>{
      const id={'Bearer a':owner,'Bearer b':owner.slice(0,-1)+'2'}[options.headers.Authorization]
      return Response.json({id,role:'authenticated',is_anonymous:false},{status:id?200:401})
    }})
  const base='https://fixture.invalid/functions/v1/miauboxd-social-media'
  const target='?kind=publication&id='+post
  const send=(user,path,method='GET',body,type='application/json',site=origin)=>handler(new Request(base+path,{
    method,body,headers:{authorization:'Bearer '+user,origin:site,'content-type':type}}))
  const png=await sharp({create:{width:4,height:4,channels:3,background:'blue'}}).png().toBuffer()
  const upload=user=>send(user,target,'POST',png,'image/png')
  assert.equal((await upload('invalid')).status,401)
  assert.equal((await upload('b')).status,404)
  assert.equal((await send('a',target,'OPTIONS',undefined,'application/json','https://bad.invalid')).status,403)
  assert.equal((await send('a',target,'OPTIONS')).status,204)
  const saved=await upload('a')
  assert.equal(saved.status,201)
  const path=target+'&attachmentId='+(await saved.json()).id
  assert.equal((await upload('a')).status,404)
  assert.equal(objects.size,2)
  const thumbRead=await send('b',path+'&variant=thumb')
  assert.equal(thumbRead.status,200)
  assert.equal(thumbRead.headers.get('content-type'),'image/webp')
  assert.equal(thumbRead.headers.get('x-miau-media-variant'),'thumb')
  const read=await send('b',path)
  assert.equal(read.status,200)
  assert.equal(read.headers.get('x-miau-media-variant'),'full')
  assert.equal(read.headers.get('access-control-allow-origin'),origin)
  assert.equal((await sharp(await read.arrayBuffer()).metadata()).width,4)
  await db.query('update public.miauboxd_community_posts set is_private=true')
  assert.equal((await send('b',path)).status,404)
  assert.equal((await send('b',path,'DELETE')).status,404)
  assert.equal((await send('a',path,'DELETE')).status,204)
  assert.equal((await send('a',path)).status,404)
  await db.query("update public.miauboxd_social_attachments set created_at=now()-interval '2 hours'")
  const cleanup=await sweep(db,{async send(cmd){
    assert.equal(cmd.constructor.name,'DeleteObjectCommand')
    assert.equal(cmd.input.VersionId,'exact')
    assert.ok(objects.delete(cmd.input.Key))
  }},'fixture')
  assert.deepEqual(cleanup,{processed:1,failed:0})
  const review='?kind=review&owner='+owner+'&mediaKind=4&catalogId=fixture&episode=0'
  const link=await send('a',review,'POST','{"giphyId":"Demo1"}','application/vnd.miauboxd.giphy+json')
  assert.equal(link.status,201)
  assert.equal(objects.size,0)
  const presence=user=>send(user,'/presence','POST',JSON.stringify({targets:[Object.fromEntries(new URLSearchParams(review))]})).then(r=>r.json())
  assert.equal((await presence('a')).items[0].giphyId,'Demo1')
  assert.deepEqual((await presence('b')).items,[null])
  const only=createMediaHandler({enabled:true,origin,pool:db,giphy:true,giphyOnly:true,
    authUrl:'https://auth.invalid',apiKey:'fixture',request:async(_,options)=>{
      const id={'Bearer a':owner,'Bearer b':owner.slice(0,-1)+'2'}[options.headers.Authorization]
      return Response.json({id,role:'authenticated',is_anonymous:false},{status:id?200:401})
    }})
  const selectedId=(await link.json()).id
  const requestOnly=(user,path,method='GET',body,type='application/json')=>only(new Request(base+path,{
    method,body,headers:{authorization:'Bearer '+user,origin,'content-type':type}
  }))
  // Binary stays off, but an authorized provider reference can be read and retired.
  assert.equal((await requestOnly('a',target,'POST',png,'image/png')).status,404)
  assert.equal((await requestOnly('a',review+'&attachmentId='+selectedId)).status,404)
  const lookupOnly=user=>requestOnly(user,'/presence','POST',JSON.stringify({
    targets:[Object.fromEntries(new URLSearchParams(review))],
  })).then(r=>r.json())
  assert.equal((await lookupOnly('a')).items[0].giphyId,'Demo1')
  assert.deepEqual((await lookupOnly('b')).items,[null])
  assert.equal((await requestOnly('b',review+'&attachmentId='+selectedId,'DELETE')).status,404)
  assert.equal((await requestOnly('a',review+'&attachmentId='+selectedId,'DELETE')).status,204)
  const next=await requestOnly('a',review,'POST','{"giphyId":"Demo2"}','application/vnd.miauboxd.giphy+json')
  assert.equal(next.status,201)
  assert.equal((await lookupOnly('a')).items[0].giphyId,'Demo2')
  await db.query("update public.miauboxd_social_attachments set created_at=now()-interval '2 hours' where state='cleanup'")
  assert.deepEqual(await sweep(db,null,null,{giphyOnly:true}),{processed:1,failed:0})

})
