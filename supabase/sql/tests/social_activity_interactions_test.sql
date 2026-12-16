begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_progress=true,share_activity=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now()-interval '2 hours',
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',1,'total',10)),'[]');
select public.miauboxd_social_sync_v5('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002',now()-interval '1 hour',
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',2,'total',10,'episode',2,'event_at',now()-interval '90 minutes')),'[]');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false;
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
do $t$
declare root uuid:=(select id from public.miauboxd_social_activity);
 reply uuid:='20000000-0000-0000-0000-000000000001';
begin
 if root is null then raise exception 'Missing activity'; end if;
 perform public.miauboxd_social_set_activity_like(root,root,null,true);
 perform public.miauboxd_social_set_activity_like(root,root,null,true);
 if (select total from public.miauboxd_social_activity_reactions(root,array[root]))<>1 then raise exception 'Duplicate like'; end if;
 perform public.miauboxd_social_send_activity_reply(reply,root,'00000000-0000-0000-0000-000000000001','Agree');
 perform public.miauboxd_social_send_activity_reply(reply,root,'00000000-0000-0000-0000-000000000001','Agree');
 if (select count(*) from public.miauboxd_social_activity_replies)<>1 then raise exception 'Duplicate reply'; end if;
 perform set_config('miauboxd.test_old_activity',root::text,true);
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_social_sync_v5('10000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000003',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',3,'total',10,'episode',3,'event_at',now()-interval '20 minutes')),'[]');
do $t$ begin
 if (select id from public.miauboxd_social_activity)=current_setting('miauboxd.test_old_activity')::uuid then raise exception 'Old event identity reused'; end if;
 if exists(select 1 from public.miauboxd_social_activity_replies) or exists(select 1 from public.miauboxd_social_activity_likes) then raise exception 'Old interactions retained'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 begin
  perform public.miauboxd_social_send_activity_reply('20000000-0000-0000-0000-000000000002',current_setting('miauboxd.test_old_activity')::uuid,'00000000-0000-0000-0000-000000000001','Stale');
  raise exception 'Stale activity accepted';
 exception when insufficient_privilege or foreign_key_violation then null;
 end;
end $t$;
rollback;
