-- Optional Android-only push. Existing in-app notifications are canonical.
begin;
create table public.miauboxd_android_push_devices (
  user_id uuid not null references auth.users(id) on delete cascade,
  device_id uuid not null,
  token text not null check(length(token) between 20 and 4096 and token !~ '[[:space:]]'),
  registered_at timestamptz not null default now(),
  refreshed_at timestamptz not null default now(),
  primary key(user_id,device_id)
);
alter table public.miauboxd_android_push_devices enable row level security;
revoke all on public.miauboxd_android_push_devices from public,anon,authenticated;
grant select,delete on public.miauboxd_android_push_devices to authenticated;
grant insert(user_id,device_id,token),update(token,user_id,device_id) on public.miauboxd_android_push_devices to authenticated;
grant all on public.miauboxd_android_push_devices to service_role;
create policy android_push_own_select on public.miauboxd_android_push_devices for select to authenticated
using(user_id=(select auth.uid()));
create policy android_push_own_insert on public.miauboxd_android_push_devices for insert to authenticated
with check(user_id=(select auth.uid()));
create policy android_push_own_update on public.miauboxd_android_push_devices for update to authenticated
using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy android_push_own_delete on public.miauboxd_android_push_devices for delete to authenticated
using(user_id=(select auth.uid()));
create function miauboxd_private.stamp_android_push_device()
returns trigger language plpgsql security invoker set search_path='' as $$
begin
  if tg_op='INSERT' then
    perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.user_id::text,5616));
    if (select count(*) from public.miauboxd_android_push_devices d
      where d.user_id=new.user_id and d.device_id<>new.device_id)>=10 then
      raise exception 'Device limit reached' using errcode='22023';
    end if;
    return new;
  end if;
  if new.user_id is distinct from old.user_id or new.device_id is distinct from old.device_id then
    raise exception 'Device identity cannot change' using errcode='42501';
  end if;
  new.refreshed_at:=now();
  if new.token is distinct from old.token then new.registered_at:=now(); end if;
  return new;
end $$;
revoke all on function miauboxd_private.stamp_android_push_device() from public,anon,authenticated;
create trigger stamp_android_push_device before insert or update on public.miauboxd_android_push_devices
for each row execute function miauboxd_private.stamp_android_push_device();

create table public.miauboxd_android_push_jobs (
  job_id bigint generated always as identity primary key,
  user_id uuid not null,
  device_id uuid not null,
  event_key text not null,
  notice_id uuid not null,
  kind smallint not null check(kind between 0 and 5),
  due_at timestamptz not null,
  expires_at timestamptz not null,
  state text not null default 'pending' check(state in ('pending','sending','sent','failed')),
  attempts integer not null default 0 check(attempts between 0 and 3),
  claim_id uuid,
  lease_until timestamptz,
  unique(user_id,device_id,event_key),
  foreign key(user_id,device_id) references public.miauboxd_android_push_devices on delete cascade
);
create index miauboxd_android_push_due on public.miauboxd_android_push_jobs(due_at,job_id)
where state in ('pending','sending');
alter table public.miauboxd_android_push_jobs enable row level security;
revoke all on public.miauboxd_android_push_jobs from public,anon,authenticated;
grant all on public.miauboxd_android_push_jobs to service_role;
grant usage,select on sequence public.miauboxd_android_push_jobs_job_id_seq to service_role;

