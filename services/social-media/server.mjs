import {createServer} from 'node:http'
import {Readable} from 'node:stream'
import {pipeline} from 'node:stream/promises'
import pg from 'pg'
import {S3Client,GetBucketVersioningCommand} from '@aws-sdk/client-s3'
import {createMediaHandler} from './handler.mjs'
import {sweep} from './media.mjs'

const env=process.env
if(env.MIAU_SOCIAL_MEDIA_ENABLED!=='true') throw Error('Social media is disabled')
const bucket=env.SOCIAL_BUCKET
if(!bucket || !env.SOCIAL_DATABASE_URL || bucket===env.ESTANTE_BUCKET) throw Error('Missing dedicated storage or database')
const s3=new S3Client({maxAttempts:2})
const {Status}=await s3.send(new GetBucketVersioningCommand({Bucket:bucket}))
if(Status!=='Enabled') throw Error('Versioning required')
const pool=new pg.Pool({connectionString:env.SOCIAL_DATABASE_URL,max:6,statement_timeout:5000,connectionTimeoutMillis:5000})
if(process.argv[2]==='cleanup') {
  try {
    const result=await sweep(pool,s3,bucket)
    console.log(result)
    if(result.failed) process.exitCode=1
  } finally { await pool.end(); s3.destroy() }
} else {
  const handle=createMediaHandler({enabled:true,origin:env.SOCIAL_WEB_ORIGIN,authUrl:env.SUPABASE_URL,
    apiKey:env.SUPABASE_ANON_KEY,pool,s3,bucket,giphy:env.MIAU_SOCIAL_GIPHY_ENABLED==='true'})
  createServer({requestTimeout:15000},async(req,res)=>{
    try {
      if(!/^\/functions\/v1\/miauboxd-social-media(\/presence)?(\?|$)/.test(req.url)) {
        res.writeHead(404).end()
        return
      }
      const response=await handle(new Request('http://localhost'+req.url,{
        method:req.method,headers:req.headers,duplex:'half',
        body:req.method==='POST'?Readable.toWeb(req):undefined
      }))
      res.writeHead(response.status,Object.fromEntries(response.headers))
      if(response.body) await pipeline(Readable.fromWeb(response.body),res)
      else res.end()
    } catch {
      if(!res.headersSent) res.writeHead(503).end()
      else res.destroy()
    }
  }).listen(Number(env.PORT??8787),'127.0.0.1')
}
