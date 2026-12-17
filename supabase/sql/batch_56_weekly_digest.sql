-- 56.17: a single optional weekly notice per account, not copied feed data.
begin;
create table public.miauboxd_weekly_digest (
 user_id uuid primary key default auth.uid() references public.miauboxd_social_profiles(user_id) on delete cascade,
 enabled boolean not null default false,
 offset_minutes integer not null default 0 check(offset_minutes between -720 and 840),
 enabled_at timestamptz not null default now(),
 last_feed_at timestamptz,
 last_digest_at timestamptz,
 window_start timestamptz,
 digest_id uuid,
 seen boolean not null default true
);
alter table public.miauboxd_weekly_digest enable row level security;
revoke all on public.miauboxd_weekly_digest from public,anon,authenticated;
grant select on public.miauboxd_weekly_digest to authenticated;
grant insert(user_id,enabled,offset_minutes),update(enabled,offset_minutes,last_feed_at,seen)
 on public.miauboxd_weekly_digest to authenticated;
grant all on public.miauboxd_weekly_digest to service_role;
create policy weekly_own_read on public.miauboxd_weekly_digest for select to authenticated using(user_id=(select auth.uid()));
create policy weekly_own_insert on public.miauboxd_weekly_digest for insert to authenticated with check(user_id=(select auth.uid()));
create policy weekly_own_update on public.miauboxd_weekly_digest for update to authenticated
 using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create function miauboxd_private.weekly_digest_stamp()
returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if new.enabled is distinct from old.enabled then
   new.enabled_at:=now();
   new.seen:=true;
 end if;
 if current_user='authenticated' and new.last_feed_at is distinct from old.last_feed_at then
   new.last_feed_at:=now();
   new.seen:=true;
 end if;
 return new;
end $$;
revoke all on function miauboxd_private.weekly_digest_stamp() from public,anon,authenticated;
create trigger weekly_digest_stamp before update on public.miauboxd_weekly_digest
for each row execute function miauboxd_private.weekly_digest_stamp();

-- Explicit accepted-follow, visibility and blocking checks are required even
-- for the service role. Under the client role, normal RLS also applies.
create function miauboxd_private.weekly_digest_has_new(p_user uuid,p_after timestamptz,p_until timestamptz)
returns boolean language sql stable security invoker set search_path='' as $$
select (p_user=auth.uid() or current_user in ('service_role','postgres'))
 and exists (
  select 1 from public.miauboxd_social_follows f
  join public.miauboxd_social_profiles p on p.user_id=f.followed_id and p.share_library and not p.moderated
  where f.follower_id=p_user and f.accepted
   and not exists(select 1 from public.miauboxd_social_blocks b where
    (b.blocker_id=p_user and b.blocked_id=f.followed_id) or (b.blocker_id=f.followed_id and b.blocked_id=p_user))
   and exists (
    select 1 from (
      select a.work_key,a.happened_at as at from public.miauboxd_social_activity a
       where a.user_id=p.user_id and p.share_activity and not a.moderated
       and a.happened_at>p_after and a.happened_at<=p_until
      union all
      select r.work_key,r.published_at from public.miauboxd_social_reviews r
       where r.user_id=p.user_id and p.share_reviews and not r.moderated and btrim(r.review)<>''
       and r.published_at>p_after and r.published_at<=p_until
      union all
      select c.work_key,c.created_at from public.miauboxd_community_posts c
       join public.miauboxd_social_works w on w.user_id=c.author_id and w.work_key=c.work_key
        and w.kind=c.kind and w.catalog_id=c.catalog_id
       where c.author_id=p.user_id and p.share_reviews and not c.moderated
       and c.created_at>p_after and c.created_at<=p_until
    ) e
    join public.miauboxd_social_works w on w.user_id=p.user_id and w.work_key=e.work_key
    where not exists(select 1 from public.miauboxd_social_hidden_works x where x.user_id=p.user_id and x.work_key=e.work_key)
   )
 );
$$;
revoke all on function miauboxd_private.weekly_digest_has_new(uuid,timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function miauboxd_private.weekly_digest_has_new(uuid,timestamptz,timestamptz) to authenticated,service_role;
grant usage on schema miauboxd_private to service_role;

create function public.miauboxd_weekly_digest_preference(p_enabled boolean,p_offset integer)
returns void language sql security invoker set search_path='' as $$
 insert into public.miauboxd_weekly_digest(user_id,enabled,offset_minutes)
 select auth.uid(),p_enabled,p_offset
 where auth.uid() is not null and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=auth.uid() and not p.moderated)
 on conflict(user_id) do update set enabled=excluded.enabled,offset_minutes=excluded.offset_minutes
 where (miauboxd_weekly_digest.enabled,miauboxd_weekly_digest.offset_minutes) is distinct from (excluded.enabled,excluded.offset_minutes);
