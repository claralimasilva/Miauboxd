-- Hosted shared Conta Miau OAuth scope isolation: same restriction as other Miauboxd tables.
begin;
create policy miau_oauth_pilot_guard on public.miauboxd_android_push_devices as restrictive
for all to authenticated using ((select miau_oauth_private.app_allowed('miauboxd')))
with check ((select miau_oauth_private.app_allowed('miauboxd')));
create policy miau_oauth_pilot_guard on public.miauboxd_weekly_digest as restrictive
for all to authenticated using ((select miau_oauth_private.app_allowed('miauboxd')))
with check ((select miau_oauth_private.app_allowed('miauboxd')));
commit;
