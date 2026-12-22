import {PGlite} from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const db=new PGlite();
await db.exec(`
create schema auth; create schema miau_oauth_private; create schema miauboxd_private;
create function auth.jwt() returns jsonb language sql stable as $$ select current_setting('request.jwt.claims',true)::jsonb $$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt()->>'sub')::uuid $$;
create table miau_oauth_private.clients(client_id uuid, enabled bool, app_id text);
create table auth.sessions(id uuid, oauth_client_id uuid, user_id uuid, not_after timestamptz);
create table auth.oauth_consents(client_id uuid,user_id uuid, revoked_at timestamptz);
create table public.miauboxd_social_profiles(user_id uuid,moderated bool);
create function miauboxd_private.friends_work_actor() returns uuid language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=auth.uid();
begin
 if actor is null or coalesce(auth.jwt()->>'is_anonymous','false') <> 'false'
 or not exists(select 1 from public.miauboxd_social_profiles p where p.user_id=actor and not p.moderated) then
 raise exception 'account unavailable' using errcode='42501';
 end if; return actor;
end $$;
insert into miau_oauth_private.clients values ('00000000-0000-4000-8000-000000000001',true,'miauboxd'),('00000000-0000-4000-8000-000000000002',true,'miaugic');
insert into auth.sessions values ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000021',null),('00000000-0000-4000-8000-000000000012','00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000021',null);
insert into auth.oauth_consents values ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000021',null),('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000021',null);
insert into public.miauboxd_social_profiles values ('00000000-0000-4000-8000-000000000021',false);
`);
await db.exec(readFileSync(new URL('./app_allowed.sql',import.meta.url),'utf8'));
await db.exec(readFileSync(new URL('./guard.sql',import.meta.url),'utf8'));
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const m={client_id:id(1),session_id:id(11),sub:id(21),is_anonymous:false};
const other={...m,client_id:id(2),session_id:id(12)};
const direct={sub:id(21),is_anonymous:false};
let checks=0;
async function check(name,claims,method,route,allowed,actor=false) {
 await db.query("select set_config('request.jwt.claims',$1,false),set_config('request.method',$2,false),set_config('request.path',$3,false)",[JSON.stringify(claims),method,route]);
 let passed=true; try {await db.query('select miau_oauth_private.pre_request()');if(actor)await db.query('select miauboxd_private.friends_work_actor()');} catch(e){if(e.code!=='42501')throw e;passed=false;}
 assert.equal(passed,allowed,name);checks++;
}
const routes=['list','invited','invite','respond','progress','auto_progress'].map(x=>'/rpc/miauboxd_friends_work_'+x);
for(const route of routes)await check('old scope denied',m,'POST',route,false);
await db.exec(readFileSync(new URL('../../../supabase/sql/hosted/batch_67_juntos_oauth_scope.sql',import.meta.url),'utf8'));
const one=(await db.query("select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) def")).rows[0].def;
await db.exec(readFileSync(new URL('../../../supabase/sql/hosted/batch_67_juntos_oauth_scope.sql',import.meta.url),'utf8'));
assert.equal((await db.query("select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) def")).rows[0].def,one);checks++;
for(const route of routes){
 await check('Miauboxd POST',m,'POST',route,true,true);
 await check('wrong app POST',other,'POST',route,false);
 await check('GET rejected',m,'GET',route,false);
 await check('delete rejected',m,'DELETE',route,false);
 await check('anon denied actor',{},'POST',route,false,true);
 await check('anonymous profile denied actor',{...m,is_anonymous:true},'POST',route,false,true);
 await check('direct normal preserved',direct,'POST',route,true,true);
 await check('forged session denied',{...m,session_id:id(12)},'POST',route,false,true);
}
await check('unknown route remains blocked',m,'POST','/rpc/miauboxd_friends_work_unknown',false);
await check('legacy feed preserved',m,'POST','/rpc/miauboxd_social_feed_v2',true);
await check('other app existing route preserved',other,'POST','/miaugic_victory_backups',true);
await check('not other app route for miau',m,'POST','/miaugic_victory_backups',false);
await db.exec("update auth.oauth_consents set revoked_at=now() where client_id='00000000-0000-4000-8000-000000000001'");
await check('revoked denied',m,'POST',routes[0],false);
console.log(checks+' checks passed');
await db.close();
