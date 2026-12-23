-- Run after friendships, android push, batches 62/65 and batch_69.
begin;
-- Earlier tests may leave accounts behind; this transaction is rolled back.
delete from public.miauboxd_android_push_devices;
delete from public.miauboxd_social_profiles;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('juntos_1','Owner',false,true,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'20000000-0000-0000-0000-000000000001',repeat('a',40));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('juntos_2','Guest',false,true,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'20000000-0000-0000-0000-000000000002',repeat('b',40));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('juntos_3','Unrelated',false,true,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'20000000-0000-0000-0000-000000000003',repeat('c',40));
reset role;
-- Friends with both; only the second account is invited.
insert into public.miauboxd_friendships(member_low,member_high,requested_by,imported,requested_at,accepted_at) values
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000001',true,now()-interval '1 day',now()),
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003',
  '00000000-0000-0000-0000-000000000001',true,now()-interval '1 day',now());

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_friends_work_invite(
 '00000000-0000-0000-0000-000000000002','series:tmdb:tv:1','series','Titulo secreto');
-- Repeating the same invitation is not a new event.
select public.miauboxd_friends_work_invite(
 '00000000-0000-0000-0000-000000000002','series:tmdb:tv:1','series','Titulo secreto');
reset role;
-- One transaction: model an invitation already due when the queue is collected.
update miauboxd_private.friends_work_members set invited_at=now() where state='pending';

create function pg_temp.deliverable() returns integer language sql as $$
  select count(*)::integer from public.miauboxd_android_push_jobs j
  cross join lateral public.miauboxd_android_juntos_invite_target(j.job_id,j.claim_id)
$$;

set local role service_role;
do $$ declare
  j record; t record; n integer;
begin
  if has_function_privilege('authenticated','public.miauboxd_android_juntos_invite_collect()','execute')
     or has_function_privilege('anon','public.miauboxd_android_juntos_invite_target(bigint,uuid)','execute')
     or has_function_privilege('authenticated','miauboxd_private.juntos_invite_pending()','execute')
     or has_function_privilege('authenticated','miauboxd_private.juntos_invite_visible(uuid,uuid,timestamptz)','execute')
     or has_table_privilege('service_role','miauboxd_private.friends_work_groups','select') then
    raise exception 'Juntos invitations are exposed';
  end if;
  n:=public.miauboxd_android_juntos_invite_collect();
  if n<>1 then raise exception 'Expected one invitation, got %',n; end if;
  if public.miauboxd_android_juntos_invite_collect()<>0 then raise exception 'Duplicate invitation push'; end if;
  select * into j from public.miauboxd_android_push_claim(10);
  select * into t from public.miauboxd_android_juntos_invite_target(j.job_id,j.claim_id);
  if t.user_id is distinct from '00000000-0000-0000-0000-000000000002'::uuid or t.kind<>10 then
    raise exception 'Wrong invitation recipient';
  end if;
  if t.event_key !~ '^juntos:[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}:[0-9]{16}$' then
    raise exception 'Unexpected event key %',t.event_key;
  end if;
  if exists(select 1 from public.miauboxd_android_juntos_invite_target(j.job_id,gen_random_uuid())) then
    raise exception 'Delivered with another claim';
  end if;
  -- A temporary failure keeps the invitation deliverable on the next attempt.
  if not public.miauboxd_android_push_finish(j.job_id,j.claim_id,'retry') then raise exception 'Retry refused'; end if;
  update public.miauboxd_android_push_jobs set due_at=now() where job_id=j.job_id;
  select * into j from public.miauboxd_android_push_claim(10);
  if not exists(select 1 from public.miauboxd_android_juntos_invite_target(j.job_id,j.claim_id)) then
    raise exception 'Retry lost the invitation';
  end if;
end $$;
reset role;

-- Everything is checked again right before delivery.
-- State is set directly, without the triggers that require each account's session.
set local session_replication_role=replica;
do $$ begin
  -- The other kinds share the queue and must not pick this job up.
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_push_target(j.job_id,j.claim_id))
    or exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_invite_target(j.job_id,j.claim_id))
    or exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_activity_target(j.job_id,j.claim_id)) then
    raise exception 'Another kind delivered a Juntos invitation';
  end if;

  update public.miauboxd_social_profiles set notify_social=false where username='juntos_2';
  if pg_temp.deliverable()<>0 then raise exception 'Muted account still receives'; end if;
  update public.miauboxd_social_profiles set notify_social=true where username='juntos_2';
  if pg_temp.deliverable()<>1 then raise exception 'Expected a deliverable invitation'; end if;

  update public.miauboxd_social_profiles set moderated=true where username='juntos_1';
  if pg_temp.deliverable()<>0 then raise exception 'Moderated sender still notifies'; end if;
  update public.miauboxd_social_profiles set moderated=false where username='juntos_1';

  update public.miauboxd_android_push_devices set token=repeat('d',40)
    where user_id='00000000-0000-0000-0000-000000000002';
  if (select t.token from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_juntos_invite_target(j.job_id,j.claim_id) t)
     is distinct from repeat('d',40) then raise exception 'Stale token used'; end if;

  update miauboxd_private.friends_work_members set state='accepted' where user_id='00000000-0000-0000-0000-000000000002';
  if pg_temp.deliverable()<>0 then raise exception 'Answered invitation still delivers'; end if;
  update miauboxd_private.friends_work_members set state='pending' where user_id='00000000-0000-0000-0000-000000000002';

  insert into public.miauboxd_social_blocks(blocker_id,blocked_id)
    values('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001');
  if pg_temp.deliverable()<>0 then raise exception 'Blocked sender still notifies'; end if;
end $$;
rollback;

-- Old invitations and devices registered later are never notified.
begin;
-- Earlier tests may leave accounts behind; this transaction is rolled back.
delete from public.miauboxd_android_push_devices;
delete from public.miauboxd_social_profiles;
set local session_replication_role=replica;
insert into public.miauboxd_social_profiles(user_id,username,display_name,is_private,discoverable,notify_social) values
 ('00000000-0000-0000-0000-000000000001','juntos_1','Owner',false,true,true),
 ('00000000-0000-0000-0000-000000000002','juntos_2','Guest',false,true,true);
insert into public.miauboxd_friendships(member_low,member_high,requested_by,imported,requested_at,accepted_at,request_id) values
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000001',true,now()-interval '1 day',now(),'30000000-0000-0000-0000-000000000001');
insert into miauboxd_private.friends_work_groups(id,owner_id,work_key,kind,title)
 values('40000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','film:tmdb:movie:1','film','Titulo');
insert into miauboxd_private.friends_work_members(group_id,user_id,friendship_request,state,invited_at)
 values('40000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',
  '30000000-0000-0000-0000-000000000001','pending',now()-interval '1 minute');
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
 values('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002',repeat('b',40));
do $$ begin
  if public.miauboxd_android_juntos_invite_collect()<>0 then raise exception 'Notified a device registered later'; end if;
  update public.miauboxd_android_push_devices set registered_at=now()-interval '1 day';
  update miauboxd_private.friends_work_members set invited_at=now()-interval '16 minutes';
  if public.miauboxd_android_juntos_invite_collect()<>0 then raise exception 'Notified an old invitation'; end if;
  update miauboxd_private.friends_work_members set invited_at=now()-interval '1 minute';
  if public.miauboxd_android_juntos_invite_collect()<>1 then raise exception 'Recent invitation not queued'; end if;
end $$;
rollback;
