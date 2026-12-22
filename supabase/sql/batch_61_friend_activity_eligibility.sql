-- Staging only: shared eligibility for future push collection and delivery.
-- Does not create jobs, expose notification content, or enable dispatch.
begin;
grant select(user_id,share_library,share_activity,share_progress,share_reviews,notify_social,moderated,is_private)
  on public.miauboxd_social_profiles to service_role;
grant select(user_id,work_key,kind,catalog_id) on public.miauboxd_social_works to service_role;
grant select(user_id,work_key) on public.miauboxd_social_hidden_works to service_role;
grant select(id,user_id,work_key,happened_at,episode,moderated) on public.miauboxd_social_activity to service_role;
grant select(id,author_id,work_key,kind,catalog_id,episode,created_at,moderated,is_private)
  on public.miauboxd_community_posts to service_role;
grant select(id,user_id,work_key,kind,catalog_id,published_at,moderated,review)
  on public.miauboxd_social_reviews to service_role;

-- Standalone: friendship invitations need not be installed to activate kind 9.
grant select(member_low,member_high,accepted_at) on public.miauboxd_friendships to service_role;
grant select(blocker_id,blocked_id) on public.miauboxd_social_blocks to service_role;
grant select(recipient,actor,kind,review_id,post_id,post_reply)
  on public.miauboxd_social_notifications to service_role;

-- No historic replay. For the first staged pass, private profiles remain
-- ineligible until the new friendship and legacy follow RLS are aligned.
create table miauboxd_private.friend_activity_push_floor (
  singleton boolean primary key check (singleton),
  active_after timestamptz not null,
  -- Default closed. The operator can allow exactly two synthetic identities,
  -- or separately open production after real-device validation.
  mode text not null default 'disabled' check (mode in ('disabled','pilot','enabled')),
  pilot_a uuid,
  pilot_b uuid,
  check ((mode <> 'pilot' and pilot_a is null and pilot_b is null)
      or (mode = 'pilot' and pilot_a is not null and pilot_b is not null and pilot_a <> pilot_b))
);
insert into miauboxd_private.friend_activity_push_floor(singleton,active_after)
values(true,clock_timestamp());
revoke all on miauboxd_private.friend_activity_push_floor from public,anon,authenticated,service_role;
grant select on miauboxd_private.friend_activity_push_floor to service_role;

create function public.miauboxd_friend_activity_eligible(
  event_id uuid, event_source text, destination uuid
) returns timestamptz
language sql stable security invoker set search_path='' as $$
  with event as (
    select a.user_id as actor,a.work_key,a.happened_at as at,
           a.episode is not null as needs_progress,null::smallint as kind,null::text as catalog
      from public.miauboxd_social_activity a
      where event_source='activity' and a.id=event_id and not a.moderated
    union all
    select p.author_id,p.work_key,p.created_at,p.episode>0,p.kind,p.catalog_id
      from public.miauboxd_community_posts p
      where event_source='post' and p.id=event_id and not p.moderated and not p.is_private
    union all
    select r.user_id,r.work_key,r.published_at,false,r.kind,r.catalog_id
      from public.miauboxd_social_reviews r
      where event_source='review' and r.id=event_id and not r.moderated
        and btrim(r.review)<>''
  )
  select e.at from event e
  join public.miauboxd_friendships f
    on f.member_low=least(e.actor,destination)
    and f.member_high=greatest(e.actor,destination)
    and f.accepted_at is not null and f.accepted_at<=e.at
  join public.miauboxd_social_profiles actor on actor.user_id=e.actor
  join public.miauboxd_social_profiles recipient on recipient.user_id=destination
  join public.miauboxd_social_works w on w.user_id=e.actor and w.work_key=e.work_key
  cross join miauboxd_private.friend_activity_push_floor floor
  where e.actor<>destination and floor.singleton and e.at>floor.active_after
    -- The same gate is checked again when a leased job resolves its target.
    and (floor.mode='enabled' or (floor.mode='pilot' and
         ((e.actor=floor.pilot_a and destination=floor.pilot_b) or
          (e.actor=floor.pilot_b and destination=floor.pilot_a))))
    and e.at>now()-interval '15 minutes' and e.at<=statement_timestamp()
    and w.kind between 0 and 4
    and (e.kind is null or (e.kind=w.kind and e.catalog=w.catalog_id))
    and not actor.moderated and not actor.is_private and actor.share_library and actor.share_activity
    and (not e.needs_progress or actor.share_progress)
    and (event_source='activity' or actor.share_reviews)
    and not recipient.moderated and recipient.notify_social
    -- A direct mention already uses the canonical notification queue.
    and not exists (
      select 1 from public.miauboxd_social_notifications n
      where n.recipient=destination and n.actor=e.actor and n.kind=5
        and ((event_source='review' and n.review_id=event_id)
          or (event_source='post' and n.post_id=event_id and n.post_reply is null))
    )
    and not exists (
      select 1 from public.miauboxd_social_hidden_works h
      where h.user_id=e.actor and h.work_key=e.work_key
    )
    and not exists (
      select 1 from public.miauboxd_social_blocks b
      where (b.blocker_id=e.actor and b.blocked_id=destination)
         or (b.blocker_id=destination and b.blocked_id=e.actor)
    );
$$;
revoke all on function public.miauboxd_friend_activity_eligible(uuid,text,uuid)
  from public,anon,authenticated;
grant execute on function public.miauboxd_friend_activity_eligible(uuid,text,uuid) to service_role;
commit;
