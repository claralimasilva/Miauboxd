begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',9,'review','Oi @beta')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
update public.miauboxd_social_profiles set username='beta_new';
do $t$
declare root uuid:=(select id from public.miauboxd_social_reviews);
begin
 if public.miauboxd_social_resolve_mention(0::smallint,root,'beta') is distinct from auth.uid() then raise exception 'Mention lost after rename'; end if;
 perform public.miauboxd_social_report(0::smallint,root,0::smallint);
 perform public.miauboxd_social_report(0::smallint,root,0::smallint);
 if (select count(*) from public.miauboxd_social_reports)<>1 then raise exception 'Duplicate report'; end if;
 begin
   update public.miauboxd_social_reports set state=1;
   raise exception 'Reporter can moderate';
 exception when insufficient_privilege then null;
 end;
 perform set_config('miauboxd.test_report',(select id::text from public.miauboxd_social_reports),true);
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_reports) then raise exception 'Reporter identity leaked'; end if;
end $t$;
reset role;
select miauboxd_private.resolve_report(current_setting('miauboxd.test_report')::uuid,true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_reviews) then raise exception 'Moderated content visible'; end if;
 if exists(select 1 from miauboxd_private.mention_links) then raise exception 'Hidden mention leaked'; end if;
 if (select state from public.miauboxd_social_reports)<>1 then raise exception 'Decision not saved'; end if;
end $t$;
rollback;
