-- Verifies that kind=9 friend activity pushes survive transient retries
-- without losing eligibility checks, lease checks, or idempotency.
begin;
delete from public.miauboxd_android_push_jobs;
delete from public.miauboxd_android_push_devices;
delete from public.miauboxd_community_posts;
delete from public.miauboxd_social_activity;
delete from public.miauboxd_social_reviews;
delete from public.miauboxd_social_works;
delete from public.miauboxd_friendships;
delete from public.miauboxd_social_profiles;

set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('retry_a','Retry A',false,true);
update public.miauboxd_social_profiles
  set share_library=true,share_reviews=true,share_activity=true,share_progress=true
where user_id=auth.uid();

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('retry_b','Retry B',false,true,true);

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_friendship_change('00000000-0000-0000-0000-000000000002','request');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
select public.miauboxd_friendship_change(
  '00000000-0000-0000-0000-000000000001','accept',
  (select request_id from public.miauboxd_friendship_status('00000000-0000-0000-0000-000000000001')));

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_social_sync_v5(
  '00000000-0000-0000-0000-000000000000','10000000-0000-0000-0000-000000000001',now(),
  jsonb_build_array(jsonb_build_object(
    'work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,
    'title','Série fictícia','catalog_id','test:retry:0','platform',0)),
  '[]',
  jsonb_build_array(jsonb_build_object(
    'work_key',repeat('a',64),'kind',0,'catalog_id','test:retry:0',
    'episode',0,'rating',9,'review','Resenha fictícia de retry')));

insert into public.miauboxd_community_posts(id,work_key,kind,catalog_id,episode,is_episode_comment,body)
values ('41000000-0000-0000-0000-000000000001',repeat('a',64),0,'test:retry:0',3,true,'Comentário de retry');
reset role;

-- Place friendship acceptance and floor before the event revision, and keep
-- the event revision 10s before now() so due_at advances strictly on retry
-- while remaining immediately claimable inside this single transaction.
update public.miauboxd_friendships
  set requested_at=now()-interval '3 minutes',
      accepted_at=now()-interval '2 minutes'
 where member_low='00000000-0000-0000-0000-000000000001'
   and member_high='00000000-0000-0000-0000-000000000002';

update public.miauboxd_social_reviews set published_at=now()-interval '10 seconds'
 where catalog_id='test:retry:0';
update public.miauboxd_community_posts set created_at=now()-interval '10 seconds'
 where id='41000000-0000-0000-0000-000000000001';
insert into public.miauboxd_social_activity(id,user_id,work_key,happened_at)
values ('41000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001',repeat('a',64),now()-interval '10 seconds');

update miauboxd_private.friend_activity_push_floor
  set active_after=now()-interval '2 minutes',
      mode='pilot',
      pilot_a='00000000-0000-0000-0000-000000000001',
      pilot_b='00000000-0000-0000-0000-000000000002'
 where singleton;

set local role service_role;
do $$ declare
  recipient constant uuid:='00000000-0000-0000-0000-000000000002';
  n integer;
  j record;
  t record;
  first_due timestamptz;
  retry_due timestamptz;
  seen_sources text[] := '{}';
