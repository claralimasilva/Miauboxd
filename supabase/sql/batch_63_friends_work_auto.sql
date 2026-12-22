-- Upgrade after batch 62, preserving groups, consent and membership.
begin;
create or replace function miauboxd_private.friends_work_valid_progress(p_kind text,p_progress jsonb)
returns boolean language plpgsql immutable set search_path = ''
as $$
begin
  if p_progress is null then return true; end if;
  if pg_catalog.pg_column_size(p_progress)>128
    or pg_catalog.jsonb_typeof(p_progress) is distinct from 'object' then return false; end if;
  case p_kind
    when 'series','anime' then
      if p_progress ? 'absolute_episode' then
        return (p_progress - 'absolute_episode')='{}'::jsonb
          and pg_catalog.jsonb_typeof(p_progress->'absolute_episode')='number'
          and (p_progress->>'absolute_episode') ~ '^[1-9][0-9]{0,4}$';
      end if;
      return (p_progress - array['season','episode'])='{}'::jsonb
        and pg_catalog.jsonb_typeof(p_progress->'season')='number'
        and pg_catalog.jsonb_typeof(p_progress->'episode')='number'
        and (p_progress->>'season') ~ '^[0-9]{1,3}$'
        and (p_progress->>'episode') ~ '^[1-9][0-9]{0,4}$';
    when 'film','game' then
      return (p_progress - 'done')='{}'::jsonb
        and pg_catalog.jsonb_typeof(p_progress->'done')='boolean';
    when 'book' then
      return (p_progress - 'percent')='{}'::jsonb
        and pg_catalog.jsonb_typeof(p_progress->'percent')='number'
        and (p_progress->>'percent') ~ '^([0-9]|[1-9][0-9]|100)$';
    else return false;
  end case;
end;
$$;

create or replace function public.miauboxd_friends_work_auto_progress(p_group uuid,p_generation uuid,p_progress jsonb)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare actor uuid := miauboxd_private.friends_work_actor();
begin
  update miauboxd_private.friends_work_members m set progress=p_progress
  from miauboxd_private.friends_work_groups g
  where g.id=p_group and m.group_id=g.id and m.user_id=actor and m.state='accepted'
    and p_generation=(case when actor=g.owner_id then g.id else m.friendship_request end)
    and (actor=g.owner_id or m.friendship_request=miauboxd_private.friends_work_pair(actor,g.owner_id))
    and miauboxd_private.friends_work_valid_progress(g.kind,p_progress) is true;
  return found;
end;
$$;

create or replace function public.miauboxd_friends_work_list(p_work_key text default null)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare actor uuid := miauboxd_private.friends_work_actor();
begin
  if p_work_key is not null and (length(p_work_key)>240 or p_work_key ~ '[[:cntrl:]]') then
    raise exception 'invalid work key' using errcode='22023';
  end if;
  return coalesce((
    select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'group_id',g.id,'work_key',g.work_key,'kind',g.kind,'title',g.title,
      'owner_id',g.owner_id,'owner_name',owner.display_name,'state',me.state,
      'membership_generation',case when me.state='accepted' then
        case when g.owner_id=actor then g.id else me.friendship_request end
        else null end,
      'participants',case when me.state='accepted' then coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'user_id',m.user_id,'name',p.display_name,'progress',m.progress
        ) order by m.user_id)
        from miauboxd_private.friends_work_members m
        join public.miauboxd_social_profiles p on p.user_id=m.user_id and not p.moderated
        where m.group_id=g.id and m.state='accepted'
          and (m.user_id=g.owner_id or m.friendship_request=miauboxd_private.friends_work_pair(g.owner_id,m.user_id))
          and (m.user_id=actor or miauboxd_private.friends_work_pair(actor,m.user_id) is not null)
      ),'[]'::jsonb) else '[]'::jsonb end
    ) order by g.created_at desc,g.id)
    from (
      select groups.* from miauboxd_private.friends_work_groups groups
      join miauboxd_private.friends_work_members member on member.group_id=groups.id and member.user_id=actor
      where member.state in ('pending','accepted')
        and (p_work_key is null or groups.work_key=p_work_key)
        and (groups.owner_id=actor or member.friendship_request=miauboxd_private.friends_work_pair(actor,groups.owner_id))
      order by groups.created_at desc,groups.id limit 50
    ) g
    join miauboxd_private.friends_work_members me on me.group_id=g.id and me.user_id=actor
    join public.miauboxd_social_profiles owner on owner.user_id=g.owner_id and not owner.moderated
  ),'[]'::jsonb);
end;
$$;

revoke all on function public.miauboxd_friends_work_auto_progress(uuid,uuid,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.miauboxd_friends_work_auto_progress(uuid,uuid,jsonb) to authenticated;
commit;
