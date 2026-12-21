begin;

-- One row per unordered pair: requesting is not accepting, even for public profiles.
create table public.miauboxd_friendships (
  member_low uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
  member_high uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
  request_id uuid not null unique default gen_random_uuid(),
  requested_by uuid not null,
  requested_at timestamptz not null default clock_timestamp(),
  accepted_at timestamptz,
  imported boolean not null default false,
  primary key (member_low,member_high),
  check (member_low<member_high),
  check (requested_by in (member_low,member_high)),
  check (accepted_at is null or accepted_at>=requested_at)
);
create index miauboxd_friendships_high on public.miauboxd_friendships(member_high,member_low);
alter table public.miauboxd_friendships enable row level security;
revoke all on public.miauboxd_friendships from public,anon,authenticated;
grant select on public.miauboxd_friendships to authenticated;
grant select on public.miauboxd_friendships to service_role;
create policy friendship_members on public.miauboxd_friendships for select to authenticated
using ((select auth.uid()) in (member_low,member_high)
  and not miauboxd_private.is_blocked(
    case when member_low=(select auth.uid()) then member_high else member_low end));

-- Count only newly sent requests, even if the sender later cancels them.
-- One private row per sender; account deletion clears the counter.
create table miauboxd_private.friendship_request_budget (
  sender uuid primary key references public.miauboxd_social_profiles(user_id) on delete cascade,
  started_at timestamptz not null,
  sent integer not null check (sent between 1 and 10)
);
alter table miauboxd_private.friendship_request_budget enable row level security;
revoke all on miauboxd_private.friendship_request_budget from public,anon,authenticated;

create function public.miauboxd_friendship_change(p_other uuid,p_action text,p_request uuid default null)
returns text language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=auth.uid();
  lo uuid:=least(actor,p_other);
  hi uuid:=greatest(actor,p_other);
  pair public.miauboxd_friendships%rowtype;
  requested_now timestamptz;
  budget_rows integer;
begin
  if actor is null or p_other is null or actor=p_other or p_action is null or
    p_action not in ('request','accept','decline','cancel','remove') then
    raise exception 'Invalid friendship action' using errcode='22023';
  end if;
  perform miauboxd_private.lock_pair(actor,p_other);
  select * into pair from public.miauboxd_friendships where member_low=lo and member_high=hi;
  if p_action in ('decline','cancel','remove') then
    if pair.request_id is distinct from p_request or p_request is null then return 'stale'; end if;
    if (p_action='remove' and pair.accepted_at is null)
      or (p_action<>'remove' and pair.accepted_at is not null)
      or (p_action='decline' and pair.requested_by=actor)
      or (p_action='cancel' and pair.requested_by<>actor) then return 'stale'; end if;
    delete from public.miauboxd_friendships where member_low=lo and member_high=hi;
    return 'none';
  end if;
  if miauboxd_private.is_blocked(p_other)
    or not exists(select 1 from public.miauboxd_social_profiles where user_id=actor and not moderated) then
    raise exception 'Friendship unavailable' using errcode='42501';
  end if;
  if p_action='accept' then
    if pair.request_id is distinct from p_request or p_request is null then return 'stale'; end if;
    if pair.requested_by=actor or not exists(
      select 1 from public.miauboxd_social_profiles where user_id=p_other and not moderated
    ) then
      raise exception 'Friendship unavailable' using errcode='42501';
    end if;
    update public.miauboxd_friendships set accepted_at=clock_timestamp()
      where member_low=lo and member_high=hi and accepted_at is null;
    return 'friends';
  end if;
  if pair.request_id is not null then
    if pair.accepted_at is not null then return 'friends'; end if;
    if pair.requested_by=actor then return 'sent'; end if;
    return 'received';
  end if;
  if not exists(select 1 from public.miauboxd_social_profiles
    where user_id=p_other and not moderated and (not is_private or discoverable)) then
    raise exception 'Friendship unavailable' using errcode='42501';
  end if;
  requested_now:=clock_timestamp();
  insert into miauboxd_private.friendship_request_budget as budget(sender,started_at,sent)
    values(actor,requested_now,1)
  on conflict(sender) do update set
    started_at=case when budget.started_at<=excluded.started_at-interval '10 minutes'
      then excluded.started_at else budget.started_at end,
    sent=case when budget.started_at<=excluded.started_at-interval '10 minutes'
      then 1 else budget.sent+1 end
  where budget.started_at<=excluded.started_at-interval '10 minutes' or budget.sent<10;
  get diagnostics budget_rows=row_count;
  if budget_rows=0 then return 'rate_limited'; end if;
  insert into public.miauboxd_friendships(member_low,member_high,requested_by)
    values(lo,hi,actor);
  return 'sent';
