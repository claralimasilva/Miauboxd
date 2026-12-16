-- End-to-end authorization scenario in disposable PostgreSQL, never production.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set discoverable=true,share_library=true,share_reviews=true,share_progress=true,share_activity=true,notify_social=true;
select public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now()-interval '2 hours',
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',1,'total',10)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'catalog_id','tmdb:tv:1','episode',1,'rating',9,'review','First')));
select public.miauboxd_social_sync_v5('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002',now()-interval '1 hour',
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0)),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'watched',2,'total',10,'episode',2,'event_at',now()-interval '90 minutes')),
 jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'catalog_id','tmdb:tv:1','episode',1,'rating',9,'review','First')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
update public.miauboxd_social_profiles set is_private=false,notify_social=true;
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
do $t$ begin
 if exists(select 1 from public.miauboxd_social_works) or exists(select 1 from public.miauboxd_social_reviews)
 or exists(select 1 from public.miauboxd_social_activity) then raise exception 'Pending follow exposes data'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_follows set accepted=true;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$
declare root uuid:=(select id from public.miauboxd_social_reviews);
begin
 if root is null or (select count(*) from public.miauboxd_social_activity)<>1 then raise exception 'Approved follower cannot see data'; end if;
 if (select average_rating from public.miauboxd_social_review_summary(0::smallint,'tmdb:tv:1',1)) is distinct from 4.5 then raise exception 'Rating not visible'; end if;
 perform public.miauboxd_social_set_review_like(root,root,null,true);
 perform public.miauboxd_social_send_review_reply('20000000-0000-0000-0000-000000000001',root,'00000000-0000-0000-0000-000000000001','Agree @alpha');
 perform set_config('miauboxd.integration_root',root::text,true);
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
insert into public.miauboxd_social_profiles(username,display_name) values('gamma','Gamma');
do $t$ begin
 if exists(select 1 from public.miauboxd_social_reviews) or exists(select 1 from public.miauboxd_social_replies)
 or exists(select 1 from public.miauboxd_social_activity) or exists(select 1 from public.miauboxd_social_notifications) then raise exception 'Stranger sees restricted content'; end if;
 if (select rating_count from public.miauboxd_social_review_summary(0::smallint,'tmdb:tv:1',1))<>0 then raise exception 'Stranger sees private rating'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_notifications where actor='00000000-0000-0000-0000-000000000002' and kind>2) then raise exception 'Interaction notification missing'; end if;
end $t$;
insert into public.miauboxd_social_blocks(blocked_id) values('00000000-0000-0000-0000-000000000002');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_profiles where username='alpha')
 or exists(select 1 from public.miauboxd_social_works) or exists(select 1 from public.miauboxd_social_reviews)
 or exists(select 1 from public.miauboxd_social_activity) or exists(select 1 from public.miauboxd_social_replies) then raise exception 'Block did not revoke content'; end if;
 begin
  perform public.miauboxd_social_set_review_like(current_setting('miauboxd.integration_root')::uuid,current_setting('miauboxd.integration_root')::uuid,null,true);
  raise exception 'Blocked user can react';
 exception when insufficient_privilege or foreign_key_violation then null;
 end;
end $t$;
reset role;
rollback;
