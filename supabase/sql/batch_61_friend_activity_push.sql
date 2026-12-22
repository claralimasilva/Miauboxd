-- Staging only: bounded queue and last-moment eligibility check for friend activity.
-- No scheduled caller, flags, device notifications, or historical jobs.
begin;
alter table public.miauboxd_android_push_jobs
  drop constraint miauboxd_android_push_jobs_kind_check;
alter table public.miauboxd_android_push_jobs
  add constraint miauboxd_android_push_jobs_kind_check check (kind between 0 and 9);

create function miauboxd_private.friend_activity_key(source text,event_id uuid,revision timestamptz)
returns text language sql immutable strict set search_path='' as $$
  select 'friend-activity:'||source||':'||event_id::text||':'||
    (extract(epoch from revision)*1000000)::bigint::text
$$;
revoke all on function miauboxd_private.friend_activity_key(text,uuid,timestamptz) from public,anon,authenticated;
grant execute on function miauboxd_private.friend_activity_key(text,uuid,timestamptz) to service_role;

create function public.miauboxd_android_friend_activity_collect()
returns integer language plpgsql security invoker set search_path='' as $$
declare n integer;
begin
  with floor as (
    select greatest(active_after,now()-interval '15 minutes') cutoff
    from miauboxd_private.friend_activity_push_floor where singleton and mode<>'disabled'
  ), events as (
    select a.id,'activity'::text as source,a.user_id as actor,a.happened_at as revision
      from public.miauboxd_social_activity a cross join floor where a.happened_at>floor.cutoff and not a.moderated
    union all
    select p.id,'post',p.author_id,p.created_at
      from public.miauboxd_community_posts p cross join floor where p.created_at>floor.cutoff and not p.moderated and not p.is_private
    union all
    select r.id,'review',r.user_id,r.published_at
      from public.miauboxd_social_reviews r cross join floor where r.published_at>floor.cutoff and not r.moderated
  ), candidates as (
    select event.*,d.user_id,d.device_id,
      miauboxd_private.friend_activity_key(event.source,event.id,event.revision) as event_key
    from events event
    join public.miauboxd_friendships f on event.actor in (f.member_low,f.member_high)
      and f.accepted_at is not null and f.accepted_at<=event.revision
    join public.miauboxd_android_push_devices d
      on d.user_id=case when event.actor=f.member_low then f.member_high else f.member_low end
    where event.revision<=statement_timestamp() and d.registered_at<=event.revision
      and d.refreshed_at>now()-interval '30 days'
  )
  insert into public.miauboxd_android_push_jobs(user_id,device_id,event_key,notice_id,kind,due_at,expires_at)
  select c.user_id,c.device_id,c.event_key,c.id,9,c.revision,c.revision+interval '15 minutes'
    from candidates c
    where not exists (select 1 from public.miauboxd_android_push_jobs j
      where j.user_id=c.user_id and j.device_id=c.device_id and j.event_key=c.event_key)
    and public.miauboxd_friend_activity_eligible(c.id,c.source,c.user_id)=c.revision
  order by c.revision,c.event_key,c.user_id,c.device_id
  limit 100
  on conflict(user_id,device_id,event_key) do nothing;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miauboxd_android_friend_activity_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_android_friend_activity_collect() to service_role;

create function public.miauboxd_android_friend_activity_target(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path='' as $$
  select j.user_id,j.device_id,d.token,j.event_key,j.kind,j.expires_at
  from public.miauboxd_android_push_jobs j
  join public.miauboxd_android_push_devices d using(user_id,device_id)
  where j.job_id=p_job and j.claim_id=p_claim and j.kind=9 and j.state='sending'
    and j.lease_until>now() and j.expires_at>now()
    and d.registered_at<=j.due_at and d.refreshed_at>now()-interval '30 days'
    and split_part(j.event_key,':',2) in ('activity','post','review')
    and j.event_key=miauboxd_private.friend_activity_key(split_part(j.event_key,':',2),j.notice_id,j.due_at)
    and public.miauboxd_friend_activity_eligible(j.notice_id,split_part(j.event_key,':',2),j.user_id)=j.due_at
$$;
revoke all on function public.miauboxd_android_friend_activity_target(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_friend_activity_target(bigint,uuid) to service_role;
commit;
