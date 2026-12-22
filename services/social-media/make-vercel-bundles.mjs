import { mkdir, readFile, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { stripTypeScriptTypes } from 'node:module'
const repo=fileURLToPath(new URL('../..',import.meta.url))
const out=process.argv[2]
if(!out)throw Error('Specify an empty destination outside the checkout')
const dest=path.resolve(out)
if(dest===repo||dest.startsWith(repo+'/'))throw Error('Use a destination outside the checkout')
const pkg={private:true,type:'module',engines:{node:'>=24'},dependencies:{'@aws-sdk/client-s3':'3.1195.0','@aws-sdk/client-sts':'3.1195.0',pg:'8.23.1',sharp:'0.35.6'}}
const src=['storage-config.mjs','handler.mjs','media.mjs','vercel-runtime.mjs','vercel-adapter.mjs']
for(const kind of ['gateway','cleanup']){
  const base=path.join(dest,kind)
  await mkdir(dest,{recursive:true})
  await mkdir(base,{recursive:false})
  async function save(file,data){await mkdir(path.dirname(path.join(base,file)),{recursive:true});await writeFile(path.join(base,file),data,{flag:'wx'})}
  await save('package.json',JSON.stringify(pkg,null,2))
  await save('public/index.html','<!doctype html><title>Miauboxd media service</title>')
  for(const file of src){
    const data=await readFile(path.join(repo,'services/social-media',file),'utf8')
    await save('services/social-media/'+file,data.replaceAll(".ts'",".mjs'"))
  }
  for(const file of ['social-media','social-media-http']){
    const data=await readFile(path.join(repo,'supabase/functions/_shared',file+'.ts'),'utf8')
    await save('supabase/functions/_shared/'+file+'.mjs',stripTypeScriptTypes(data,{mode:'strip'}).replaceAll(".ts'",".mjs'"))
  }
  const config={$schema:'https://openapi.vercel.sh/vercel.json',outputDirectory:'public'}
  if(kind==='gateway'){
    const entry=presence=>`import {gatewayAdapter} from '../services/social-media/vercel-adapter.mjs';\nconst handler=gatewayAdapter(${presence});\nexport {handler as GET,handler as POST,handler as DELETE,handler as OPTIONS};\n`
    await save('api/media.mjs',entry(false));await save('api/presence.mjs',entry(true))
    config.rewrites=[
      {source:'/functions/v1/miauboxd-social-media',destination:'/api/media'},
      {source:'/functions/v1/miauboxd-social-media/presence',destination:'/api/presence'}]
    config.functions={'api/*.mjs':{maxDuration:30}}
  }else{
    await save('api/cleanup.mjs',"import {cleanupAdapter} from '../services/social-media/vercel-adapter.mjs';\nexport const POST=cleanupAdapter();\n")
    config.functions={'api/cleanup.mjs':{maxDuration:60,experimentalTriggers:[{type:'schedule/v1beta'}]}}
    config.schedules={'social-media-cleanup':{schedule:'*/15 * * * *',function:'api/cleanup'}}
  }
  await save('vercel.json',JSON.stringify(config,null,2))
}
