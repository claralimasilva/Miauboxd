import {socialMediaHttp} from '../../supabase/functions/_shared/social-media-http.ts'
import {storage,keyOf} from './media.mjs'

const table='public.miauboxd_social_attachments'
const fields=t=>t.kind==='publication'?[t.id,null,null,null]:[null,t.mediaKind,t.catalogId,t.episode]
const match=`((a.post_id=t.id) or (a.post_id is null and
 (a.owner_id,a.review_kind,a.review_catalog,a.review_episode)=(t.owner,t."mediaKind",t."catalogId",t.episode)))`
const targets=`rows from(jsonb_to_recordset($1::jsonb) as
 (id uuid,owner uuid,"mediaKind" smallint,"catalogId" text,episode integer)) with ordinality as t`

async function visible(pool,actor,list) {
  const db=await pool.connect()
  try {
    await db.query('begin read only')
    await db.query('set local role authenticated')
    await db.query("select set_config('request.jwt.claim.sub',$1,true),set_config('request.jwt.claims',$2,true)",
      [actor,JSON.stringify({sub:actor,role:'authenticated',is_anonymous:false})])
    const {rows}=await db.query(`select a.id,a.mime as type,a.giphy_id as "giphyId"
      from ${targets} left join ${table} a on ${match} order by t.ordinality`,[JSON.stringify(list)])
    await db.query('commit')
    return rows.map(r=>r.id?r:null)
  } catch(e) {
    await db.query('rollback')
    throw e
  } finally {db.release()}
}

export async function verifyMediaUser({token,authUrl,apiKey,allowedUserIds,request=fetch}) {
  if(!authUrl?.startsWith('https://')||!apiKey)return null
  const res=await request(new URL('/auth/v1/user',authUrl),{redirect:'error',
    headers:{apikey:apiKey,Authorization:'Bearer '+token},signal:AbortSignal.timeout(5000)})
  if(!res.ok)return null
  const u=await res.json()
  if(u.is_anonymous!==false || u.role!=='authenticated' || typeof u.id!=='string')return null
  // Only trust the user returned by Supabase Auth's /user, never client claims.
  if(allowedUserIds && !allowedUserIds.includes(u.id.toLowerCase()))return null
  return u.id
}

