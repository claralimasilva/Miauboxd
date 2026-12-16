-- Batch 51.3b: optional progress and one latest episode event per work.
begin;
create table public.miauboxd_social_progress (
  user_id uuid not null default auth.uid(),
  work_key text not null,
  watched integer not null check (watched between 0 and 100000),
  total integer not null check (total between 0 and 100000),
  primary key(user_id,work_key),
  foreign key(user_id,work_key) references public.miauboxd_social_works(user_id,work_key) on delete cascade
);
alter table public.miauboxd_social_progress enable row level security;
revoke all on public.miauboxd_social_progress from public,anon,authenticated;
grant select,delete on public.miauboxd_social_progress to authenticated;
grant insert(work_key,watched,total),update(watched,total)
  on public.miauboxd_social_progress to authenticated;
create policy miauboxd_progress_read on public.miauboxd_social_progress
  for select to authenticated using (miauboxd_private.can_share_work(user_id,work_key,'progress'));
create policy miauboxd_progress_insert on public.miauboxd_social_progress
  for insert to authenticated with check (user_id=auth.uid()
    and miauboxd_private.can_share_work(user_id,work_key,'progress'));
create policy miauboxd_progress_update on public.miauboxd_social_progress
  for update to authenticated using (user_id=auth.uid())
  with check (user_id=auth.uid() and miauboxd_private.can_share_work(user_id,work_key,'progress'));
create policy miauboxd_progress_delete on public.miauboxd_social_progress
  for delete to authenticated using (user_id=auth.uid());

alter table public.miauboxd_social_activity
  add column episode integer check (episode between 1 and 100000);
drop policy miauboxd_activity_read on public.miauboxd_social_activity;
create policy miauboxd_activity_read on public.miauboxd_social_activity
  for select to authenticated using (
    happened_at > now()-interval '30 days'
    and miauboxd_private.can_share_work(user_id,work_key,'activity')
    and (episode is null or miauboxd_private.can_share_work(user_id,work_key,'progress'))
    and (user_id=auth.uid() or exists(
      select 1 from public.miauboxd_social_follows f
      where f.follower_id=auth.uid()
        and f.followed_id=miauboxd_social_activity.user_id and f.accepted))
  );
create or replace function miauboxd_private.record_status_change()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then
    raise exception 'Invalid actor' using errcode='42501';
  end if;
  if old.status is distinct from new.status
    and current_setting('miauboxd.suppress_events',true) is distinct from 'yes'
    and miauboxd_private.can_share_work(new.user_id,new.work_key,'activity') then
    insert into public.miauboxd_social_activity(user_id,work_key)
      values(new.user_id,new.work_key)
      on conflict(user_id,work_key) do update set happened_at=now(),episode=null;
  end if;
  return new;
end;
$fn$;

