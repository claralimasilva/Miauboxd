begin;
set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('act_push_a','Act A',false,true);
update public.miauboxd_social_profiles set share_library=true,share_reviews=true,share_activity=true,share_progress=true
where user_id=auth.uid();
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('act_push_b','Act B',false,true,true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('act_push_c','Act C',false,true,true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_friendship_change('00000000-0000-0000-0000-000000000002','request');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.miauboxd_friendship_change(
  '00000000-0000-0000-0000-000000000001','accept',
  (select request_id from public.miauboxd_friendship_status('00000000-0000-0000-0000-000000000001')));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_friendship_change('00000000-0000-0000-0000-000000000003','request');
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),
 (select jsonb_agg(jsonb_build_object('work_key',repeat(to_hex(k+8),64),'kind',k,
    'status',1,'favorite',false,'title','Obra fictícia '||k,'catalog_id','test:friend:'||k,'platform',0))
      from generate_series(0,4) k),
 '[]',
 (select jsonb_agg(jsonb_build_object('work_key',repeat(to_hex(k+8),64),'kind',k,
    'catalog_id','test:friend:'||k,'episode',0,'rating',8,'review','Resenha fictícia '||k))
      from generate_series(0,4) k));
-- These fixtures are projected as an ordinary status change and episode comment.
insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,is_episode_comment,body)
values ('40000000-0000-0000-0000-000000000001',repeat('8',64),0,'test:friend:0',7,true,'Comentário fictício'),
       ('40000000-0000-0000-0000-000000000002',repeat('8',64),0,'test:friend:0',7,true,'Outra coisa @act_push_b');
reset role;
-- Stock post defaults to the transaction timestamp; real posts happen in a later transaction.
update public.miauboxd_community_posts set created_at=clock_timestamp()
 where id in ('40000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000002');
