-- Batch 51.2: compact profile discovery and follow/block relations.
-- Apply after batch_51_01_social_profiles.sql, on a test database first.
begin;

alter table public.miauboxd_social_profiles
  add column avatar smallint not null default 0 check (avatar between 0 and 5),
  add column discoverable boolean not null default false,
  add column share_library boolean not null default false,
  add column share_progress boolean not null default false,
  add column share_reviews boolean not null default false,
  add column share_activity boolean not null default false;

-- No binary avatars or duplicated catalog metadata.
grant insert (avatar) on public.miauboxd_social_profiles to authenticated;
grant update (avatar, discoverable, is_private, share_library, share_progress,
  share_reviews, share_activity)
  on public.miauboxd_social_profiles to authenticated;

drop policy miauboxd_profile_update_own on public.miauboxd_social_profiles;
create policy miauboxd_profile_update_own
  on public.miauboxd_social_profiles for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create table public.miauboxd_social_follows (
  follower_id uuid not null default auth.uid()
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  followed_id uuid not null
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  accepted boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (follower_id, followed_id),
  check (follower_id <> followed_id)
);
create index miauboxd_social_follows_incoming
  on public.miauboxd_social_follows (followed_id, follower_id);

create table public.miauboxd_social_blocks (
  blocker_id uuid not null default auth.uid()
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  blocked_id uuid not null
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  blocked_username text check (char_length(blocked_username) <= 24),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index miauboxd_social_blocks_incoming
  on public.miauboxd_social_blocks (blocked_id, blocker_id);

alter table public.miauboxd_social_follows enable row level security;
alter table public.miauboxd_social_blocks enable row level security;
revoke all on public.miauboxd_social_follows from public, anon, authenticated;
revoke all on public.miauboxd_social_blocks from public, anon, authenticated;
grant select, delete on public.miauboxd_social_follows to authenticated;
grant insert (followed_id), update (accepted)
  on public.miauboxd_social_follows to authenticated;
grant select, delete on public.miauboxd_social_blocks to authenticated;
grant insert (blocked_id) on public.miauboxd_social_blocks to authenticated;

create policy miauboxd_follow_read_participant
  on public.miauboxd_social_follows for select to authenticated
  using ((select auth.uid()) in (follower_id, followed_id));
create policy miauboxd_follow_request
  on public.miauboxd_social_follows for insert to authenticated
  with check ((select auth.uid()) = follower_id);
create policy miauboxd_follow_accept
  on public.miauboxd_social_follows for update to authenticated
  using ((select auth.uid()) = followed_id and not accepted)
  with check ((select auth.uid()) = followed_id and accepted);
create policy miauboxd_follow_remove
  on public.miauboxd_social_follows for delete to authenticated
  using ((select auth.uid()) in (follower_id, followed_id));

create policy miauboxd_block_read_own
  on public.miauboxd_social_blocks for select to authenticated
  using ((select auth.uid()) = blocker_id);
create policy miauboxd_block_create_own
  on public.miauboxd_social_blocks for insert to authenticated
  with check ((select auth.uid()) = blocker_id);
create policy miauboxd_block_delete_own
  on public.miauboxd_social_blocks for delete to authenticated
  using ((select auth.uid()) = blocker_id);

-- A narrowly scoped helper is necessary because the blocked party cannot
-- directly read the other account's block list. Not an exposed API schema.
create schema miauboxd_private;
revoke all on schema miauboxd_private from public, anon, authenticated;
grant usage on schema miauboxd_private to authenticated;
create function miauboxd_private.is_blocked(other_id uuid)
returns boolean
language sql volatile security definer
set search_path = ''
as $$
  select auth.uid() is null or exists (
    select 1 from public.miauboxd_social_blocks b
    where (b.blocker_id = auth.uid() and b.blocked_id = other_id)
       or (b.blocked_id = auth.uid() and b.blocker_id = other_id)
  );
$$;
revoke all on function miauboxd_private.is_blocked(uuid) from public, anon, authenticated;
grant execute on function miauboxd_private.is_blocked(uuid) to authenticated;

-- Discovery is opt-in. A private, discoverable profile exposes only this
-- profile header; library permissions are enforced separately in 51.3.
create policy miauboxd_profile_discover
  on public.miauboxd_social_profiles for select to authenticated
  using (
    not miauboxd_private.is_blocked(user_id)
    and (
      discoverable or not is_private or exists (
        select 1 from public.miauboxd_social_follows f
        where (f.follower_id = (select auth.uid()) and f.followed_id = user_id)
           or (f.followed_id = (select auth.uid()) and f.follower_id = user_id)
      )
    )
  );

-- Serialize mutations of the same unordered pair. Blocks remove pending and
-- accepted follows in both directions; unblocking never restores a follow.
create function miauboxd_private.lock_pair(a uuid, b uuid)
returns void language sql security invoker set search_path = ''
as $$
  select pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(
      least(a, b)::text || ':' || greatest(a, b)::text, 51
    )
  );
