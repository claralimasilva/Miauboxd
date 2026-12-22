import {PGlite} from '@electric-sql/pglite';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
const db = new PGlite();
const candidate=await readFile(new URL('../hosted/batch_68_oauth_current_routes.sql',import.meta.url),'utf8');
await db.exec(await readFile(new URL('./fixtures/batch_68_oauth_fixture.sql',import.meta.url),'utf8'));
await db.exec(await readFile(new URL('./fixtures/pre_request_after_67.sql',import.meta.url),'utf8'));
await db.exec(candidate);
const def1=(await db.query("select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) as d")).rows[0].d;
await db.exec(candidate);
const def2=(await db.query("select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) as d")).rows[0].d;
if(def1!==def2) throw Error('not idempotent');
const routes=['/miauboxd_award_suggestions','/miauboxd_friendships','/rpc/miauboxd_welcome_suggestions'];
let passed=0;
for(const client of ['miauboxd','miau-treino','miauyomi','miaugic'])for(const route of routes)for(const method of ['GET','POST','PATCH','DELETE']) {
 await db.query("select set_config('request.jwt.claims',$1,false),set_config('request.path',$2,false),set_config('request.method',$3,false)",[JSON.stringify({client_id:client}),route,method]);
 const expected=client==='miauboxd' && (route.startsWith('/rpc/')?method==='POST':method==='GET');
 let ok=true;try{await db.query('select miau_oauth_private.pre_request()');}catch(e){if(e.code!=='42501')throw e;ok=false;}
 if(ok!==expected)throw Error(client+' '+route+' '+method+' unexpectedly '+ok);passed++;
}
for(const [client,route,method] of [['miauboxd','/rpc/miauboxd_friends_work_invite','POST'],['miauyomi','/rpc/miauyomi_save_library','POST'],['miau-treino','/rpc/gymiau_action','POST'],['miaugic','/miaugic_victory_backups','GET']]){
 await db.query("select set_config('request.jwt.claims',$1,false),set_config('request.path',$2,false),set_config('request.method',$3,false)",[JSON.stringify({client_id:client}),route,method]); await db.query('select miau_oauth_private.pre_request()');passed++;
}
for(const tab of ['miauboxd_award_suggestions','miauboxd_friendships']){let x=(await db.query("select has_table_privilege('anon',$1,'SELECT') as anon,has_table_privilege('authenticated',$1,'INSERT,UPDATE,DELETE') as writable",['public.'+tab])).rows[0];if(x.anon||x.writable)throw Error('unexpected ACL');passed++;}
if((await db.query("select has_function_privilege('anon','public.miauboxd_welcome_suggestions()','execute') as can")).rows[0].can)throw Error('anon function');passed++;
console.log('passed',passed,'idempotency true sha256',createHash('sha256').update(candidate).digest('hex')); await db.close();