-- Dispatch uses a conservative visibility check in addition to the canonical
-- inbox's RLS. No sender name, work or review content leaves the database.
create function public.miauboxd_android_push_visible(p_notice uuid,p_recipient uuid)
returns boolean language sql stable security invoker set search_path='' as $$
select exists(
  select 1 from public.miauboxd_social_notifications n
  join public.miauboxd_social_profiles p on p.user_id=n.recipient and p.notify_social and not p.moderated
  join public.miauboxd_social_profiles a on a.user_id=n.actor and not a.moderated
  where n.id=p_notice and n.recipient=p_recipient and not n.seen
    and n.created_at>now()-interval '30 minutes'
    and (a.discoverable or not a.is_private or exists(
      select 1 from public.miauboxd_social_follows f where
        (f.follower_id=a.user_id and f.followed_id=n.recipient) or
        (f.followed_id=a.user_id and f.follower_id=n.recipient)))
    and not exists(select 1 from public.miauboxd_social_blocks b where
      (b.blocker_id=n.actor and b.blocked_id=n.recipient) or
      (b.blocker_id=n.recipient and b.blocked_id=n.actor))
    and (n.kind>2 or exists(select 1 from public.miauboxd_social_follows f where
      (n.kind=0 and f.follower_id=n.actor and f.followed_id=n.recipient and not f.accepted)
      or (n.kind=1 and f.follower_id=n.actor and f.followed_id=n.recipient and f.accepted)
      or (n.kind=2 and f.follower_id=n.recipient and f.followed_id=n.actor and f.accepted)))
    and (n.review_id is null or exists(
      select 1 from public.miauboxd_social_reviews r
      join public.miauboxd_social_profiles owner on owner.user_id=r.user_id
      where r.id=n.review_id and not r.moderated and not owner.moderated
        and owner.share_library and owner.share_reviews
        and (not owner.is_private or owner.user_id=n.recipient or exists(
          select 1 from public.miauboxd_social_follows f where f.follower_id=n.recipient and f.followed_id=owner.user_id and f.accepted))
        and not exists(select 1 from public.miauboxd_social_hidden_works h where h.user_id=r.user_id and h.work_key=r.work_key)
        and not exists(select 1 from public.miauboxd_social_blocks b where
          (b.blocker_id=r.user_id and b.blocked_id=n.recipient) or (b.blocker_id=n.recipient and b.blocked_id=r.user_id))))
    and (n.activity_id is null or exists(
      select 1 from public.miauboxd_social_activity r
      join public.miauboxd_social_profiles owner on owner.user_id=r.user_id
      where r.id=n.activity_id and not r.moderated and not owner.moderated
        and owner.share_library and owner.share_activity
        and (not owner.is_private or owner.user_id=n.recipient or exists(
          select 1 from public.miauboxd_social_follows f where f.follower_id=n.recipient and f.followed_id=owner.user_id and f.accepted))
        and not exists(select 1 from public.miauboxd_social_hidden_works h where h.user_id=r.user_id and h.work_key=r.work_key)
        and not exists(select 1 from public.miauboxd_social_blocks b where
          (b.blocker_id=r.user_id and b.blocked_id=n.recipient) or (b.blocker_id=n.recipient and b.blocked_id=r.user_id))))
    and (n.review_reply is null or exists(select 1 from public.miauboxd_social_replies r where r.id=n.review_reply and not r.moderated))
    and (n.activity_reply is null or exists(select 1 from public.miauboxd_social_activity_replies r where r.id=n.activity_reply and not r.moderated))
);
$$;
revoke all on function public.miauboxd_android_push_visible(uuid,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_visible(uuid,uuid) to service_role;

create function public.miauboxd_android_push_collect()
returns integer language plpgsql security invoker set search_path='' as $$
declare n integer;
begin
  -- Bound retention and never replay pre-registration notices.
  delete from public.miauboxd_android_push_devices where refreshed_at<now()-interval '30 days';
  delete from public.miauboxd_android_push_jobs where expires_at<now()-interval '1 day';
  insert into public.miauboxd_android_push_jobs(user_id,device_id,event_key,notice_id,kind,due_at,expires_at)
  select d.user_id,d.device_id,
    case when s.kind=3 then 'like:'||(floor(extract(epoch from s.created_at)/300)::bigint)::text else 'notice:'||s.id::text end,
    s.id,s.kind,
    case when s.kind=3 then to_timestamp((floor(extract(epoch from s.created_at)/300)+1)*300) else s.created_at end,
    s.created_at+interval '30 minutes'
  from public.miauboxd_social_notifications s
  join public.miauboxd_android_push_devices d on d.user_id=s.recipient and d.registered_at<=s.created_at
  where s.created_at>now()-interval '15 minutes' and not s.seen
    and public.miauboxd_android_push_visible(s.id,s.recipient)
    and not exists (select 1 from public.miauboxd_android_push_jobs j
      where j.user_id=d.user_id and j.device_id=d.device_id and j.event_key=
        case when s.kind=3 then 'like:'||(floor(extract(epoch from s.created_at)/300)::bigint)::text else 'notice:'||s.id::text end)
  order by s.created_at,s.id limit 100
  on conflict(user_id,device_id,event_key) do nothing;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miauboxd_android_push_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_collect() to service_role;

create function public.miauboxd_android_push_claim(p_limit integer default 10)
returns table(job_id bigint,claim_id uuid)
language sql security invoker set search_path='' as $$
  with chosen as (
    select j.job_id from public.miauboxd_android_push_jobs j
    where j.due_at<=now() and j.expires_at>now() and j.attempts<3
      and (j.state='pending' or (j.state='sending' and j.lease_until<now()))
    order by j.due_at,j.job_id limit greatest(0,least(coalesce(p_limit,10),10))
    for update skip locked
  )
  update public.miauboxd_android_push_jobs j set state='sending',attempts=j.attempts+1,
    claim_id=gen_random_uuid(),lease_until=now()+interval '3 minutes'
  from chosen c where j.job_id=c.job_id returning j.job_id,j.claim_id
$$;
revoke all on function public.miauboxd_android_push_claim(integer) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_claim(integer) to service_role;

create function public.miauboxd_android_push_target(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path='' as $$
  select j.user_id,j.device_id,d.token,j.event_key,j.kind,j.expires_at
  from public.miauboxd_android_push_jobs j
  join public.miauboxd_android_push_devices d using(user_id,device_id)
  where j.job_id=p_job and j.claim_id=p_claim and j.state='sending' and j.lease_until>now()
    and j.expires_at>now() and d.registered_at<=j.expires_at-interval '30 minutes'
    and d.refreshed_at>now()-interval '30 days'
    and (public.miauboxd_android_push_visible(j.notice_id,j.user_id)
      or (j.kind=3 and exists(select 1 from public.miauboxd_social_notifications n
        where n.recipient=j.user_id and n.kind=3 and n.created_at>=d.registered_at
          and 'like:'||(floor(extract(epoch from n.created_at)/300)::bigint)::text=j.event_key
          and public.miauboxd_android_push_visible(n.id,j.user_id))))
$$;
revoke all on function public.miauboxd_android_push_target(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_target(bigint,uuid) to service_role;

create function public.miauboxd_android_push_finish(p_job bigint,p_claim uuid,p_result text,p_token text default null)
returns boolean language plpgsql security invoker set search_path='' as $$
begin
  if p_result not in ('sent','retry','failed','expired') then return false; end if;
  if p_result='expired' then
    delete from public.miauboxd_android_push_devices d using public.miauboxd_android_push_jobs j
    where j.job_id=p_job and j.claim_id=p_claim and j.state='sending'
      and d.user_id=j.user_id and d.device_id=j.device_id and d.token=p_token;
    if found then return true; end if;
  end if;
  update public.miauboxd_android_push_jobs j set
    state=case when p_result='sent' then 'sent'
      when p_result='retry' and j.attempts<3 and j.expires_at>now()+interval '2 minutes' then 'pending' else 'failed' end,
    due_at=case when p_result='retry' then now()+interval '2 minutes' else j.due_at end,
    claim_id=null,lease_until=null
  where j.job_id=p_job and j.claim_id=p_claim and j.state='sending';
  return found;
end $$;
revoke all on function public.miauboxd_android_push_finish(bigint,uuid,text,text) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_finish(bigint,uuid,text,text) to service_role;
commit;