export function createMediaHandler({enabled=false,origin,authUrl,apiKey,pool,s3,bucket,giphy=false,giphyOnly=false,expectedOwner,allowedUserIds,request=fetch,verifiedAuth}) {
  if(!enabled) return async()=>new Response(null,{status:404})
  if(!origin || origin!==new URL(origin).origin || !authUrl.startsWith('https://') ||
    !apiKey || !pool || (giphyOnly ? !giphy : (!bucket || !s3))) throw Error('missing preview configuration')
  return async req=>{
    const source=req.headers.get('origin')
    if(source && source!==origin) return new Response(null,{status:403})
    let actor
    const rpc=async(name,args)=>(await pool.query(
      'select public.miauboxd_social_attachment_'+name+'('+args.map((_,i)=>'$'+(i+1)).join(',')+') as result',args)).rows[0].result
    const lookup=async(t,id)=>{
      try {
        return (await pool.query(`select a.id,a.version,a.thumb_version as "thumbVersion",
          a.thumb_mime as "thumbType",a.width,a.height,a.mime as type,a.owner_id from
          ${targets} join ${table} a on ${match} where a.id=$2 and a.state='ready'
          and (not $3::boolean or a.giphy_id is not null)`,[JSON.stringify([t]),id,giphyOnly])).rows[0]
      } catch(e) {
        if(e?.code!=='42703') throw e
        return (await pool.query(`select a.id,a.version,a.mime as type,a.owner_id from
          ${targets} join ${table} a on ${match} where a.id=$2 and a.state='ready'
          and (not $3::boolean or a.giphy_id is not null)`,[JSON.stringify([t]),id,giphyOnly])).rows[0]
      }
    }
    let thumbSupport
    const hasThumbSupport=async()=>{
      if(thumbSupport!==undefined) return thumbSupport
      const {rows}=await pool.query(
        "select to_regprocedure('public.miauboxd_social_attachment_finish_v2(uuid,uuid,text,text,text,integer,integer)') is not null as ok"
      )
      return thumbSupport=Boolean(rows[0]?.ok)
    }
    const baseStorage=giphyOnly ? null : storage(s3,bucket,expectedOwner)
    const handler=socialMediaHttp({
      ...(giphyOnly ? {
        allowBinary:false,
        async sanitize(){throw Error('binary disabled')},
        async putPrivate(){throw Error('binary disabled')},
        async getPrivate(){throw Error('binary disabled')},
      } : {
        ...baseStorage,
        async makeThumbnail(bytes,mime) {
          if(!await hasThumbSupport()) return null
          return baseStorage.makeThumbnail(bytes,mime)
        },
      }),
      async authenticate(token) {
        const user=verifiedAuth ? await verifiedAuth(token) : await verifyMediaUser({token,authUrl,apiKey,allowedUserIds,request})
        // Preserve defense in depth in every route, including direct handler callers.
        if(typeof user!=='string'||(allowedUserIds&&!allowedUserIds.includes(user.toLowerCase())))return null
        return actor=user
      },
      async permit(user,op) {
        const limit={upload:12,read:120,delete:30,presence:90}[op]
        const result=await pool.query(`insert into miauboxd_private.social_media_limits as l
          (actor,operation,window_start,hits) values ($1,$2,date_trunc('minute',now()),1)
          on conflict(actor,operation) do update set window_start=excluded.window_start,
          hits=case when l.window_start=excluded.window_start then l.hits+1 else 1 end
          where l.window_start<>excluded.window_start or l.hits<$3 returning hits`,[user,op,limit])
        return result.rowCount===1
      },
      async presence(_,list) {
        const rows=await visible(pool,actor,list)
        return giphyOnly ? rows.map(row=>row?.giphyId ? row : null) : rows
      },
      async reserve(user,t,mime) {
        const id=await rpc('reserve',[user,...fields(t),mime])
        return id?{id,key:keyOf(id)}:null
      },
      async finalize(user,_,item) {
        if(!item.thumbVersion) return rpc('finish',[user,item.id,item.version])
        // Once a thumb was written, never finalize it through the old RPC:
        // the thumbnail version would be lost and could not be read/retired.
        return rpc('finish_v2',[user,item.id,item.version,item.thumbVersion,item.thumbType??null,item.width??null,item.height??null])
      },
      async abort(user,item,version,thumbVersion) {
        if(!thumbVersion) return rpc('retire',[user,item.id,version??null,false])
        try {
          return await rpc('retire_v2',[user,item.id,version??null,thumbVersion,false])
        } catch(e) {
          if(e?.code!=='42883') throw e
          return rpc('retire',[user,item.id,version??null,false])
        }
      },
      linkGif:giphy?(user,t,id)=>rpc('link_giphy',[user,...fields(t),id]):undefined,
      async retire(user,t,id) {
        const item=await lookup(t,id)
        return item?.owner_id===user && await rpc('retire',[user,id,null,true])
      },
      async authorizedMedia(user,t,id) {
        if(!user || actor!==user) return null
        const item=await lookup(t,id)
        if(!item?.version || (await visible(pool,user,[t]))[0]?.id!==id) return null
        return {...item,key:keyOf(id)}
      }
    },true)
    const res=req.method==='OPTIONS'?new Response(null,{status:204}):await handler(req)
    res.headers.set('Vary','Origin')
    if(source) {
      res.headers.set('Access-Control-Allow-Origin',origin)
      res.headers.set('Access-Control-Allow-Headers','authorization, apikey, content-type, x-client-info, prefer')
      res.headers.set('Access-Control-Expose-Headers','X-Miau-Media-Variant')
      res.headers.set('Access-Control-Allow-Methods','GET, POST, DELETE, OPTIONS')
    }
    return res
  }
}
