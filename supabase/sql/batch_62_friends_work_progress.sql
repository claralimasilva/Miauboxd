-- Candidate only; apply after batch_61_friendships.sql in a disposable DB first.
begin;

create table miauboxd_private.friends_work_groups (
  id uuid primary key default pg_catalog.gen_random_uuid(),
  owner_id uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
  work_key text not null check (char_length(work_key) between 1 and 240 and work_key !~ '[[:cntrl:]]'),
  kind text not null check (kind in ('series','anime','film','game','book')),
  title text not null check (char_length(title) between 1 and 200 and title !~ '[[:cntrl:]]'),
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  unique (owner_id, work_key)
);
create table miauboxd_private.friends_work_members (
  group_id uuid not null references miauboxd_private.friends_work_groups(id) on delete cascade,
  user_id uuid not null references public.miauboxd_social_profiles(user_id) on delete cascade,
  friendship_request uuid,
  state text not null check (state in ('pending','accepted','declined')),
  progress jsonb check (pg_catalog.pg_column_size(progress) <= 128),
  invited_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (group_id,user_id),
  check (state = 'accepted' or progress is null)
);
create index friends_work_member_lookup on miauboxd_private.friends_work_members(user_id,group_id)
  where state in ('pending','accepted');
alter table miauboxd_private.friends_work_groups enable row level security;
alter table miauboxd_private.friends_work_members enable row level security;
revoke all on miauboxd_private.friends_work_groups,miauboxd_private.friends_work_members
  from public,anon,authenticated,service_role;

create function miauboxd_private.friends_work_actor()
returns uuid language plpgsql stable security definer set search_path = ''
as $$
declare actor uuid := auth.uid();
begin
  if actor is null or coalesce(auth.jwt()->>'is_anonymous','false') <> 'false'
    or not exists(select 1 from public.miauboxd_social_profiles p
                  where p.user_id=actor and not p.moderated) then
    raise exception 'account unavailable' using errcode='42501';
  end if;
  return actor;
end;
$$;

-- Binding invitation to this friendship's generation keeps old consent from
-- reappearing if people unfriend, block, then become friends again.
create function miauboxd_private.friends_work_pair(p_a uuid,p_b uuid)
returns uuid language sql stable security definer set search_path = ''
as $$
  select f.request_id
  from public.miauboxd_friendships f
  join public.miauboxd_social_profiles a on a.user_id=p_a and not a.moderated
  join public.miauboxd_social_profiles b on b.user_id=p_b and not b.moderated
  where f.member_low=least(p_a,p_b) and f.member_high=greatest(p_a,p_b)
    and f.accepted_at is not null
    and not exists (
      select 1 from public.miauboxd_social_blocks z
      where (z.blocker_id=p_a and z.blocked_id=p_b)
         or (z.blocker_id=p_b and z.blocked_id=p_a)
    );
$$;

