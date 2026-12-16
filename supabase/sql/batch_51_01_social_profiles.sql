-- Batch 51.1: isolated, opt-in social identity.
-- Review and execute on a non-production database first.
begin;

create table public.miauboxd_social_profiles (
  user_id uuid primary key default auth.uid()
    references auth.users(id) on delete cascade,
  username text not null unique
    check (username ~ '^[a-z0-9_]{3,24}$'),
  display_name text not null
    check (char_length(btrim(display_name)) between 1 and 60),
  biography text not null default ''
    check (char_length(biography) <= 280),
  is_private boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.miauboxd_social_profiles enable row level security;
revoke all on public.miauboxd_social_profiles from public, anon, authenticated;
grant select, delete on public.miauboxd_social_profiles to authenticated;
grant insert (username, display_name, biography)
  on public.miauboxd_social_profiles to authenticated;
grant update (username, display_name, biography)
  on public.miauboxd_social_profiles to authenticated;

create policy miauboxd_profile_read_own
  on public.miauboxd_social_profiles for select to authenticated
  using ((select auth.uid()) = user_id);
create policy miauboxd_profile_create_own
  on public.miauboxd_social_profiles for insert to authenticated
  with check ((select auth.uid()) = user_id and is_private);
create policy miauboxd_profile_update_own
  on public.miauboxd_social_profiles for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id and is_private);
create policy miauboxd_profile_delete_own
  on public.miauboxd_social_profiles for delete to authenticated
  using ((select auth.uid()) = user_id);

-- Until follows/blocking policies exist, no other account can read
-- a profile, and no client can change its visibility.
commit;
