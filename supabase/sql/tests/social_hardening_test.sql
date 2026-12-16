begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',9,'review','Great')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
do $t$
declare root uuid:=(select id from public.miauboxd_social_reviews);
begin
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 perform public.miauboxd_social_set_review_like(root,root,null,false);
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 begin
   perform miauboxd_private.clean_social_expired(10);
   raise exception 'Client allowed maintenance';
 exception when insufficient_privilege then null;
 end;
end $t$;
reset role;
do $t$ begin
 if (select used from miauboxd_private.write_budget where actor='00000000-0000-0000-0000-000000000002' and bucket=0) is distinct from 2 then raise exception 'Retry counted or unlike reset budget'; end if;
end $t$;
update miauboxd_private.write_budget set used=120 where bucket=0;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$
declare root uuid:=(select id from public.miauboxd_social_reviews);
begin
 perform public.miauboxd_social_set_review_like(root,root,null,false);
 begin
  perform public.miauboxd_social_set_review_like(root,root,null,true);
  raise exception 'Quota bypassed';
 exception when invalid_parameter_value then null;
 end;
end $t$;
reset role;
update miauboxd_private.write_budget set window_start=now()-interval '3 days';
select miauboxd_private.clean_social_expired(10);
do $t$ begin
 if exists(select 1 from miauboxd_private.write_budget) then raise exception 'Expired quota retained'; end if;
 if not exists(select 1 from public.miauboxd_social_reviews) then raise exception 'Maintenance removed reviews'; end if;
 if exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relkind='r' and
  (n.nspname='miauboxd_private' or (n.nspname='public' and c.relname like 'miauboxd_social_%')) and
  (not c.relrowsecurity or has_table_privilege('anon',c.oid,'SELECT') or has_table_privilege('anon',c.oid,'INSERT'))) then
   raise exception 'Unsafe social table';
 end if;
 if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where
  (n.nspname='miauboxd_private' or (n.nspname='public' and p.proname like 'miauboxd_social_%')) and
  (has_function_privilege('anon',p.oid,'EXECUTE') or (n.nspname='public' and p.prosecdef))) then
   raise exception 'Unsafe social function';
 end if;
end $t$;
-- Account deletion cascades through private/social data.
delete from auth.users where id='00000000-0000-0000-0000-000000000001';
do $t$ begin
 if exists(select 1 from public.miauboxd_social_reviews) or exists(select 1 from public.miauboxd_social_works) then raise exception 'Deleted account content retained'; end if;
end $t$;
rollback;