$$;
revoke all on function public.miauboxd_weekly_digest_preference(boolean,integer) from public,anon,authenticated;
grant execute on function public.miauboxd_weekly_digest_preference(boolean,integer) to authenticated;

-- One small request replaces the existing unread and enabled lookups.
create function public.miauboxd_inbox_status(p_offset integer)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare d public.miauboxd_weekly_digest%rowtype; active boolean; visible boolean:=false; unread boolean;
begin
 select p.notify_social into active from public.miauboxd_social_profiles p where p.user_id=auth.uid() and not p.moderated;
 if active is null then return null; end if;
 update public.miauboxd_weekly_digest set offset_minutes=p_offset
 where user_id=auth.uid() and enabled and p_offset between -720 and 840 and offset_minutes<>p_offset;
 select * into d from public.miauboxd_weekly_digest where user_id=auth.uid();
 if coalesce(d.enabled,false) and d.digest_id is not null and d.last_digest_at>now()-interval '7 days'
   and d.last_digest_at>=d.enabled_at then
   visible:=coalesce(miauboxd_private.weekly_digest_has_new(auth.uid(),d.window_start,d.last_digest_at),false);
 end if;
 select exists(select 1 from public.miauboxd_social_notifications n where n.recipient=auth.uid() and not n.seen) into unread;
 return jsonb_build_object('social_enabled',active,'weekly_enabled',coalesce(d.enabled,false),
  'unread',unread or (visible and not d.seen),
  'digest',case when visible then jsonb_build_object('id',d.digest_id,'at',d.last_digest_at,'seen',d.seen) else null end);
end $$;
revoke all on function public.miauboxd_inbox_status(integer) from public,anon,authenticated;
grant execute on function public.miauboxd_inbox_status(integer) to authenticated;

create function public.miauboxd_weekly_digest_read(p_id uuid default null)
returns void language sql security invoker set search_path='' as $$
 update public.miauboxd_weekly_digest set seen=true
 where user_id=auth.uid() and not seen and (p_id is null or digest_id=p_id);
$$;
revoke all on function public.miauboxd_weekly_digest_read(uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_weekly_digest_read(uuid) to authenticated;

-- Reuse the feed request itself as the visit signal; no additional network call.
alter function public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text) rename to miauboxd_social_feed_v2_rows;
create function public.miauboxd_social_feed_v2(own boolean default false,page_offset integer default 0,
 page_limit integer default 20,target_id uuid default null,target_type text default null)
returns table(id uuid,user_id uuid,happened_at timestamptz,episode integer,event_type text,work jsonb,author jsonb,body text,spoiler_reported boolean)
language plpgsql security invoker set search_path='' as $$
begin
 if not own and coalesce(page_offset,0)=0 and target_id is null then
  update public.miauboxd_weekly_digest d set last_feed_at=now(),seen=true
  where d.user_id=auth.uid() and d.enabled
   and (d.last_feed_at is null or d.last_feed_at<now()-interval '10 minutes' or not d.seen);
 end if;
 return query select * from public.miauboxd_social_feed_v2_rows(own,page_offset,page_limit,target_id,target_type);
end $$;
revoke all on function public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text) from public,anon,authenticated;
grant execute on function public.miauboxd_social_feed_v2(boolean,integer,integer,uuid,text) to authenticated;

-- Hourly internal digest generation; only local 10:00–12:59, at most once
-- every seven rolling days, suppress full feed visits within 48 hours.
create function public.miauboxd_weekly_digest_collect()
returns integer language plpgsql security invoker set search_path='' as $$
declare n integer;
begin
 with eligible as (
  select d.user_id,greatest(d.enabled_at,coalesce(d.last_feed_at,'-infinity'::timestamptz),
    coalesce(d.last_digest_at,'-infinity'::timestamptz),now()-interval '7 days') as cutoff
  from public.miauboxd_weekly_digest d join public.miauboxd_social_profiles p on p.user_id=d.user_id and not p.moderated
  where d.enabled
   and (d.last_digest_at is null or d.last_digest_at<=now()-interval '7 days')
   and (d.last_feed_at is null or d.last_feed_at<=now()-interval '48 hours')
   and extract(hour from (now() at time zone 'UTC')+make_interval(mins=>d.offset_minutes)) between 10 and 12
   and miauboxd_private.weekly_digest_has_new(d.user_id,greatest(d.enabled_at,coalesce(d.last_feed_at,'-infinity'::timestamptz),
    coalesce(d.last_digest_at,'-infinity'::timestamptz),now()-interval '7 days'),now())
  order by d.last_digest_at nulls first,d.user_id limit 200
  for update of d skip locked
 )
 update public.miauboxd_weekly_digest d set last_digest_at=now(),window_start=e.cutoff,digest_id=gen_random_uuid(),seen=false
 from eligible e where d.user_id=e.user_id;
 get diagnostics n=row_count; return n;
