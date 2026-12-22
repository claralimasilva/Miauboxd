-- Additive RPC; run only after batch_62_friends_work_progress.
begin;

-- Only the owner learns which people they already invited to this work.
-- Return accepted vs invited, never another person's reason or private state.
create function public.miauboxd_friends_work_invited(p_work_key text)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare actor uuid := miauboxd_private.friends_work_actor();
begin
  if p_work_key is null or length(p_work_key) not between 1 and 240
    or p_work_key !~ '^(series|anime|film|game|book):[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9][A-Za-z0-9._-]*)+$' then
    raise exception 'invalid work' using errcode='22023';
  end if;
  return coalesce((
    select pg_catalog.jsonb_agg(
      pg_catalog.jsonb_build_object('user_id',m.user_id,'accepted',m.state='accepted')
      order by m.user_id
    )
    from miauboxd_private.friends_work_groups g
    join miauboxd_private.friends_work_members m on m.group_id=g.id
    where g.owner_id=actor and g.work_key=p_work_key and m.user_id<>actor
      and m.friendship_request=miauboxd_private.friends_work_pair(actor,m.user_id)
  ),'[]'::jsonb);
end;
$$;
revoke all on function public.miauboxd_friends_work_invited(text)
 from public,anon,authenticated,service_role;
grant execute on function public.miauboxd_friends_work_invited(text) to authenticated;
commit;
