-- Let the owner send a Juntos invitation again when it was lost or declined.
-- Run after batches 62, 65 and 69. Same function and route: no OAuth change.
-- Accepted members are never touched, and the answer never tells the owner
-- whether the invitation is unanswered or was declined.
begin;
alter table miauboxd_private.friends_work_members
  add column if not exists resends smallint not null default 0;

create or replace function public.miauboxd_friends_work_invite(p_other uuid,p_work_key text,p_kind text,p_title text)
returns uuid language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := miauboxd_private.friends_work_actor();
  pair uuid;
  chosen miauboxd_private.friends_work_groups%rowtype;
  previous miauboxd_private.friends_work_members%rowtype;
  day_ago timestamptz := pg_catalog.clock_timestamp()-interval '24 hours';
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
  select * into previous from miauboxd_private.friends_work_members m
    where m.group_id=chosen.id and m.user_id=p_other and m.friendship_request=pair for update;
  -- Joined already, or a repeated request: nothing new to send.
  if previous.state='accepted' or previous.invited_at>pg_catalog.clock_timestamp()-interval '5 minutes' then
    return chosen.id;
  end if;
  if previous.invited_at>day_ago then
    -- Already counted in the daily limit below; bound the insistence instead.
    if previous.resends>=3 then raise exception 'invitation limit' using errcode='54000'; end if;
  elsif (select count(*) from miauboxd_private.friends_work_members m
      join miauboxd_private.friends_work_groups g on g.id=m.group_id
      where g.owner_id=actor and m.user_id<>actor and m.invited_at>day_ago)>=20 then
    raise exception 'invitation limit' using errcode='54000';
  end if;
  if previous.group_id is not null then
    update miauboxd_private.friends_work_members m
      set state='pending',progress=null,invited_at=pg_catalog.clock_timestamp(),
        resends=case when previous.invited_at>day_ago then previous.resends+1 else 0 end
      where m.group_id=chosen.id and m.user_id=p_other;
    return chosen.id;
  end if;
  if (select count(*) from miauboxd_private.friends_work_members m where m.group_id=chosen.id)>=25 then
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
          invited_at=excluded.invited_at,resends=0
      where friends_work_members.friendship_request is distinct from excluded.friendship_request;
  return chosen.id;
end;
$$;
revoke all on function public.miauboxd_friends_work_invite(uuid,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.miauboxd_friends_work_invite(uuid,text,text,text) to authenticated;
commit;
