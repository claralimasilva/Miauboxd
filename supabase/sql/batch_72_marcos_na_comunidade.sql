-- Batch 72: started and finished works in the community feed (issue #181).
-- Off by default: each person turns it on in their profile, and only public
-- profiles are listed. Run after batches 60, 61 and 70. Same route: no OAuth change.
--
-- miauboxd_social_activity keeps a single row per work, so watching an episode
-- replaces "started". Milestones therefore have their own small table. Watched
-- episodes are never written to it.
begin;
alter table public.miauboxd_social_profiles
  add column share_milestones boolean not null default false;
grant insert(share_milestones),update(share_milestones)
  on public.miauboxd_social_profiles to authenticated;

create table public.miauboxd_social_milestones (
  user_id uuid not null,
  work_key text not null,
  status smallint not null check (status in (1,2)),
  id uuid not null default gen_random_uuid() unique,
  happened_at timestamptz not null default now(),
  primary key(user_id,work_key,status),
  foreign key(user_id,work_key)
    references public.miauboxd_social_works(user_id,work_key) on delete cascade
);
create index miauboxd_milestones_recent
  on public.miauboxd_social_milestones(happened_at desc,id desc);
alter table public.miauboxd_social_milestones enable row level security;
revoke all on public.miauboxd_social_milestones from public,anon,authenticated;
grant select on public.miauboxd_social_milestones to authenticated;
-- The joined work and profile rows keep their own policies as well, including
-- the one that hides books from older clients.
create policy miauboxd_milestones_read on public.miauboxd_social_milestones
  for select to authenticated using (
    happened_at>now()-interval '30 days'
    and miauboxd_private.can_share_work(user_id,work_key,'activity')
    and exists(select 1 from public.miauboxd_social_profiles p
      where p.user_id=miauboxd_social_milestones.user_id
        and p.share_milestones and not p.is_private and not p.moderated)
  );

-- Same rule as the activity feed: only a small, recent change made after an
-- earlier publication. First uploads and imports never announce anything.
create function miauboxd_private.add_milestone(p_user uuid,p_work text,p_status smallint)
returns void language plpgsql security definer set search_path=''
as $fn$
declare
  since timestamptz:=nullif(current_setting('miauboxd.event_after',true),'')::timestamptz;
  until timestamptz:=nullif(current_setting('miauboxd.event_until',true),'')::timestamptz;
begin
  if auth.uid() is distinct from p_user then
    raise exception 'Invalid actor' using errcode='42501';
  end if;
  if current_setting('miauboxd.suppress_events',true) is not distinct from 'yes'
    or since is null or until is null or until<=since or until<=now()-interval '30 days'
    or not miauboxd_private.can_share_work(p_user,p_work,'activity')
    or not exists(select 1 from public.miauboxd_social_profiles p
      where p.user_id=p_user and p.share_milestones and not p.is_private and not p.moderated) then
    return;
  end if;
  insert into public.miauboxd_social_milestones(user_id,work_key,status,happened_at)
    values(p_user,p_work,p_status,least(now(),until))
    on conflict(user_id,work_key,status) do update
      set happened_at=excluded.happened_at,id=gen_random_uuid();
  delete from public.miauboxd_social_milestones m
    where m.user_id=p_user and m.happened_at<=now()-interval '30 days';
end;
$fn$;

-- Films and books only count when finished; the others also when started.
create function miauboxd_private.is_milestone(p_kind smallint,p_status smallint)
returns boolean language sql immutable set search_path='' as $$
  select p_status=2 or (p_status=1 and p_kind in (0,2,3))
$$;

create function miauboxd_private.milestone_on_change()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if old.status is not distinct from new.status then return new; end if;
  -- Undoing a step withdraws it, even during a large reconciliation.
  delete from public.miauboxd_social_milestones m
    where m.user_id=new.user_id and m.work_key=new.work_key
      and (new.status=0 or (m.status=2 and new.status<>2));
  -- Resuming a paused work or going back from finished is not a start.
  if miauboxd_private.is_milestone(new.kind,new.status) and (new.status=2 or old.status=0) then
    perform miauboxd_private.add_milestone(new.user_id,new.work_key,new.status);
  end if;
  return new;
end;
$fn$;
create trigger miauboxd_milestone_change after update of status
  on public.miauboxd_social_works for each row
  execute function miauboxd_private.milestone_on_change();

-- A work replaced by another in the same upload was relinked, not finished now.
create function miauboxd_private.note_removed_work()
returns trigger language plpgsql security definer set search_path=''
as $fn$ begin
  perform set_config('miauboxd.works_removed','yes',true);
  return old;
end $fn$;
create trigger miauboxd_milestone_removed after delete
  on public.miauboxd_social_works for each row
  execute function miauboxd_private.note_removed_work();

-- Works added already started or finished. More than five at once is an import.
create function miauboxd_private.milestone_on_add()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if current_setting('miauboxd.works_removed',true) is not distinct from 'yes'
    or (select count(*) from added)>5 then return null; end if;
  perform miauboxd_private.add_milestone(a.user_id,a.work_key,a.status)
    from added a where miauboxd_private.is_milestone(a.kind,a.status);
  return null;
end;
$fn$;
create trigger miauboxd_milestone_add after insert
  on public.miauboxd_social_works referencing new table as added for each statement
  execute function miauboxd_private.milestone_on_add();

-- Showing a hidden work again uploads it as new. As with other privacy changes,
-- the next upload then announces nothing.
create function miauboxd_private.quiet_after_unhide()
returns trigger language plpgsql security definer set search_path=''
as $fn$ begin
  update miauboxd_private.library_revision set revision=gen_random_uuid()
    where user_id=old.user_id;
  return old;
end $fn$;
create trigger miauboxd_quiet_after_unhide after delete
  on public.miauboxd_social_hidden_works for each row
  execute function miauboxd_private.quiet_after_unhide();

-- Turning it off erases the rows, so nothing old returns when it is on again.
create function miauboxd_private.purge_milestones()
returns trigger language plpgsql security definer set search_path=''
as $fn$ begin
  if not new.share_milestones or not new.share_activity or new.is_private then
    delete from public.miauboxd_social_milestones where user_id=new.user_id;
  end if;
  return new;
end $fn$;
create trigger miauboxd_purge_milestones
  after update of share_milestones,share_activity,is_private
  on public.miauboxd_social_profiles for each row
  execute function miauboxd_private.purge_milestones();

revoke all on function miauboxd_private.add_milestone(uuid,text,smallint),
  miauboxd_private.is_milestone(smallint,smallint),miauboxd_private.milestone_on_change(),
  miauboxd_private.note_removed_work(),miauboxd_private.milestone_on_add(),
  miauboxd_private.quiet_after_unhide(),miauboxd_private.purge_milestones()
  from public,anon,authenticated;

-- One more optional argument. Apps that do not send it receive exactly what
-- they did before, since they would not know how to name the new events.
drop function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text);
create function public.miauboxd_public_feed_v1(
  work_kind smallint default null,
  before_at timestamptz default null, before_id uuid default null,
  page_limit integer default 20,
  target_id uuid default null, target_type text default null,
  include_milestones boolean default false
)
returns table(id uuid,user_id uuid,happened_at timestamptz,episode integer,
  event_type text,work jsonb,author jsonb,body text,spoiler_reported boolean)