-- Keep old RPC compatible; the new RPC reconciles counts without episode lists.
-- Explicitly authorized recent single-episode changes may create a feed item.
create function miauboxd_private.reconcile_progress(progress_rows jsonb, suppress boolean)
returns void language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); row_data record; before_count integer;
begin
  if actor is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  if not exists(select 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library and p.share_progress) then return; end if;
  if jsonb_typeof(progress_rows) is distinct from 'array'
     or jsonb_array_length(progress_rows)>5000
     or octet_length(progress_rows::text)>1000000 then
    raise exception 'Invalid progress' using errcode='22023';
  end if;
  delete from public.miauboxd_social_progress p where p.user_id=actor
    and not exists(select 1 from jsonb_array_elements(progress_rows) x where x->>'work_key'=p.work_key);
  for row_data in select * from jsonb_to_recordset(progress_rows) as x(
    work_key text,watched integer,total integer,episode integer,event_at timestamptz)
  loop
    if not miauboxd_private.can_share_work(actor,row_data.work_key,'progress')
      or not exists(select 1 from public.miauboxd_social_works w where w.user_id=actor
        and w.work_key=row_data.work_key and w.kind in (0,2)) then continue; end if;
    select p.watched into before_count from public.miauboxd_social_progress p
      where p.user_id=actor and p.work_key=row_data.work_key;
    if before_count is not null and row_data.watched < before_count then
      delete from public.miauboxd_social_activity a where a.user_id=actor
        and a.work_key=row_data.work_key and a.episode is not null;
    end if;
    if not suppress and before_count is not null and row_data.watched=before_count+1
      and row_data.episode between 1 and 100000
      and row_data.event_at between now()-interval '30 days' and now()+interval '5 minutes'
      and miauboxd_private.can_share_work(actor,row_data.work_key,'activity') then
      insert into public.miauboxd_social_activity(user_id,work_key,happened_at,episode)
      values(actor,row_data.work_key,least(now(),row_data.event_at),row_data.episode)
      on conflict(user_id,work_key) do update set happened_at=excluded.happened_at,episode=excluded.episode;
    end if;
    insert into public.miauboxd_social_progress(user_id,work_key,watched,total)
      values(actor,row_data.work_key,row_data.watched,row_data.total)
      on conflict(user_id,work_key) do update set watched=excluded.watched,total=excluded.total
      where (miauboxd_social_progress.watched,miauboxd_social_progress.total)
        is distinct from (excluded.watched,excluded.total);
  end loop;
end;
$fn$;
revoke all on function miauboxd_private.reconcile_progress(jsonb,boolean) from public,anon,authenticated;
grant execute on function miauboxd_private.reconcile_progress(jsonb,boolean) to authenticated;

create function public.miauboxd_social_sync_v2(works jsonb, progress_rows jsonb)
returns integer language plpgsql security invoker set search_path=''
as $fn$
declare actor uuid:=auth.uid(); changed integer; bulk boolean;
begin
  if actor is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  perform 1 from public.miauboxd_social_profiles p where p.user_id=actor and p.share_library for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  if jsonb_typeof(works) is distinct from 'array' or jsonb_array_length(works)>5000
    or octet_length(works::text)>2000000
    or jsonb_typeof(progress_rows) is distinct from 'array'
    or jsonb_array_length(progress_rows)>5000
    or octet_length(progress_rows::text)>1000000 then
    raise exception 'Invalid projection' using errcode='22023';
  end if;
  -- A bulk change to existing statuses or episode counts is a reconciliation,
  -- not a stream of new activities. New works never trigger status events.
  select count(*)>5 into bulk from (
    select w.work_key from public.miauboxd_social_works w
      join jsonb_to_recordset(works) x(work_key text,status smallint) using(work_key)
      where w.user_id=actor and w.status<>x.status
    union
    select p.work_key from public.miauboxd_social_progress p
      join jsonb_to_recordset(progress_rows) x(work_key text,watched integer) using(work_key)
      where p.user_id=actor and p.watched<>x.watched
  ) changes;
  perform set_config('miauboxd.suppress_events',case when bulk then 'yes' else 'no' end,true);
  changed:=public.miauboxd_social_sync_library(works);
  perform miauboxd_private.reconcile_progress(progress_rows,bulk);
  return changed;
end;
$fn$;
revoke all on function public.miauboxd_social_sync_v2(jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.miauboxd_social_sync_v2(jsonb,jsonb) to authenticated;

create function miauboxd_private.purge_disabled_progress()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then raise exception 'Invalid actor' using errcode='42501'; end if;
  if not new.share_progress then
    delete from public.miauboxd_social_progress where user_id=new.user_id;
    delete from public.miauboxd_social_activity where user_id=new.user_id and episode is not null;
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.purge_disabled_progress() from public,anon,authenticated;
create trigger miauboxd_purge_progress after update of share_progress on public.miauboxd_social_profiles
  for each row execute function miauboxd_private.purge_disabled_progress();
commit;
