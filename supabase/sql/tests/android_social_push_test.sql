begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('pushalpha','Alpha');
update public.miauboxd_social_profiles set notify_social=true,is_private=false;
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'10000000-0000-0000-0000-000000000001',repeat('a',40));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('pushbeta','Beta');
do $$ begin
 if exists(select 1 from public.miauboxd_android_push_devices) then raise exception 'Foreign device visible'; end if;
 begin
  insert into public.miauboxd_android_push_devices(user_id,device_id,token)
  values('00000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002',repeat('b',40));
  raise exception 'Foreign registration allowed';
 exception when insufficient_privilege then null; end;
 if has_function_privilege('authenticated','public.miauboxd_android_push_claim(integer)','EXECUTE') then
  raise exception 'Client can claim queue';
 end if;
end $$;
reset role;
insert into public.miauboxd_social_follows(follower_id,followed_id,accepted)
values('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001',true);
-- Direct fixture inserts model canonical notices, independent of follow triggers.
insert into public.miauboxd_social_notifications(recipient,actor,kind)
values('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',1)
on conflict do nothing;
do $$ declare j record; begin
 if public.miauboxd_android_push_collect()<>1 then raise exception 'Notice not queued'; end if;
 if public.miauboxd_android_push_collect()<>0 then raise exception 'Duplicate job'; end if;
 select * into j from public.miauboxd_android_push_claim(10);
 if j.job_id is null then raise exception 'No claimed job'; end if;
 if (select count(*) from public.miauboxd_android_push_target(j.job_id,j.claim_id))<>1 then raise exception 'No authorized target'; end if;
 update public.miauboxd_social_notifications set seen=true where recipient='00000000-0000-0000-0000-000000000001';
 if exists(select 1 from public.miauboxd_android_push_target(j.job_id,j.claim_id)) then raise exception 'Read notice still deliverable'; end if;
 if not public.miauboxd_android_push_finish(j.job_id,j.claim_id,'failed',null) then raise exception 'Claim not finished'; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_android_push_devices where user_id=auth.uid();
reset role;
do $$ begin
 if exists(select 1 from public.miauboxd_android_push_jobs) then raise exception 'Revoked device jobs survive'; end if;
end $$;
rollback;