begin
  if has_function_privilege('anon','public.miauboxd_android_friend_activity_target(bigint,uuid)','EXECUTE')
     or has_function_privilege('authenticated','public.miauboxd_android_friend_activity_target(bigint,uuid)','EXECUTE') then
    raise exception 'Client can execute friend activity target lookup';
  end if;

  insert into public.miauboxd_android_push_devices(user_id,device_id,token,registered_at)
  values (recipient,'21000000-0000-0000-0000-000000000001',repeat('r',40),now()-interval '1 minute');

  n := public.miauboxd_android_friend_activity_collect();
  if n <> 3 then
    raise exception 'Expected 3 friend activity jobs (review, post, activity), got %', n;
  end if;

  -- Claim all 3 jobs, simulate a transient FCM failure ('retry') on each one,
  -- verify due_at moved forward and state returned to 'pending'.
  for j in select * from public.miauboxd_android_push_claim(10) order by job_id loop
    select due_at into first_due from public.miauboxd_android_push_jobs where job_id=j.job_id;
    select * into t from public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id);
    if t.user_id is distinct from recipient or t.kind <> 9 then
      raise exception 'Attempt 1 lost friend activity target for job %', j.job_id;
    end if;
    if not public.miauboxd_android_push_finish(j.job_id,j.claim_id,'retry') then
      raise exception 'Retry transition refused for job %', j.job_id;
    end if;
    select due_at into retry_due from public.miauboxd_android_push_jobs where job_id=j.job_id;
    if retry_due <= first_due then
      raise exception 'Retry did not advance due_at for job %', j.job_id;
    end if;
  end loop;

  if (select count(*) from public.miauboxd_android_push_jobs where kind=9 and state='pending' and attempts=1) <> 3 then
    raise exception 'Retried kind=9 jobs did not return to pending state';
  end if;

  -- Make retried jobs due at now() (10s after original revision, so due_at <> revision).
  update public.miauboxd_android_push_jobs
    set due_at = now()
  where kind=9 and state='pending';

  for j in select * from public.miauboxd_android_push_claim(10) order by job_id loop
    select * into t from public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id);
    if t.user_id is distinct from recipient or t.kind <> 9 then
      raise exception 'Attempt 2 lost friend activity target after retry for job %', j.job_id;
    end if;
    if exists(select 1 from public.miauboxd_android_friend_activity_target(j.job_id,gen_random_uuid())) then
      raise exception 'Retry allowed a wrong claim_id';
    end if;
    seen_sources := array_append(seen_sources, split_part(t.event_key,':',2));
    if not public.miauboxd_android_push_finish(j.job_id,j.claim_id,'sent') then
      raise exception 'Sent transition refused on attempt 2 for job %', j.job_id;
    end if;
  end loop;

  if array_length(seen_sources, 1) <> 3
     or not ('review' = any(seen_sources) and 'post' = any(seen_sources) and 'activity' = any(seen_sources)) then
    raise exception 'Missing source after retry: %', seen_sources;
  end if;

  -- Idempotency: re-collecting after sent must not queue duplicates.
  if public.miauboxd_android_friend_activity_collect() <> 0 then
    raise exception 'Repeated collection queued duplicate job after retry/sent';
  end if;
end $$;

-- Verify retry security guards: tampered expires_at, late registration, and opt-out still block attempt 2.
reset role;
delete from public.miauboxd_social_activity;
insert into public.miauboxd_social_activity(id,user_id,work_key,happened_at)
values ('41000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000001',repeat('a',64),now()-interval '10 seconds');

set local role service_role;
do $$ declare
  j record;
begin
  if public.miauboxd_android_friend_activity_collect() <> 1 then
    raise exception 'Expected guard fixture job';
  end if;
  select * into j from public.miauboxd_android_push_claim(1);
  if not public.miauboxd_android_push_finish(j.job_id,j.claim_id,'retry') then
    raise exception 'Guard fixture retry refused';
  end if;
  update public.miauboxd_android_push_jobs set due_at=now() where job_id=j.job_id;
  select * into j from public.miauboxd_android_push_claim(1);
  if not exists(select 1 from public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)) then
    raise exception 'Guard fixture not deliverable on attempt 2';
  end if;

  -- Tampering with expires_at breaks the revision/event_key match.
  update public.miauboxd_android_push_jobs set expires_at=expires_at+interval '1 second' where job_id=j.job_id;
  if exists(select 1 from public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)) then
    raise exception 'Tampered expires_at was accepted on retry';
  end if;
  update public.miauboxd_android_push_jobs set expires_at=expires_at-interval '1 second' where job_id=j.job_id;
end $$;

-- A device registered after the event (even before the retried due_at) must not receive it.
reset role;
update public.miauboxd_android_push_devices set registered_at=now()-interval '5 seconds'
 where device_id='21000000-0000-0000-0000-000000000001';
set local role service_role;
do $$ begin
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)
      where j.kind=9 and j.state='sending') then
    raise exception 'Device registered after event received retried push';
  end if;
end $$;
reset role;
update public.miauboxd_android_push_devices set registered_at=now()-interval '1 minute'
 where device_id='21000000-0000-0000-0000-000000000001';

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
update public.miauboxd_social_profiles set notify_social=false where user_id=auth.uid();
reset role;

set local role service_role;
do $$ begin
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)
      where j.kind=9 and j.state='sending') then
    raise exception 'Opt-out did not block retried friend activity push';
  end if;
end $$;

rollback;
