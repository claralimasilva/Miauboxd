begin;
-- Server-authorized replacement of an upcoming device schedule. Never touch
-- another account's subscription; preserve sent records to deduplicate.
create or replace function public.miau_web_push_replace_schedule(
  p_user uuid,p_endpoint text,p_kind text,p_events jsonb
) returns integer language plpgsql security invoker set search_path=''
as $$
declare n integer;
begin
  if p_kind not in ('episode','reminder') or jsonb_typeof(p_events) <> 'array'
      or jsonb_array_length(p_events)>100 then raise exception 'invalid schedule'; end if;
  perform 1 from public.miau_web_push_devices
    where user_id=p_user and app_id='miauboxd' and endpoint=p_endpoint for update;
  if not found then raise exception 'device not registered'; end if;
  if exists(select 1 from jsonb_to_recordset(p_events) as x(event_key text,due_at timestamptz)
    where event_key is null or event_key !~ '^[a-f0-9]{64}$' or due_at is null
      or due_at<now()-interval '5 minutes' or due_at>now()+interval '30 days') then
    raise exception 'invalid event';
  end if;
  delete from public.miau_web_push_jobs j where j.user_id=p_user and j.app_id='miauboxd'
    and j.endpoint=p_endpoint and j.event_kind=p_kind and j.state in ('pending','sending')
    and j.due_at>now() and not exists(
      select 1 from jsonb_to_recordset(p_events) as x(event_key text,due_at timestamptz)
        where x.event_key=j.event_key);
  insert into public.miau_web_push_jobs(user_id,app_id,endpoint,event_key,event_kind,due_at,expires_at)
    select p_user,'miauboxd',p_endpoint,x.event_key,p_kind,x.due_at,x.due_at+interval '6 hours'
    from jsonb_to_recordset(p_events) as x(event_key text,due_at timestamptz)
    on conflict(user_id,app_id,endpoint,event_key) do update
      set due_at=excluded.due_at,expires_at=excluded.expires_at
      where miau_web_push_jobs.state='pending' and miau_web_push_jobs.attempts=0;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miau_web_push_replace_schedule(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.miau_web_push_replace_schedule(uuid,text,text,jsonb) to service_role;

-- Only real recent follows/requests are eligible; never accept a caller's
-- arbitrary recipient. Respect the user's existing social-notification toggle.
create or replace function public.miau_web_push_collect_social()
returns integer language plpgsql security invoker set search_path=''
as $$
declare n integer;
begin
  insert into public.miau_web_push_jobs(user_id,app_id,endpoint,event_key,event_kind,due_at,expires_at)
  select d.user_id,d.app_id,d.endpoint,
    'follow:'||f.follower_id::text||':'||f.followed_id::text||':'||extract(epoch from f.created_at)::text,
    'social',now(),now()+interval '2 hours'
  from public.miauboxd_social_follows f
  join public.miauboxd_social_profiles p on p.user_id=f.followed_id and p.notify_social and not p.moderated
  join public.miau_web_push_devices d on d.user_id=f.followed_id and d.app_id='miauboxd'
  where f.created_at>now()-interval '15 minutes' and d.updated_at<=f.created_at
  and not exists(select 1 from public.miauboxd_social_blocks b
    where (b.blocker_id=f.follower_id and b.blocked_id=f.followed_id) or (b.blocker_id=f.followed_id and b.blocked_id=f.follower_id))
  order by f.created_at desc limit 100
  on conflict(user_id,app_id,endpoint,event_key) do nothing;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miau_web_push_collect_social() from public,anon,authenticated;
grant execute on function public.miau_web_push_collect_social() to service_role;
commit;
