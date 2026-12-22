import pg from 'pg'
import { S3Client, GetBucketVersioningCommand } from '@aws-sdk/client-s3'
import { STSClient, AssumeRoleWithWebIdentityCommand } from '@aws-sdk/client-sts'
import { socialStorageConfig } from './storage-config.mjs'

export const projects = {gateway:'miauboxd-media-gateway', cleanup:'miauboxd-media-cleanup'}
export function runtimeConfig(env, kind) {
  const project=projects[kind]
  if(!project || env.SOCIAL_RUNTIME_KIND!==kind ||
      env.MIAU_SOCIAL_GIPHY_ENABLED==='true' || env.SOCIAL_GIPHY_ONLY==='true') throw Error('Invalid runtime kind')
  if(!['production','preview'].includes(env.VERCEL_ENV) || env.AWS_REGION!=='us-east-2' ||
      env.SOCIAL_DATABASE_ENV!==env.VERCEL_ENV ||
      (env.VERCEL_ENV==='preview' && env.SOCIAL_PREVIEW_ISOLATED!=='true')) throw Error('Invalid environment')
  const {bucket,expectedOwner}=socialStorageConfig(env)
  if(!expectedOwner || !/^\d{12}$/.test(expectedOwner) || env.SOCIAL_REUSE_MIAUBOXD_BUCKET!=='true' ||
      bucket!==env.ESTANTE_BUCKET) throw Error('Invalid bucket')
  const team=env.SOCIAL_VERCEL_TEAM
  if(!team || !/^[a-z0-9][a-z0-9-]{0,63}$/.test(team)) throw Error('Invalid team')
  const role=env.SOCIAL_AWS_ROLE_ARN
  if(role!==`arn:aws:iam::${expectedOwner}:role/miau-social-media-${kind}-${env.VERCEL_ENV}`) throw Error('Invalid AWS role')
  const database=new URL(env.SOCIAL_DATABASE_URL)
  if(!['postgresql:','postgres:'].includes(database.protocol) ||
      database.searchParams.get('sslmode')!=='verify-full' ||
      ['sslrootcert','sslkey','sslcert'].some(k=>database.searchParams.has(k))) throw Error('TLS required')
  const username=decodeURIComponent(database.username).split('.')[0]
  if(username!=='miauboxd_media_'+kind) throw Error('Dedicated database identity required')
  return {bucket,expectedOwner,role,database:database.toString(),project,team}
}
export function verifyOidc(token, config, env) {
  if(typeof token!=='string'||token.length>8192) throw Error('Missing identity')
  const claim=JSON.parse(Buffer.from(token.split('.')[1],'base64url').toString())
  if(claim.sub!==`owner:${config.team}:project:${config.project}:environment:${env.VERCEL_ENV}` ||
      claim.aud!==`https://vercel.com/${config.team}` ||
      ![`https://oidc.vercel.com/${config.team}`,'https://oidc.vercel.com'].includes(claim.iss)) throw Error('Unexpected identity')
  // AWS STS independently verifies the signature against the OIDC provider.
}
export async function openRuntime(req,kind,env=process.env) {
  const config=runtimeConfig(env,kind)
  const token=req.headers.get('x-vercel-oidc-token')
  verifyOidc(token,config,env)
  const sts=new STSClient({region:env.AWS_REGION,maxAttempts:2})
  let s3,pool
  try{
    const {Credentials:c}=await sts.send(new AssumeRoleWithWebIdentityCommand({RoleArn:config.role,
      WebIdentityToken:token,RoleSessionName:'miau-media-'+kind,DurationSeconds:900}))
    if(!c?.AccessKeyId || !c.SecretAccessKey || !c.SessionToken) throw Error('No temporary credentials')
    s3=new S3Client({region:env.AWS_REGION,maxAttempts:2,credentials:{
      accessKeyId:c.AccessKeyId,secretAccessKey:c.SecretAccessKey,sessionToken:c.SessionToken}})
    const version=await s3.send(new GetBucketVersioningCommand({Bucket:config.bucket,ExpectedBucketOwner:config.expectedOwner}))
    if(version.Status!=='Enabled') throw Error('Versioning required')
    pool=new pg.Pool({connectionString:config.database,max:1,statement_timeout:5000,connectionTimeoutMillis:5000})
    return {...config,s3,pool,async close(){try{await pool.end()}finally{s3.destroy()}}}
  }catch(e){try{await pool?.end()}finally{s3?.destroy()}throw e}
  finally{sts.destroy()}
}