end $$;
revoke all on function public.miauboxd_weekly_digest_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_weekly_digest_collect() to service_role;

create function miauboxd_private.weekly_digest_deliverable(p_user uuid,p_id uuid)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from public.miauboxd_weekly_digest d
 join public.miauboxd_social_profiles p on p.user_id=d.user_id and not p.moderated and p.notify_social
 where d.user_id=p_user and d.digest_id=p_id and d.enabled and not d.seen
  and d.last_digest_at>=d.enabled_at and d.last_digest_at>now()-interval '30 minutes'
  and (d.last_feed_at is null or d.last_feed_at<=now()-interval '48 hours')
  and extract(hour from (now() at time zone 'UTC')+make_interval(mins=>d.offset_minutes)) between 10 and 12
  and miauboxd_private.weekly_digest_has_new(d.user_id,d.window_start,d.last_digest_at));
$$;
revoke all on function miauboxd_private.weekly_digest_deliverable(uuid,uuid) from public,anon,authenticated;
grant execute on function miauboxd_private.weekly_digest_deliverable(uuid,uuid) to service_role;

alter table public.miauboxd_android_push_jobs drop constraint miauboxd_android_push_jobs_kind_check;
alter table public.miauboxd_android_push_jobs add constraint miauboxd_android_push_jobs_kind_check check(kind between 0 and 6);
alter function public.miauboxd_android_push_collect() rename to miauboxd_android_push_collect_interactions;
create function public.miauboxd_android_push_collect()
returns integer language plpgsql security invoker set search_path='' as $$
declare n integer; weekly integer;
begin
 n:=public.miauboxd_android_push_collect_interactions();
 insert into public.miauboxd_android_push_jobs(user_id,device_id,event_key,notice_id,kind,due_at,expires_at)
 select d.user_id,d.device_id,'weekly:'||w.digest_id::text,w.digest_id,6,w.last_digest_at,w.last_digest_at+interval '30 minutes'
 from public.miauboxd_weekly_digest w join public.miauboxd_android_push_devices d on d.user_id=w.user_id and d.registered_at<=w.last_digest_at
 where w.last_digest_at>now()-interval '30 minutes'
  and miauboxd_private.weekly_digest_deliverable(w.user_id,w.digest_id)
 order by w.last_digest_at,w.user_id limit 100
 on conflict(user_id,device_id,event_key) do nothing;
 get diagnostics weekly=row_count;
 return n+weekly;
end $$;
revoke all on function public.miauboxd_android_push_collect() from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_collect() to service_role;
create or replace function public.miauboxd_android_push_target(p_job bigint,p_claim uuid)
returns table(user_id uuid,device_id uuid,token text,event_key text,kind smallint,expires_at timestamptz)
language sql stable security invoker set search_path='' as $$
  select j.user_id,j.device_id,d.token,j.event_key,j.kind,j.expires_at
  from public.miauboxd_android_push_jobs j
  join public.miauboxd_android_push_devices d using(user_id,device_id)
  where j.job_id=p_job and j.claim_id=p_claim and j.state='sending' and j.lease_until>now()
    and j.expires_at>now() and d.registered_at<=j.expires_at-interval '30 minutes'
    and d.refreshed_at>now()-interval '30 days'
    and ((j.kind=6 and miauboxd_private.weekly_digest_deliverable(j.user_id,j.notice_id))
      or (j.kind<>6 and (public.miauboxd_android_push_visible(j.notice_id,j.user_id)
      or (j.kind=3 and exists(select 1 from public.miauboxd_social_notifications n
        where n.recipient=j.user_id and n.kind=3 and n.created_at>=d.registered_at
          and 'like:'||(floor(extract(epoch from n.created_at)/300)::bigint)::text=j.event_key
          and public.miauboxd_android_push_visible(n.id,j.user_id))))))
$$;
revoke all on function public.miauboxd_android_push_target(bigint,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_android_push_target(bigint,uuid) to service_role;


commit;