insert into public.miauboxd_social_activity(id,user_id,work_key,happened_at)
values ('40000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000001',repeat('8',64),clock_timestamp());
insert into public.miauboxd_community_posts(id,author_id,work_key,kind,catalog_id,episode,is_episode_comment,body,is_private)
values ('40000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000001',repeat('8',64),0,'test:friend:0',7,true,'Comentário privado',true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$ begin
  if (select count(distinct work->>'kind')
      from public.miauboxd_friend_feed_v1() where event_type='review')<>5 then
    raise exception 'Accepted friend feed must include all five media kinds';
  end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
do $$ begin
  if exists(select 1 from public.miauboxd_friend_feed_v1()) then
    raise exception 'Pending request exposed friend-only feed';
  end if;
end $$;
-- C was pending for the friend-feed assertion above. Now accept that exact
-- friendship and refresh the synthetic publication after this acceptance,
-- so the outsider would otherwise be eligible for the same event.
select public.miauboxd_friendship_change(
  '00000000-0000-0000-0000-000000000001','accept',
  (select request_id from public.miauboxd_friendship_status('00000000-0000-0000-0000-000000000001')));
reset role;
update public.miauboxd_social_reviews set published_at=clock_timestamp()
 where catalog_id like 'test:friend:%';
set local role service_role;
do $$ declare
  recipient constant uuid:='00000000-0000-0000-0000-000000000002';
  stranger constant uuid:='00000000-0000-0000-0000-000000000003';
  event uuid;
begin
  if has_table_privilege('service_role','miauboxd_private.friend_activity_push_floor','UPDATE')
     or has_table_privilege('authenticated','miauboxd_private.friend_activity_push_floor','SELECT')
     or has_table_privilege('anon','miauboxd_private.friend_activity_push_floor','SELECT') then
    raise exception 'Pilot gate is not isolated from clients and dispatcher writes';
  end if;
  select id into event from public.miauboxd_social_reviews where work_key=repeat('c',64);
  if event is null or not exists(select 1 from public.miauboxd_friendships
      where member_low='00000000-0000-0000-0000-000000000001'
      and member_high=stranger and accepted_at is not null) then
    raise exception 'Missing accepted outsider fixture';
  end if;
  insert into public.miauboxd_android_push_devices(user_id,device_id,token,registered_at)
  values (recipient,'20000000-0000-0000-0000-000000000001','synthetic-existing-device-token',now()-interval '1 minute'),
         (recipient,'20000000-0000-0000-0000-000000000002','synthetic-late-registration-token',now()+interval '1 hour'),
         (stranger,'20000000-0000-0000-0000-000000000003','synthetic-outside-friend-token',now()-interval '1 minute');
  if public.miauboxd_friend_activity_eligible(event,'review',recipient) is not null
     or public.miauboxd_android_friend_activity_collect()<>0 then
    raise exception 'Default disabled gate allowed a delivery';
  end if;
end $$;
reset role;
-- Prove the accepted C fixture meets every normal requirement. No collection
-- happens in enabled mode in this transaction.
update miauboxd_private.friend_activity_push_floor set mode='enabled' where singleton;
set local role service_role;
do $$ declare
  event uuid;
begin
  select id into event from public.miauboxd_social_reviews where work_key=repeat('c',64);
  if public.miauboxd_friend_activity_eligible(event,'review','00000000-0000-0000-0000-000000000003') is null then
    raise exception 'Accepted outsider was not otherwise eligible';
  end if;
end $$;
reset role;
-- Pin the pilot to A and B only; the timestamp stays unchanged in this
-- synthetic transaction to exercise preconstructed test fixtures.
update miauboxd_private.friend_activity_push_floor
  set mode='pilot',pilot_a='00000000-0000-0000-0000-000000000001',
      pilot_b='00000000-0000-0000-0000-000000000002'
 where singleton;
set local role service_role;
do $$ declare
  recipient constant uuid:='00000000-0000-0000-0000-000000000002';
  stranger constant uuid:='00000000-0000-0000-0000-000000000003';
  event uuid;
begin
  if has_function_privilege('anon','public.miauboxd_friend_activity_eligible(uuid,text,uuid)','EXECUTE')
     or has_function_privilege('authenticated','public.miauboxd_friend_activity_eligible(uuid,text,uuid)','EXECUTE') then
    raise exception 'Client can check push delivery eligibility';
  end if;
  select id into event from public.miauboxd_social_reviews where work_key=repeat('c',64);
  if event is null then raise exception 'Missing fixture publication'; end if;
  if public.miauboxd_friend_activity_eligible(event,'review',recipient) is null then
    raise exception 'Accepted opted-in friend did not receive eligible new review';
  end if;
  if public.miauboxd_friend_activity_eligible(event,'review',stranger) is not null
     or public.miauboxd_friend_activity_eligible(event,'post',recipient) is not null then
    raise exception 'Unrelated destination or wrong source eligible';
  end if;
  if public.miauboxd_android_friend_activity_collect()<>7 then
    raise exception 'Expected five reviews, an episode comment and an activity';
  end if;
  if not exists(select 1 from public.miauboxd_android_push_jobs
     where kind=9 and notice_id=event and event_key like 'friend-activity:review:%' and user_id=recipient)
     or exists(select 1 from public.miauboxd_android_push_jobs where kind=9 and
       (user_id<>recipient or device_id<>'20000000-0000-0000-0000-000000000001')) then
    raise exception 'New review must reach only the existing device of the accepted friend';
  end if;
  if (select count(*) from public.miauboxd_android_push_jobs where kind=9 and notice_id in
      ('40000000-0000-0000-0000-000000000001','40000000-0000-0000-0000-000000000003'))<>2
    or exists(select 1 from public.miauboxd_android_push_jobs where kind=9 and notice_id in
      ('40000000-0000-0000-0000-000000000002','40000000-0000-0000-0000-000000000004'))
    or not exists(select 1 from public.miauboxd_social_notifications
      where miauboxd_social_notifications.recipient='00000000-0000-0000-0000-000000000002' and kind=5
        and post_id='40000000-0000-0000-0000-000000000002') then
    raise exception 'Activity/comment missing, duplicate mention, or private comment queued';
  end if;
  if public.miauboxd_android_friend_activity_collect()<>0 then
    raise exception 'Repeated collection queued another copy';
  end if;
  if has_function_privilege('authenticated','public.miauboxd_android_friend_activity_collect()','EXECUTE')
     or has_function_privilege('anon','public.miauboxd_android_friend_activity_target(bigint,uuid)','EXECUTE') then
    raise exception 'Client can collect or read targets';
  end if;
  update public.miauboxd_android_push_jobs set state='sending',
    claim_id='30000000-0000-0000-0000-000000000001',lease_until=now()+interval '3 minutes'
    where kind=9 and notice_id=event and event_key like 'friend-activity:review:%';
  if not exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)
      where j.kind=9 and j.notice_id=event)
     or exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,'30000000-0000-0000-0000-000000000002')
      where j.kind=9 and j.notice_id=event) then
    raise exception 'Delivery did not enforce the exact lease';
  end if;
end $$;
reset role;
-- Closing the database gate must reject a previously accepted leased job
-- even while the Edge flag remains enabled.
update miauboxd_private.friend_activity_push_floor
  set mode='disabled',pilot_a=null,pilot_b=null where singleton;
set local role service_role;
do $$ begin
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)
      where j.kind=9) or public.miauboxd_android_friend_activity_collect()<>0 then
    raise exception 'Disabled gate allowed a queued delivery';
  end if;
end $$;
reset role;
update miauboxd_private.friend_activity_push_floor
  set mode='pilot',pilot_a='00000000-0000-0000-0000-000000000001',
      pilot_b='00000000-0000-0000-0000-000000000002'
 where singleton;
set local role service_role;
do $$ begin
  if not exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)
      where j.kind=9) then
    raise exception 'Opt-out fixture has no live leased target before opting out';
  end if;
end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
update public.miauboxd_social_profiles set notify_social=false where user_id=auth.uid();
reset role;
set local role service_role;
do $$ begin
  if exists(select 1 from public.miauboxd_social_reviews r where r.catalog_id like 'test:friend:%'
    and public.miauboxd_friend_activity_eligible(
         r.id,'review','00000000-0000-0000-0000-000000000002') is not null) then
    raise exception 'Opt-out did not remove eligibility';
  end if;
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)
      where j.kind=9) then
    raise exception 'Opt-out did not block a previously queued delivery';
  end if;
end $$;
rollback;