create function public.miauboxd_friends_work_invite(p_other uuid,p_work_key text,p_kind text,p_title text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := miauboxd_private.friends_work_actor();
  pair uuid;
  chosen miauboxd_private.friends_work_groups%rowtype;
begin
  if p_other is null or p_other=actor or p_kind is null or p_kind not in ('series','anime','film','game','book')
    or p_work_key is null or length(trim(p_work_key)) not between 1 and 240
    or trim(p_work_key) !~ ('^' || p_kind || ':[A-Za-z0-9][A-Za-z0-9._-]*(:[A-Za-z0-9][A-Za-z0-9._-]*)+$')
    or p_title is null or length(trim(p_title)) not between 1 and 200 or p_title ~ '[[:cntrl:]]' then
    raise exception 'invalid invitation' using errcode='22023';
  end if;
  -- Serialize per owner for bounded invitations even across parallel requests.
  perform 1 from public.miauboxd_social_profiles where user_id=actor for update;
  pair := miauboxd_private.friends_work_pair(actor,p_other);
  if pair is null then raise exception 'friendship unavailable' using errcode='42501'; end if;

  select * into chosen from miauboxd_private.friends_work_groups
    where owner_id=actor and work_key=trim(p_work_key);
  if found and chosen.kind<>p_kind then raise exception 'invalid kind' using errcode='22023'; end if;
  if exists(select 1 from miauboxd_private.friends_work_members m
            where m.group_id=chosen.id and m.user_id=p_other and m.friendship_request=pair) then
    return chosen.id;
  end if;
  if (select count(*) from miauboxd_private.friends_work_members m
      join miauboxd_private.friends_work_groups g on g.id=m.group_id
      where g.owner_id=actor and m.user_id<>actor and m.invited_at>pg_catalog.clock_timestamp()-interval '24 hours')>=20
    or (select count(*) from miauboxd_private.friends_work_members m where m.group_id=chosen.id)>=25 then
    raise exception 'invitation limit' using errcode='54000';
  end if;

  if chosen.id is null then
    insert into miauboxd_private.friends_work_groups(owner_id,work_key,kind,title)
      values(actor,trim(p_work_key),p_kind,trim(p_title)) returning * into chosen;
    insert into miauboxd_private.friends_work_members(group_id,user_id,state)
      values(chosen.id,actor,'accepted');
  end if;
  insert into miauboxd_private.friends_work_members(group_id,user_id,friendship_request,state)
    values(chosen.id,p_other,pair,'pending')
    on conflict(group_id,user_id) do update
      set friendship_request=excluded.friendship_request,state='pending',progress=null,
          invited_at=excluded.invited_at
      where friends_work_members.friendship_request is distinct from excluded.friendship_request;
  return chosen.id;
end;
$$;

create function public.miauboxd_friends_work_respond(p_group uuid,p_accept boolean)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare actor uuid := miauboxd_private.friends_work_actor();
begin
  if p_accept is null then raise exception 'invalid response' using errcode='22023'; end if;
  update miauboxd_private.friends_work_members m
  set state=case when p_accept then 'accepted' else 'declined' end,progress=null
  from miauboxd_private.friends_work_groups g
  where g.id=p_group and m.group_id=g.id and m.user_id=actor and g.owner_id<>actor
    and (m.state='pending' or (m.state='accepted' and not p_accept))
    and m.friendship_request=miauboxd_private.friends_work_pair(actor,g.owner_id);
  return found;
end;
$$;

create function miauboxd_private.friends_work_valid_progress(p_kind text,p_progress jsonb)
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

create function public.miauboxd_friends_work_progress(p_group uuid,p_progress jsonb)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare actor uuid := miauboxd_private.friends_work_actor();
begin
  update miauboxd_private.friends_work_members m set progress=p_progress
  from miauboxd_private.friends_work_groups g
  where g.id=p_group and m.group_id=g.id and m.user_id=actor and m.state='accepted'
    and (actor=g.owner_id or m.friendship_request=miauboxd_private.friends_work_pair(actor,g.owner_id))
    and miauboxd_private.friends_work_valid_progress(g.kind,p_progress) is true;
  return found;
end;
$$;

create function public.miauboxd_friends_work_auto_progress(p_group uuid,p_generation uuid,p_progress jsonb)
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

create function public.miauboxd_friends_work_list(p_work_key text default null)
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

revoke all on function miauboxd_private.friends_work_actor(),miauboxd_private.friends_work_pair(uuid,uuid),
  miauboxd_private.friends_work_valid_progress(text,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.miauboxd_friends_work_invite(uuid,text,text,text),
  public.miauboxd_friends_work_respond(uuid,boolean),public.miauboxd_friends_work_progress(uuid,jsonb),
  public.miauboxd_friends_work_auto_progress(uuid,uuid,jsonb),
  public.miauboxd_friends_work_list(text) from public,anon,authenticated,service_role;
grant execute on function public.miauboxd_friends_work_invite(uuid,text,text,text),
  public.miauboxd_friends_work_respond(uuid,boolean),public.miauboxd_friends_work_progress(uuid,jsonb),
  public.miauboxd_friends_work_auto_progress(uuid,uuid,jsonb),
  public.miauboxd_friends_work_list(text) to authenticated;
commit;
