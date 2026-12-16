-- Batch 51.3: compact library projection, no backup or artwork storage.
begin;
create table public.miauboxd_social_works (
  user_id uuid not null default auth.uid()
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  work_key text not null check (work_key ~ '^[0-9a-f]{64}$'),
  kind smallint not null check (kind between 0 and 3),
  status smallint not null check (status between 0 and 4),
  favorite boolean not null default false,
  title text not null check (char_length(title) between 1 and 250),
  catalog_id text not null default '' check (char_length(catalog_id) <= 80),
  platform smallint not null default 0 check (platform between 0 and 2),
  primary key(user_id, work_key)
);
alter table public.miauboxd_social_works enable row level security;
revoke all on public.miauboxd_social_works from public, anon, authenticated;
grant select, delete on public.miauboxd_social_works to authenticated;
grant insert(work_key, kind, status, favorite, title, catalog_id, platform),
  update(kind, status, favorite, title, catalog_id, platform)
  on public.miauboxd_social_works to authenticated;
create policy miauboxd_works_read on public.miauboxd_social_works
  for select to authenticated using (
    user_id = (select auth.uid())
    or miauboxd_private.can_share_work(user_id, work_key, 'library')
  );
create policy miauboxd_works_insert on public.miauboxd_social_works
  for insert to authenticated with check (
    user_id = (select auth.uid())
    and miauboxd_private.can_share_work(user_id, work_key, 'library')
  );
create policy miauboxd_works_update on public.miauboxd_social_works
  for update to authenticated using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid())
    and miauboxd_private.can_share_work(user_id, work_key, 'library'));
create policy miauboxd_works_delete on public.miauboxd_social_works
  for delete to authenticated using (user_id = (select auth.uid()));

-- One recent status event per work, never a duplicate copy of the title.
create table public.miauboxd_social_activity (
  user_id uuid not null,
  work_key text not null,
  happened_at timestamptz not null default now(),
  primary key(user_id, work_key),
  foreign key(user_id, work_key)
    references public.miauboxd_social_works(user_id, work_key) on delete cascade
);
create index miauboxd_activity_recent
  on public.miauboxd_social_activity(happened_at desc, user_id, work_key);
alter table public.miauboxd_social_activity enable row level security;
revoke all on public.miauboxd_social_activity from public, anon, authenticated;
grant select, delete on public.miauboxd_social_activity to authenticated;
create policy miauboxd_activity_read on public.miauboxd_social_activity
  for select to authenticated using (
    happened_at > now() - interval '30 days'
    and miauboxd_private.can_share_work(user_id, work_key, 'activity')
    and (user_id = (select auth.uid()) or exists (
      select 1 from public.miauboxd_social_follows f
      where f.follower_id = (select auth.uid())
        and f.followed_id = miauboxd_social_activity.user_id and f.accepted
    ))
  );
create policy miauboxd_activity_delete on public.miauboxd_social_activity
  for delete to authenticated using (user_id = (select auth.uid()));

create function miauboxd_private.record_status_change()
returns trigger language plpgsql security definer set search_path = ''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then
    raise exception 'Invalid actor' using errcode = '42501';
  end if;
  if old.status is distinct from new.status and
     miauboxd_private.can_share_work(new.user_id, new.work_key, 'activity') then
    insert into public.miauboxd_social_activity(user_id, work_key)
      values(new.user_id, new.work_key)
      on conflict(user_id, work_key)
      do update set happened_at=now();
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.record_status_change()
  from public, anon, authenticated;
create trigger miauboxd_record_status after update of status
  on public.miauboxd_social_works for each row
  execute function miauboxd_private.record_status_change();

-- Atomic snapshot reconciliation. Invoker privileges + RLS. No retroactive
-- activity on first publication, and identical retries do not write rows.
create function public.miauboxd_social_sync_library(works jsonb)
returns integer language plpgsql security invoker set search_path = ''
as $fn$
declare
  actor uuid := auth.uid();
  changed integer;
