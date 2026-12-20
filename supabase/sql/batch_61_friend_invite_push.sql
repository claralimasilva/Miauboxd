-- Queue new friendship invitations only. Does not turn on dispatch or send notifications.
begin;
alter table public.miauboxd_android_push_jobs
  drop constraint miauboxd_android_push_jobs_kind_check;
alter table public.miauboxd_android_push_jobs
  add constraint miauboxd_android_push_jobs_kind_check check (kind between 0 and 8);

-- The dispatcher already runs as service_role; grant just the columns used here.
grant select(user_id,moderated,notify_social,discoverable,is_private)
  on public.miauboxd_social_profiles to service_role;
grant select(blocker_id,blocked_id) on public.miauboxd_social_blocks to service_role;

create index miauboxd_friendships_push_pending
  on public.miauboxd_friendships(requested_at,request_id)
  where not imported and accepted_at is null;

create function public.miauboxd_android_friend_invite_visible(p_request uuid,p_recipient uuid)
returns boolean language sql stable security invoker set search_path='' as $$
  select exists (
    select 1
    from public.miauboxd_friendships f
    join public.miauboxd_social_profiles sender on sender.user_id=f.requested_by
    join public.miauboxd_social_profiles recipient on recipient.user_id=p_recipient
    where f.request_id=p_request and p_recipient in (f.member_low,f.member_high)
      and p_recipient<>f.requested_by and not f.imported and f.accepted_at is null
      and f.requested_at>now()-interval '15 minutes'
      and not sender.moderated and not recipient.moderated and recipient.notify_social
      and (sender.discoverable or not sender.is_private)
      and not exists (
        select 1 from public.miauboxd_social_blocks b
        where (b.blocker_id=f.requested_by and b.blocked_id=p_recipient)
           or (b.blocker_id=p_recipient and b.blocked_id=f.requested_by)
      )
  );
$$;
revoke all on function public.miauboxd_android_friend_invite_visible(uuid,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_friend_invite_visible(uuid,uuid) to service_role;

create function public.miauboxd_android_friend_invite_collect()
returns integer language plpgsql security invoker set search_path='' as $$
declare n integer;
begin
  insert into public.miauboxd_android_push_jobs(user_id,device_id,event_key,notice_id,kind,due_at,expires_at)
  select d.user_id,d.device_id,'friend:'||f.request_id::text,f.request_id,8,
    f.requested_at,f.requested_at+interval '15 minutes'
  from public.miauboxd_friendships f
  join public.miauboxd_android_push_devices d
    on d.user_id=case when f.requested_by=f.member_low then f.member_high else f.member_low end
  where not f.imported and f.accepted_at is null and f.requested_at>now()-interval '15 minutes'
    and d.registered_at<=f.requested_at and d.refreshed_at>now()-interval '30 days'
    and public.miauboxd_android_friend_invite_visible(f.request_id,d.user_id)
    and not exists(select 1 from public.miauboxd_android_push_jobs j
      where j.user_id=d.user_id and j.device_id=d.device_id and j.event_key='friend:'||f.request_id::text)
  order by f.requested_at,f.request_id,d.device_id
  limit 100
  on conflict(user_id,device_id,event_key) do nothing;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miauboxd_android_friend_invite_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_android_friend_invite_collect() to service_role;

create function public.miauboxd_android_friend_invite_target(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path='' as $$
  select j.user_id,j.device_id,d.token,j.event_key,j.kind,j.expires_at
  from public.miauboxd_android_push_jobs j
  join public.miauboxd_android_push_devices d using(user_id,device_id)
  join public.miauboxd_friendships f on f.request_id=j.notice_id
  where j.job_id=p_job and j.claim_id=p_claim and j.kind=8 and j.state='sending'
    and j.lease_until>now() and j.expires_at>now() and j.event_key='friend:'||f.request_id::text
    and d.registered_at<=f.requested_at and d.refreshed_at>now()-interval '30 days'
    and public.miauboxd_android_friend_invite_visible(f.request_id,j.user_id)
$$;
revoke all on function public.miauboxd_android_friend_invite_target(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_friend_invite_target(bigint,uuid) to service_role;
commit;
