\set ON_ERROR_STOP on
-- Disposable social database only; run after the existing weekly migration.
\ir ../hosted/batch_61_weekly_notification_default.sql
begin;
set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,notify_social)
values('weekly_defaults_a','Weekly A',false,true);
select public.miauboxd_weekly_digest_preference(null,-180);
do $$ begin
  if not exists(select 1 from public.miauboxd_weekly_digest
    where user_id=auth.uid() and enabled and offset_minutes=-180 and enabled_at>=now()
      and seen and digest_id is null and last_digest_at is null) then
    raise exception 'First consent must start a new weekly window';
  end if;
end $$;
select public.miauboxd_weekly_digest_preference(false,-180);
-- An automatic default running after a deliberate choice cannot override it,
-- even when the request is made from another device with another offset.
select public.miauboxd_weekly_digest_preference(null,120);
do $$ begin
  if not exists(select 1 from public.miauboxd_weekly_digest
    where user_id=auth.uid() and not enabled and offset_minutes=-180) then
    raise exception 'Default overrode explicit false or changed offset';
  end if;
end $$;
-- Explicit settings behavior remains unchanged.
select public.miauboxd_weekly_digest_preference(true,120);
do $$ begin
  if not exists(select 1 from public.miauboxd_weekly_digest
    where user_id=auth.uid() and enabled and offset_minutes=120) then
    raise exception 'Explicit weekly consent no longer works';
  end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,notify_social)
values('weekly_defaults_b','Weekly B',false,false);
select public.miauboxd_weekly_digest_preference(null,0);
do $$ begin
  if exists(select 1 from public.miauboxd_weekly_digest) then
    raise exception 'Social opt-out or cross-account RLS failed';
  end if;
  if has_function_privilege('anon','public.miauboxd_weekly_digest_preference(boolean,integer)','execute') then
    raise exception 'Anonymous weekly preference allowed';
  end if;
end $$;
reset role;
rollback;
select 'PASS: default weekly consent, cutoff, opt-out and other account' as result;
