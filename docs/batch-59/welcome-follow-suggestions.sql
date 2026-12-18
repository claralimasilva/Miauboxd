-- Suggestions are filtered by the same RLS policies as ordinary profiles.
create or replace function public.miauboxd_welcome_suggestions()
returns setof jsonb
language sql volatile security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'user_id', p.user_id, 'username', p.username, 'display_name', p.display_name,
    'avatar', p.avatar, 'biography', p.biography, 'is_private', p.is_private,
    'photo_png', p.photo_png
  )
  from public.miauboxd_social_profiles p
  where (select auth.uid()) is not null
    and p.user_id <> (select auth.uid())
    and not p.moderated and not p.is_private
    and (p.discoverable or p.username = 'clara')
  order by (p.username = 'clara') desc, pg_catalog.random()
  limit 6
$$;
revoke all on function public.miauboxd_welcome_suggestions() from public, anon;
grant execute on function public.miauboxd_welcome_suggestions() to authenticated;
