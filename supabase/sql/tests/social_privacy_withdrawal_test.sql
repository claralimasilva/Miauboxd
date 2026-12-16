begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_reviews=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now()-interval '1 hour',
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',9,'review','Great')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
select public.miauboxd_social_withdraw_reviews('[{"kind":1,"catalog_id":"tmdb:movie:1","episode":0}]',now());
do $t$ begin
 if (select count(*) from public.miauboxd_social_reviews)<>1 then raise exception 'Other account withdrew review'; end if;
 perform public.miauboxd_social_report(4::smallint,'00000000-0000-0000-0000-000000000001',0::smallint);
 perform public.miauboxd_social_report(4::smallint,'00000000-0000-0000-0000-000000000001',0::smallint);
 if (select count(*) from public.miauboxd_social_reports)<>1 then raise exception 'Duplicate profile report'; end if;
 perform set_config('miauboxd.test_report',(select id::text from public.miauboxd_social_reports),true);
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_social_withdraw_reviews('[{"kind":1,"catalog_id":"tmdb:movie:1","episode":0}]',now());
do $t$ begin
 if exists(select 1 from public.miauboxd_social_reviews) then raise exception 'Withdrawal failed'; end if;
 if (public.miauboxd_social_sync_v5('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002',now()-interval '30 minutes',
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'status',2,'favorite',false,'title','Film','catalog_id','tmdb:movie:1','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',1,'catalog_id','tmdb:movie:1','episode',0,'rating',9,'review','Stale')))->>'applied')::boolean then raise exception 'Stale review republished'; end if;
end $t$;
reset role;
select miauboxd_private.resolve_report(current_setting('miauboxd.test_report')::uuid,true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_profiles where user_id='00000000-0000-0000-0000-000000000001') then raise exception 'Moderated profile visible'; end if;
 if exists(select 1 from public.miauboxd_social_works where user_id='00000000-0000-0000-0000-000000000001') then raise exception 'Moderated library visible'; end if;
end $t$;
rollback;