begin
  if actor is null then raise exception 'Sharing disabled' using errcode='42501'; end if;
  -- Serialize with profile permission updates without locking FK key shares.
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  if jsonb_typeof(works) is distinct from 'array'
     or jsonb_array_length(works)>5000
     or octet_length(works::text)>2000000 then
    raise exception 'Invalid projection' using errcode='22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(actor::text, 513));
  delete from public.miauboxd_social_works w
    where w.user_id=actor and (
      not exists(select 1 from jsonb_array_elements(works) x where x->>'work_key'=w.work_key)
      or not miauboxd_private.can_share_work(actor,w.work_key,'library')
    );
  insert into public.miauboxd_social_works(work_key,kind,status,favorite,title,catalog_id,platform)
    select x.work_key,x.kind,x.status,x.favorite,x.title,x.catalog_id,x.platform
    from jsonb_to_recordset(works) as x(
      work_key text, kind smallint, status smallint, favorite boolean,
      title text, catalog_id text, platform smallint
    )
    where miauboxd_private.can_share_work(actor,x.work_key,'library')
    on conflict(user_id,work_key) do update set
      kind=excluded.kind,status=excluded.status,favorite=excluded.favorite,
      title=excluded.title,catalog_id=excluded.catalog_id,platform=excluded.platform
    where (miauboxd_social_works.kind,miauboxd_social_works.status,
      miauboxd_social_works.favorite,miauboxd_social_works.title,
      miauboxd_social_works.catalog_id,miauboxd_social_works.platform)
      is distinct from (excluded.kind,excluded.status,excluded.favorite,
        excluded.title,excluded.catalog_id,excluded.platform);
  get diagnostics changed = row_count;
  delete from public.miauboxd_social_activity
    where user_id=actor and happened_at <= now()-interval '30 days';
  return changed;
end;
$fn$;
revoke all on function public.miauboxd_social_sync_library(jsonb) from public, anon, authenticated;
grant execute on function public.miauboxd_social_sync_library(jsonb) to authenticated;

-- Counts omit blocked peers and are available only to authorized viewers.
create function miauboxd_private.connection_counts(target uuid)
returns table(followers bigint, following bigint)
language sql stable security definer set search_path = ''
as $fn$
  select
    (select count(*) from public.miauboxd_social_follows f
     where f.followed_id=target and f.accepted
       and not miauboxd_private.is_blocked(f.follower_id)),
    (select count(*) from public.miauboxd_social_follows f
     where f.follower_id=target and f.accepted
       and not miauboxd_private.is_blocked(f.followed_id))
  where auth.uid() is not null and not miauboxd_private.is_blocked(target)
    and exists(select 1 from public.miauboxd_social_profiles p
      where p.user_id=target and (p.user_id=auth.uid() or not p.is_private
        or exists(select 1 from public.miauboxd_social_follows f
          where f.follower_id=auth.uid() and f.followed_id=target and f.accepted)));
$fn$;
revoke all on function miauboxd_private.connection_counts(uuid) from public, anon, authenticated;
grant execute on function miauboxd_private.connection_counts(uuid) to authenticated;
create function public.miauboxd_social_counts(target uuid)
returns table(followers bigint, following bigint)
language sql stable security invoker set search_path = ''
as $fn$ select * from miauboxd_private.connection_counts(target); $fn$;
revoke all on function public.miauboxd_social_counts(uuid) from public, anon, authenticated;
grant execute on function public.miauboxd_social_counts(uuid) to authenticated;

-- Disabling publication immediately erases the small projection; no old
-- rows are revealed when a person enables sharing again.
create function miauboxd_private.purge_disabled_sharing()
returns trigger language plpgsql security definer set search_path = ''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then
    raise exception 'Invalid actor' using errcode = '42501';
  end if;
  if not new.share_library then
    delete from public.miauboxd_social_works where user_id=new.user_id;
  elsif not new.share_activity then
    delete from public.miauboxd_social_activity where user_id=new.user_id;
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.purge_disabled_sharing() from public, anon, authenticated;
create trigger miauboxd_purge_disabled after update of share_library, share_activity
  on public.miauboxd_social_profiles for each row
  execute function miauboxd_private.purge_disabled_sharing();
-- Hide immediately removes the published row and associated feed item.
create function miauboxd_private.purge_hidden_projection()
returns trigger language plpgsql security invoker set search_path = ''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then
    raise exception 'Invalid actor' using errcode='42501';
  end if;
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=new.user_id for no key update;
  delete from public.miauboxd_social_works
    where user_id=new.user_id and work_key=new.work_key;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.purge_hidden_projection()
  from public, anon, authenticated;
create trigger miauboxd_purge_hidden after insert on public.miauboxd_social_hidden_works
  for each row execute function miauboxd_private.purge_hidden_projection();

-- Count rows by kind/status/favorite using only visible rows under RLS.
create function public.miauboxd_social_library_summary(target uuid)
returns table(kind smallint, status smallint, favorite boolean, total bigint)
language sql stable security invoker set search_path = ''
as $fn$
  select w.kind,w.status,w.favorite,count(*)
  from public.miauboxd_social_works w
  where w.user_id=target
    and miauboxd_private.can_share_work(w.user_id,w.work_key,'library')
  group by w.kind,w.status,w.favorite;
$fn$;
revoke all on function public.miauboxd_social_library_summary(uuid) from public, anon, authenticated;
grant execute on function public.miauboxd_social_library_summary(uuid) to authenticated;

commit;
