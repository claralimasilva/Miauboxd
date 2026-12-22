-- Synthetic policy / ACL fixture only. Does not inspect real users or sessions.
create role authenticated;create role anon;create schema auth;create schema miau_oauth_private;create schema miauboxd_private;
create function auth.jwt() returns jsonb language sql stable as $$select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
create function auth.uid() returns uuid language sql stable as $$select (auth.jwt()->>'sub')::uuid$$;
create function miau_oauth_private.app_allowed(text) returns boolean language sql stable as $$ select auth.jwt()->>'client_id' is null or auth.jwt()->>'client_id' = $1 $$;
create function miauboxd_private.is_blocked(uuid) returns boolean language sql as $$select false$$;
grant usage on schema auth,miau_oauth_private,miauboxd_private to authenticated,anon;
create table public.miauboxd_award_suggestions(user_id uuid);
create table public.miauboxd_friendships(member_low uuid, member_high uuid);
create table public.miauboxd_social_profiles(user_id uuid,username text,display_name text,avatar text,biography text,is_private bool,photo_png text,moderated bool,discoverable bool);
alter table public.miauboxd_award_suggestions enable row level security;
alter table public.miauboxd_friendships enable row level security;
alter table public.miauboxd_social_profiles enable row level security;
grant select on public.miauboxd_award_suggestions,public.miauboxd_friendships,public.miauboxd_social_profiles to authenticated;
create policy award_suggestion_own_read on public.miauboxd_award_suggestions for SELECT to authenticated using (((user_id = ( SELECT auth.uid() AS uid)) AND (NOT COALESCE(((auth.jwt() ->> 'is_anonymous'::text))::boolean, false)) AND ( SELECT miau_oauth_private.app_allowed('miauboxd'::text) AS app_allowed)));
create policy friendship_members on public.miauboxd_friendships for SELECT to authenticated using ((((( SELECT auth.uid() AS uid) = member_low) OR (( SELECT auth.uid() AS uid) = member_high)) AND (NOT miauboxd_private.is_blocked(CASE WHEN (member_low = ( SELECT auth.uid() AS uid)) THEN member_high ELSE member_low END))));
create policy miau_oauth_friendship_guard on public.miauboxd_friendships as restrictive for SELECT to authenticated using (( SELECT miau_oauth_private.app_allowed('miauboxd'::text) AS app_allowed));
create policy miau_oauth_pilot_guard on public.miauboxd_social_profiles as restrictive for ALL to authenticated using (( SELECT miau_oauth_private.app_allowed('miauboxd'::text) AS app_allowed)) with check (( SELECT miau_oauth_private.app_allowed('miauboxd'::text) AS app_allowed));
create policy miauboxd_profile_read_own on public.miauboxd_social_profiles for SELECT to authenticated using ((( SELECT auth.uid() AS uid) = user_id));
create policy profiles_not_moderated on public.miauboxd_social_profiles as restrictive for SELECT to authenticated using (((NOT moderated) OR (user_id = ( SELECT auth.uid() AS uid))));
CREATE OR REPLACE FUNCTION public.miauboxd_welcome_suggestions()
 RETURNS SETOF jsonb LANGUAGE sql SET search_path TO '' AS $function$
  select jsonb_build_object(
    'user_id', p.user_id, 'username', p.username, 'display_name', p.display_name,
    'avatar', p.avatar, 'biography', p.biography, 'is_private', p.is_private,
    'photo_png', p.photo_png
  ) from public.miauboxd_social_profiles p
  where (select auth.uid()) is not null and p.user_id <> (select auth.uid())
    and not p.moderated and not p.is_private
    and (p.discoverable or p.username = 'fixture-pinned')
  order by (p.username = 'fixture-pinned') desc, pg_catalog.random() limit 6
$function$;
revoke execute on function public.miauboxd_welcome_suggestions() from public;
grant execute on function public.miauboxd_welcome_suggestions() to authenticated;
