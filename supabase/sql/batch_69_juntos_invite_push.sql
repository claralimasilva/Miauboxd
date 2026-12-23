-- Queue push for new Juntos invitations only. Run after batches 61, 62 and 65.
-- Does not turn on dispatch: MIAU_JUNTOS_INVITE_PUSH_ENABLED stays off by default.
begin;
alter table public.miauboxd_android_push_jobs
  drop constraint miauboxd_android_push_jobs_kind_check;
alter table public.miauboxd_android_push_jobs
  add constraint miauboxd_android_push_jobs_kind_check check (kind between 0 and 10);

create index if not exists friends_work_push_pending
  on miauboxd_private.friends_work_members(invited_at,group_id)
  where state='pending';

-- An invitation has no id of its own: the group and the moment it was sent
-- identify it, so inviting again after a new friendship is a new event.
create function miauboxd_private.juntos_invite_key(p_group uuid,p_invited timestamptz)
returns text language sql immutable strict set search_path='' as $$
  select 'juntos:'||p_group::text||':'||(extract(epoch from p_invited)*1000000)::bigint::text
$$;

-- Private tables stay closed to service_role; these functions return only what
-- the queue needs, never the title, the work or anyone's progress.
create function miauboxd_private.juntos_invite_visible(p_group uuid,p_recipient uuid,p_invited timestamptz)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(
    select 1
    from miauboxd_private.friends_work_members m
    join miauboxd_private.friends_work_groups g on g.id=m.group_id
    join public.miauboxd_social_profiles recipient on recipient.user_id=m.user_id
    where m.group_id=p_group and m.user_id=p_recipient and m.invited_at=p_invited
      and m.user_id<>g.owner_id and m.state='pending'
      and m.invited_at>now()-interval '15 minutes'
      and recipient.notify_social
      -- Friendship still accepted, nobody moderated, no block either way.
      and m.friendship_request=miauboxd_private.friends_work_pair(m.user_id,g.owner_id)
  )
$$;

create function miauboxd_private.juntos_invite_pending()
returns table(group_id uuid,user_id uuid,invited_at timestamptz)
language sql stable security definer set search_path='' as $$
  select m.group_id,m.user_id,m.invited_at
  from miauboxd_private.friends_work_members m
  where m.state='pending' and m.invited_at>now()-interval '15 minutes'
    and miauboxd_private.juntos_invite_visible(m.group_id,m.user_id,m.invited_at)
$$;
revoke all on function miauboxd_private.juntos_invite_key(uuid,timestamptz),
  miauboxd_private.juntos_invite_visible(uuid,uuid,timestamptz),
  miauboxd_private.juntos_invite_pending() from public,anon,authenticated;
grant usage on schema miauboxd_private to service_role;
grant execute on function miauboxd_private.juntos_invite_key(uuid,timestamptz),
  miauboxd_private.juntos_invite_visible(uuid,uuid,timestamptz),
  miauboxd_private.juntos_invite_pending() to service_role;

create function public.miauboxd_android_juntos_invite_collect()
returns integer language plpgsql security invoker set search_path='' as $$
declare n integer;
begin
  insert into public.miauboxd_android_push_jobs(user_id,device_id,event_key,notice_id,kind,due_at,expires_at)
  select d.user_id,d.device_id,miauboxd_private.juntos_invite_key(i.group_id,i.invited_at),
    i.group_id,10,i.invited_at,i.invited_at+interval '15 minutes'
  from miauboxd_private.juntos_invite_pending() i
  join public.miauboxd_android_push_devices d on d.user_id=i.user_id
  where d.registered_at<=i.invited_at and d.refreshed_at>now()-interval '30 days'
    and not exists(select 1 from public.miauboxd_android_push_jobs j
      where j.user_id=d.user_id and j.device_id=d.device_id
        and j.event_key=miauboxd_private.juntos_invite_key(i.group_id,i.invited_at))
  order by i.invited_at,i.group_id,d.device_id
  limit 100
  on conflict(user_id,device_id,event_key) do nothing;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miauboxd_android_juntos_invite_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_android_juntos_invite_collect() to service_role;

create function public.miauboxd_android_juntos_invite_target(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path='' as $$
  select j.user_id,j.device_id,d.token,j.event_key,j.kind,j.expires_at
  from public.miauboxd_android_push_jobs j
  join public.miauboxd_android_push_devices d using(user_id,device_id)
  where j.job_id=p_job and j.claim_id=p_claim and j.kind=10 and j.state='sending'
    and j.lease_until>now() and j.expires_at>now()
    and d.refreshed_at>now()-interval '30 days'
    -- due_at moves on a retry; the invitation time is expires_at minus 15 minutes.
    and d.registered_at<=j.expires_at-interval '15 minutes'
    and j.event_key=miauboxd_private.juntos_invite_key(j.notice_id,j.expires_at-interval '15 minutes')
    and miauboxd_private.juntos_invite_visible(j.notice_id,j.user_id,j.expires_at-interval '15 minutes')
$$;
revoke all on function public.miauboxd_android_juntos_invite_target(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_juntos_invite_target(bigint,uuid) to service_role;
commit;