$$;
revoke all on function miauboxd_private.lock_pair(uuid, uuid) from public, anon, authenticated;
grant execute on function miauboxd_private.lock_pair(uuid, uuid) to authenticated;

create function miauboxd_private.guard_follow()
returns trigger language plpgsql security invoker set search_path = ''
as $$
declare
  target_private boolean;
begin
  if auth.uid() is null or
     (tg_op = 'INSERT' and new.follower_id <> auth.uid()) or
     (tg_op = 'UPDATE' and new.followed_id <> auth.uid()) then
    raise exception 'Invalid follow actor' using errcode = '42501';
  end if;
  perform miauboxd_private.lock_pair(new.follower_id, new.followed_id);
  if miauboxd_private.is_blocked(
    case when auth.uid() = new.follower_id then new.followed_id
      else new.follower_id end
  ) then
    raise exception 'Follow unavailable' using errcode = '42501';
  end if;
  if tg_op = 'INSERT' then
    select p.is_private into target_private
      from public.miauboxd_social_profiles p where p.user_id = new.followed_id;
    if not found then
      raise exception 'Profile unavailable' using errcode = '42501';
    end if;
    new.accepted := not target_private;
  end if;
  return new;
end;
$$;
revoke all on function miauboxd_private.guard_follow() from public, anon, authenticated;
create trigger miauboxd_guard_follow before insert or update
  on public.miauboxd_social_follows for each row
  execute function miauboxd_private.guard_follow();

create function miauboxd_private.revoke_follows_on_block()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if new.blocker_id is distinct from auth.uid() then
    raise exception 'Invalid block actor' using errcode = '42501';
  end if;
  perform miauboxd_private.lock_pair(new.blocker_id, new.blocked_id);
  -- A tiny snapshot lets the owner identify and unblock a hidden profile.
  select p.username into new.blocked_username
    from public.miauboxd_social_profiles p where p.user_id = new.blocked_id;
  delete from public.miauboxd_social_follows
    where (follower_id = new.blocker_id and followed_id = new.blocked_id)
       or (follower_id = new.blocked_id and followed_id = new.blocker_id);
  return new;
end;
$$;
revoke all on function miauboxd_private.revoke_follows_on_block() from public, anon, authenticated;
create trigger miauboxd_revoke_follows before insert
  on public.miauboxd_social_blocks for each row
  execute function miauboxd_private.revoke_follows_on_block();

-- Only explicit exclusions occupy storage; no title, poster or review is sent.
create table public.miauboxd_social_hidden_works (
  user_id uuid not null default auth.uid()
    references public.miauboxd_social_profiles(user_id) on delete cascade,
  work_key text not null check (work_key ~ '^[0-9a-f]{64}$'),
  primary key (user_id, work_key)
);
alter table public.miauboxd_social_hidden_works enable row level security;
revoke all on public.miauboxd_social_hidden_works from public, anon, authenticated;
grant select, delete on public.miauboxd_social_hidden_works to authenticated;
grant insert (work_key) on public.miauboxd_social_hidden_works to authenticated;
create policy miauboxd_hidden_read_own
  on public.miauboxd_social_hidden_works for select to authenticated
  using ((select auth.uid()) = user_id);
create policy miauboxd_hidden_insert_own
  on public.miauboxd_social_hidden_works for insert to authenticated
  with check ((select auth.uid()) = user_id);
create policy miauboxd_hidden_delete_own
  on public.miauboxd_social_hidden_works for delete to authenticated
  using ((select auth.uid()) = user_id);

-- Future projections must pass the same stable instance key used by the
-- exclusion list. This helper is not exposed as a REST RPC.
create function miauboxd_private.can_share_work(
  owner_id uuid, instance_key text, scope text
)
returns boolean language sql stable security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and instance_key ~ '^[0-9a-f]{64}$'
    and not miauboxd_private.is_blocked(owner_id)
    and exists (
      select 1 from public.miauboxd_social_profiles p
      where p.user_id = owner_id
        and p.share_library
        and case scope
          when 'library' then true
          when 'progress' then p.share_progress
          when 'reviews' then p.share_reviews
          when 'activity' then p.share_activity
          else false
        end
        and (
          not p.is_private or p.user_id = auth.uid()
          or exists (
            select 1 from public.miauboxd_social_follows f
            where f.follower_id = auth.uid()
              and f.followed_id = p.user_id and f.accepted
          )
        )
        and not exists (
          select 1 from public.miauboxd_social_hidden_works h
          where h.user_id = p.user_id and h.work_key = instance_key
        )
    );
$$;
revoke all on function miauboxd_private.can_share_work(uuid,text,text)
  from public, anon, authenticated;
grant execute on function miauboxd_private.can_share_work(uuid,text,text)
  to authenticated;

commit;