end $$;
revoke all on function public.miauboxd_friendship_change(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_friendship_change(uuid,text,uuid) to authenticated;

create function miauboxd_private.remove_friendship_on_block()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform miauboxd_private.lock_pair(new.blocker_id,new.blocked_id);
  delete from public.miauboxd_friendships
    where member_low=least(new.blocker_id,new.blocked_id)
      and member_high=greatest(new.blocker_id,new.blocked_id);
  return new;
end $$;
revoke all on function miauboxd_private.remove_friendship_on_block() from public,anon,authenticated;
create trigger miauboxd_remove_friendship_on_block after insert on public.miauboxd_social_blocks
for each row execute function miauboxd_private.remove_friendship_on_block();

-- The notification drawer may display a private requester's name only to
-- the person they explicitly sent the pending request to.
create function public.miauboxd_friendship_inbox(p_offset integer default 0)
returns table(request_id uuid,sender_id uuid,display_name text,requested_at timestamptz)
language sql stable security definer set search_path='' as $$
  select f.request_id,p.user_id,p.display_name,f.requested_at
  from public.miauboxd_friendships f
  join public.miauboxd_social_profiles p on p.user_id=f.requested_by and not p.moderated
  join public.miauboxd_social_profiles viewer on viewer.user_id=auth.uid() and not viewer.moderated
  where viewer.user_id in (f.member_low,f.member_high) and viewer.user_id<>f.requested_by
    and f.accepted_at is null and not miauboxd_private.is_blocked(f.requested_by)
  order by f.requested_at desc,p.user_id
  offset greatest(0,coalesce(p_offset,0)) limit 50
$$;
revoke all on function public.miauboxd_friendship_inbox(integer) from public,anon,authenticated;
grant execute on function public.miauboxd_friendship_inbox(integer) to authenticated;

-- Profile controls only need the relationship involving the signed-in person.
create function public.miauboxd_friendship_status(p_other uuid)
returns table(request_id uuid,relationship text)
language sql stable security invoker set search_path='' as $$
  select f.request_id,case
    when f.accepted_at is not null then 'friends'
    when f.requested_by=auth.uid() then 'sent'
    else 'received' end
  from public.miauboxd_friendships f
  where p_other is distinct from auth.uid() and
    f.member_low=least(auth.uid(),p_other) and
    f.member_high=greatest(auth.uid(),p_other) and p_other is not null
$$;
revoke all on function public.miauboxd_friendship_status(uuid) from public,anon,authenticated;
grant execute on function public.miauboxd_friendship_status(uuid) to authenticated;

-- Accepted friends only. This does not grant access to anyone's library.
create function public.miauboxd_my_friends(p_offset integer default 0)
returns table(friend_id uuid,username text,display_name text,accepted_at timestamptz,request_id uuid)
language sql stable security definer set search_path='' as $$
  select p.user_id,p.username,p.display_name,f.accepted_at,f.request_id
  from public.miauboxd_friendships f
  join public.miauboxd_social_profiles viewer
    on viewer.user_id=auth.uid() and not viewer.moderated
  join public.miauboxd_social_profiles p
    on p.user_id=case when viewer.user_id=f.member_low then f.member_high else f.member_low end
    and not p.moderated
  where viewer.user_id in (f.member_low,f.member_high)
    and f.accepted_at is not null and not miauboxd_private.is_blocked(p.user_id)
  order by f.accepted_at desc,p.user_id
  offset least(5000,greatest(0,coalesce(p_offset,0))) limit 50
$$;
revoke all on function public.miauboxd_my_friends(integer) from public,anon,authenticated;
grant execute on function public.miauboxd_my_friends(integer) to authenticated;

-- Preserve accepted reciprocal follows as friendships. Existing single-direction
-- relationships become pending inbox requests only; imported=true forbids push.
insert into public.miauboxd_friendships(member_low,member_high,requested_by,requested_at,accepted_at,imported)
select a.follower_id,a.followed_id,a.follower_id,
  least(a.created_at,b.created_at),greatest(a.created_at,b.created_at),true
from public.miauboxd_social_follows a
join public.miauboxd_social_follows b
  on b.follower_id=a.followed_id and b.followed_id=a.follower_id and b.accepted
join public.miauboxd_social_profiles p on p.user_id=a.follower_id and not p.moderated
join public.miauboxd_social_profiles q on q.user_id=a.followed_id and not q.moderated
where a.accepted and a.follower_id<a.followed_id
  and not exists(select 1 from public.miauboxd_social_blocks x
    where (x.blocker_id=a.follower_id and x.blocked_id=a.followed_id)
       or (x.blocker_id=a.followed_id and x.blocked_id=a.follower_id))
on conflict(member_low,member_high) do nothing;

-- A canonical unordered pair holds at most one pending request. If both
-- directions exist but weren't both accepted, prefer the earliest request.
insert into public.miauboxd_friendships(member_low,member_high,requested_by,requested_at,imported)
select distinct on (least(f.follower_id,f.followed_id),greatest(f.follower_id,f.followed_id))
  least(f.follower_id,f.followed_id),greatest(f.follower_id,f.followed_id),
  f.follower_id,f.created_at,true
from public.miauboxd_social_follows f
join public.miauboxd_social_profiles p on p.user_id=f.follower_id and not p.moderated
join public.miauboxd_social_profiles q on q.user_id=f.followed_id and not q.moderated
where not exists(select 1 from public.miauboxd_social_blocks x
    where (x.blocker_id=f.follower_id and x.blocked_id=f.followed_id)
       or (x.blocker_id=f.followed_id and x.blocked_id=f.follower_id))
order by least(f.follower_id,f.followed_id),greatest(f.follower_id,f.followed_id),
         f.created_at,f.follower_id
on conflict(member_low,member_high) do nothing;


-- Only the new, explicitly friend-scoped feed changes. Legacy clients keep
-- their prior RPC during a controlled rollout. SECURITY INVOKER keeps all
-- existing work/profile, hidden, private-post and moderation rules in force.
create or replace function public.miauboxd_friend_feed_v1(
  own boolean default false, page_offset integer default 0,
  page_limit integer default 20, target_id uuid default null, target_type text default null
)
returns table(id uuid,user_id uuid,happened_at timestamptz,episode integer,
  event_type text,work jsonb,author jsonb,body text,spoiler_reported boolean)
language sql stable security invoker set search_path=''
as $fn$
  with actors as (
    select auth.uid() as actor where own and auth.uid() is not null
    union
    select case when f.member_low=auth.uid() then f.member_high else f.member_low end
    from public.miauboxd_friendships f
    where not own and auth.uid() in (f.member_low,f.member_high)
      and f.accepted_at is not null
  ), events as (
    select a.id,a.user_id,a.work_key,a.happened_at,a.episode,
      'activity'::text as event_type,null::text as body,false as spoiler_reported,
      null::smallint as rating,null::smallint as emotion
    from public.miauboxd_social_activity a join actors x on x.actor=a.user_id
    where not a.moderated
    union all
    select p.id,p.author_id,p.work_key,p.created_at,nullif(p.episode,0),
      'post',case when target_id=p.id and target_type='post' then p.body end,p.spoiler_reported,
      r.rating,r.emotion
    from public.miauboxd_community_posts p join actors x on x.actor=p.author_id
    left join public.miauboxd_social_reviews r on r.user_id=p.author_id and r.kind=p.kind and r.catalog_id=p.catalog_id and r.episode=p.episode and not r.moderated
    where not p.moderated
    union all
    select r.id,r.user_id,r.work_key,r.published_at,nullif(r.episode,0),
      case when btrim(r.review)<>'' then 'review' else 'rating' end,
      case when target_id=r.id and target_type='review' and btrim(r.review)<>'' then r.review end,
      case when btrim(r.review)<>'' then r.spoiler_reported else false end,r.rating,r.emotion
    from public.miauboxd_social_reviews r join actors x on x.actor=r.user_id
    where not r.moderated and (btrim(r.review)<>'' or r.rating is not null or r.emotion is not null)
  )
  select e.id,e.user_id,e.happened_at,e.episode,e.event_type,
    jsonb_build_object('work_key',w.work_key,'kind',w.kind,'status',w.status,
      'favorite',w.favorite,'title',w.title,'catalog_id',w.catalog_id,'platform',w.platform,
      'feed_rating',e.rating::numeric/2,'feed_emotion',e.emotion),
    jsonb_build_object('username',p.username,'avatar',p.avatar),e.body,e.spoiler_reported
  from events e join public.miauboxd_social_works w
    on w.user_id=e.user_id and w.work_key=e.work_key
  join public.miauboxd_social_profiles p on p.user_id=e.user_id
  where auth.uid() is not null and not p.moderated
    and not miauboxd_private.is_blocked(e.user_id)
    and (target_id is null or (e.id=target_id and e.event_type=target_type))
  order by e.happened_at desc nulls last,e.event_type,e.id
  offset greatest(0,coalesce(page_offset,0))
  limit least(20,greatest(1,coalesce(page_limit,20)));
$fn$;
revoke all on function public.miauboxd_friend_feed_v1(boolean,integer,integer,uuid,text) from public,anon,authenticated;
grant execute on function public.miauboxd_friend_feed_v1(boolean,integer,integer,uuid,text) to authenticated;

commit;