language sql stable security invoker set search_path=''
as $fn$
  with size as (select least(20,greatest(1,coalesce(page_limit,20))) as n),
  events as (
    (select p.id,p.author_id as user_id,p.work_key,p.created_at as happened_at,
      nullif(p.episode,0) as episode,'post'::text as event_type,
      case when target_id=p.id then p.body end as body,p.spoiler_reported,
      null::smallint as rating,null::smallint as emotion
    from public.miauboxd_community_posts p
    join public.miauboxd_social_profiles a on a.user_id=p.author_id
      and not a.is_private and not a.moderated
    join public.miauboxd_social_works w on w.user_id=p.author_id and w.work_key=p.work_key
    where auth.uid() is not null and p.author_id<>auth.uid()
      and not p.moderated and not p.is_private
      and not miauboxd_private.is_blocked(p.author_id)
      and (work_kind is null or p.kind=work_kind)
      and (before_at is null or (p.created_at,p.id)<
        (before_at,coalesce(before_id,'00000000-0000-0000-0000-000000000000'::uuid)))
      and (target_id is null or (p.id=target_id and target_type='post'))
    order by p.created_at desc,p.id desc limit (select n from size))
    union all
    (select r.id,r.user_id,r.work_key,r.published_at,nullif(r.episode,0),
      case when btrim(r.review)<>'' then 'review' else 'rating' end,
      case when target_id=r.id and btrim(r.review)<>'' then r.review end,
      btrim(r.review)<>'' and r.spoiler_reported,r.rating,r.emotion
    from public.miauboxd_social_reviews r
    join public.miauboxd_social_profiles a on a.user_id=r.user_id
      and not a.is_private and not a.moderated
    join public.miauboxd_social_works w on w.user_id=r.user_id and w.work_key=r.work_key
    where auth.uid() is not null and r.user_id<>auth.uid()
      and r.published_at is not null and not r.moderated
      and not miauboxd_private.is_blocked(r.user_id)
      and (btrim(r.review)<>'' or r.rating is not null or r.emotion is not null)
      and (work_kind is null or r.kind=work_kind)
      and (before_at is null or (r.published_at,r.id)<
        (before_at,coalesce(before_id,'00000000-0000-0000-0000-000000000000'::uuid)))
      and (target_id is null or (r.id=target_id and target_type=
        case when btrim(r.review)<>'' then 'review' else 'rating' end))
    order by r.published_at desc,r.id desc limit (select n from size))
    union all
    (select m.id,m.user_id,m.work_key,m.happened_at,null::integer,
      case m.status when 1 then 'started' else 'completed' end,
      null::text,false,null::smallint,null::smallint
    from public.miauboxd_social_milestones m
    join public.miauboxd_social_profiles a on a.user_id=m.user_id
      and not a.is_private and not a.moderated and a.share_milestones
    join public.miauboxd_social_works w on w.user_id=m.user_id and w.work_key=m.work_key
    where include_milestones and auth.uid() is not null and m.user_id<>auth.uid()
      and not miauboxd_private.is_blocked(m.user_id)
      and target_id is null and (work_kind is null or w.kind=work_kind)
      and (before_at is null or (m.happened_at,m.id)<
        (before_at,coalesce(before_id,'00000000-0000-0000-0000-000000000000'::uuid)))
    order by m.happened_at desc,m.id desc limit (select n from size))
  )
  select e.id,e.user_id,e.happened_at,e.episode,e.event_type,
    jsonb_build_object('work_key',w.work_key,'kind',w.kind,'status',w.status,
      'favorite',w.favorite,'title',w.title,'catalog_id',w.catalog_id,'platform',w.platform,
      'feed_rating',e.rating::numeric/2,'feed_emotion',e.emotion),
    jsonb_build_object('username',a.username,'avatar',a.avatar),e.body,e.spoiler_reported
  from events e
  join public.miauboxd_social_works w on w.user_id=e.user_id and w.work_key=e.work_key
  join public.miauboxd_social_profiles a on a.user_id=e.user_id
  order by e.happened_at desc,e.id desc
  limit (select n from size);
$fn$;
revoke all on function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text,boolean)
  from public,anon,authenticated;
grant execute on function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text,boolean)
  to authenticated;
notify pgrst,'reload schema';
commit;
