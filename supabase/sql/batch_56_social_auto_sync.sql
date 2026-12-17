-- Explicit account-level consent for automatic social projection.
-- Existing profiles remain NULL: do not change privacy or infer consent
-- from an old device that never enabled automatic synchronization.
begin;
alter table public.miauboxd_social_profiles
  add column if not exists auto_sync_social boolean;
grant select (auto_sync_social), insert (auto_sync_social), update (auto_sync_social)
  on public.miauboxd_social_profiles to authenticated;
-- Existing own-row INSERT/UPDATE RLS remains in force.
commit;
