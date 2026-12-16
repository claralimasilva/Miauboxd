-- Allow the new profile creation screen to submit explicit social choices.
-- Legacy clients omit these fields, retaining their previous private defaults.
-- Existing profiles and their notification preferences are not modified.
begin;
grant insert (is_private, discoverable, share_library, share_progress,
  share_reviews, share_activity, notify_social)
  on public.miauboxd_social_profiles to authenticated;
drop policy if exists miauboxd_profile_create_own on public.miauboxd_social_profiles;
create policy miauboxd_profile_create_own
  on public.miauboxd_social_profiles for insert to authenticated
  with check ((select auth.uid()) = user_id);
commit;
