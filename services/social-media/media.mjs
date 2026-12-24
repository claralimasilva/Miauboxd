import sharp from 'sharp'
import {PutObjectCommand, GetObjectCommand, DeleteObjectCommand, ListObjectVersionsCommand} from '@aws-sdk/client-s3'
import {MAX_BYTES, THUMB_MAX_BYTES, thumbKeyOf} from '../../supabase/functions/_shared/social-media.ts'

export async function sanitize(bytes, mime) {
  if (!bytes.length || bytes.length > MAX_BYTES) throw Error('size')
  const image = sharp(bytes, {animated:true, failOn:'warning', limitInputPixels:16_000_000})
  const {format,width,height,pages = 1,pageHeight} = await image.metadata()
  if ('image/'+format !== mime || !['png','jpeg','gif','webp'].includes(format) ||
      !width || !height || width > 4096 || (pageHeight ?? height) > 4096 ||
      pages > 100 || width * height > 16_000_000) throw Error('dimensions or format')
  if (pages === 1) image.autoOrient()
  const out = await image.timeout({seconds:4}).toFormat(format).toBuffer()
  if (out.length > MAX_BYTES) throw Error('size')
  return out
}

// Generate a lightweight proportional static preview (1st frame only for GIFs)
// so feed cards stay light on bandwidth and battery; original is loaded on zoom.
export async function makeThumbnail(bytes, mime) {
  if (!bytes.length || bytes.length > MAX_BYTES) throw Error('size')
  const probe = sharp(bytes, {animated:false, failOn:'warning', limitInputPixels:16_000_000})
  const meta = await probe.metadata()
  const rawWidth = meta.width
  const rawHeight = meta.pageHeight ?? meta.height
  if ('image/' + meta.format !== mime || !rawWidth || !rawHeight ||
      rawWidth > 4096 || rawHeight > 4096 || rawWidth * rawHeight > 16_000_000) {
    throw Error('dimensions or format')
  }
  const rotated = (meta.orientation ?? 1) >= 5 && (meta.orientation ?? 1) <= 8
  const origWidth = rotated ? rawHeight : rawWidth
  const origHeight = rotated ? rawWidth : rawHeight
  const encode = async (maxSide, quality) => {
    const img = sharp(bytes, {animated:false, pages:1, failOn:'warning', limitInputPixels:16_000_000})
    if (mime !== 'image/gif') img.autoOrient()
    return img
      .resize({width:maxSide, height:maxSide, fit:'inside', withoutEnlargement:true})
      .timeout({seconds:4})
      .webp({quality, effort:4})
      .toBuffer()
  }
  let out = await encode(512, 78)
  if (out.length > THUMB_MAX_BYTES) out = await encode(384, 60)
  if (!out.length || out.length > THUMB_MAX_BYTES) return null
  return {bytes:out, type:'image/webp', width:origWidth, height:origHeight}
}

export const keyOf = id => {
  if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id)) throw Error('id')
  return 'social-media/'+id.replaceAll('-','')
}
export function storage(s3,Bucket,ExpectedBucketOwner) {
  return {
    sanitize,
    makeThumbnail,
    async putPrivate(Key,Body,ContentType) {
      const r=await s3.send(new PutObjectCommand({Bucket,Key,Body,ContentType,ExpectedBucketOwner,
        ContentLength:Body.length,IfNoneMatch:'*',CacheControl:'private, no-store'}))
      return r.VersionId
    },
    async getPrivate(Key,VersionId) {
      const r=await s3.send(new GetObjectCommand({Bucket,Key,VersionId,ExpectedBucketOwner}))
      if(r.VersionId!==VersionId || !(r.ContentLength>0 && r.ContentLength<=MAX_BYTES)) {
        r.Body?.destroy?.()
        throw Error('unexpected object')
      }
      return r.Body.transformToWebStream()
    }
  }
}

// Run separately with a cleanup identity. Unknown PUT outcomes are reconciled
// repeatedly, including a late write that arrives after the first sweep.
export async function sweep(db,s3,Bucket,{giphyOnly=false,expectedOwner}={}) {
  if(!giphyOnly) await db.query(`update public.miauboxd_social_attachments set state='cleanup'
    where state='reserved' and created_at < now()-interval '10 minutes'`)
  let rows
  try {
    ({rows}=await db.query(`select id,version,thumb_version,giphy_id from public.miauboxd_social_attachments
      where state='cleanup' and (not $1::boolean or giphy_id is not null) and (checked_at is null or checked_at < now()-interval '15 minutes')
      order by checked_at nulls first,created_at limit 100`,[giphyOnly]))
  } catch(e) {
    if(e?.code!=='42703') throw e
    ;({rows}=await db.query(`select id,version,null::text as thumb_version,giphy_id from public.miauboxd_social_attachments
      where state='cleanup' and (not $1::boolean or giphy_id is not null) and (checked_at is null or checked_at < now()-interval '15 minutes')
      order by checked_at nulls first,created_at limit 100`,[giphyOnly]))
  }
  let failed=0
  for(const row of rows) {
    const Key=keyOf(row.id)
    const ThumbKey=thumbKeyOf(Key)
    try {
      if(!row.giphy_id) {
        const targets=[]
        if(row.version) targets.push({Key,VersionId:row.version})
        if(row.thumb_version) targets.push({Key:ThumbKey,VersionId:row.thumb_version})
        // A PUT response can be lost after S3 wrote the object. Recover only
        // versions whose exact key is known but whose version is not recorded.
        if(!row.version || !row.thumb_version) {
          const listed=(await s3.send(new ListObjectVersionsCommand({Bucket,Prefix:Key,ExpectedBucketOwner:expectedOwner}))).Versions??[]
          for(const v of listed) {
            if((v.Key!==Key || row.version) && (v.Key!==ThumbKey || row.thumb_version)) continue
            if(!targets.some(t=>t.Key===v.Key && t.VersionId===v.VersionId)) targets.push({Key:v.Key,VersionId:v.VersionId})
          }
        }
        for(const v of targets) {
          if(!v.VersionId || v.VersionId==='null') throw Error('versioning required')
          await s3.send(new DeleteObjectCommand({Bucket,Key:v.Key,VersionId:v.VersionId,ExpectedBucketOwner:expectedOwner}))
        }
      }
      if(row.version || row.giphy_id) {
        await db.query(`delete from public.miauboxd_social_attachments where id=$1 and state='cleanup'
          and created_at < now()-interval '1 hour'`,[row.id])
      }
    } catch { failed++ }
    await db.query("update public.miauboxd_social_attachments set checked_at=now() where id=$1 and state='cleanup'",[row.id])
  }
  return {processed:rows.length,failed}
}
