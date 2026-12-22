-- A null p_enabled represents first Android notification consent.
-- Insert only when missing; never override an explicit preference on any device.
-- Keep execution privilege, existing route and weekly cron activation unchanged.
begin;
create or replace function public.miauboxd_weekly_digest_preference(p_enabled boolean,p_offset integer)
returns void language sql security invoker set search_path='' as $$
 insert into public.miauboxd_weekly_digest(user_id,enabled,offset_minutes)
 select auth.uid(),coalesce(p_enabled,true),p_offset
 where auth.uid() is not null and exists(
   select 1 from public.miauboxd_social_profiles p
   where p.user_id=auth.uid() and not p.moderated
     and (p_enabled is not null or p.notify_social)
 )
 on conflict(user_id) do update set enabled=excluded.enabled,offset_minutes=excluded.offset_minutes
 where p_enabled is not null
   and (miauboxd_weekly_digest.enabled,miauboxd_weekly_digest.offset_minutes)
     is distinct from (excluded.enabled,excluded.offset_minutes);
$$;
revoke all on function public.miauboxd_weekly_digest_preference(boolean,integer) from public,anon,authenticated;
grant execute on function public.miauboxd_weekly_digest_preference(boolean,integer) to authenticated;
commit;
