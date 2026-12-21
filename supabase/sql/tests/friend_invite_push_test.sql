begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('invite_1','Sender',false,true,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'10000000-0000-0000-0000-000000000001',repeat('a',40));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('invite_2','Recipient',false,true,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'10000000-0000-0000-0000-000000000002',repeat('b',40));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable,notify_social)
values('invite_3','Unrelated',false,true,true);
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'10000000-0000-0000-0000-000000000003',repeat('c',40));

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select public.miauboxd_friendship_change('00000000-0000-0000-0000-000000000002','request');
reset role;
insert into public.miauboxd_friendships(member_low,member_high,requested_by,imported)
values ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003',
        '00000000-0000-0000-0000-000000000001',true);

-- The setup runs inside one transaction; model a request already due at collection.
update public.miauboxd_friendships set requested_at=now() where not imported;
set local role service_role;
do $$ declare
  recipient constant uuid:='00000000-0000-0000-0000-000000000002';
  j record;
begin
  if has_function_privilege('authenticated','public.miauboxd_android_friend_invite_collect()','execute')
     or has_function_privilege('anon','public.miauboxd_android_friend_invite_target(bigint,uuid)','execute') then
    raise exception 'A client can read or enqueue push delivery targets';
  end if;
  if public.miauboxd_android_friend_invite_collect()<>1 then raise exception 'Expected just one new invitation'; end if;
  if public.miauboxd_android_friend_invite_collect()<>0 then raise exception 'Duplicate invitation push'; end if;
  select * into j from public.miauboxd_android_push_claim(10);
  if (select user_id from public.miauboxd_android_friend_invite_target(j.job_id,j.claim_id)) is distinct from recipient then
    raise exception 'Wrong invitation recipient';
  end if;
  if exists(select 1 from public.miauboxd_android_friend_invite_target(j.job_id,gen_random_uuid())) then
    raise exception 'Unexpected delivery with mismatched claim';
  end if;
end $$;
reset role;

-- Preferences and resolution are rechecked after claiming, not only at collection.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
update public.miauboxd_social_profiles set notify_social=false
where user_id='00000000-0000-0000-0000-000000000002';
reset role;
do $$ begin
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_invite_target(j.job_id,j.claim_id)) then
    raise exception 'Disabled notifications still deliver';
  end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
update public.miauboxd_social_profiles set notify_social=true
where user_id='00000000-0000-0000-0000-000000000002';
select public.miauboxd_friendship_change(
  '00000000-0000-0000-0000-000000000001','accept',
  (select request_id from public.miauboxd_friendship_status('00000000-0000-0000-0000-000000000001')));
reset role;
do $$ begin
  if exists(select 1 from public.miauboxd_android_push_jobs j
      cross join lateral public.miauboxd_android_friend_invite_target(j.job_id,j.claim_id)) then
    raise exception 'Resolved invitation still delivers';
  end if;
end $$;
rollback;
