-- Batch 51.3f: recover the latest offline episode per work without extra storage.
begin;
create or replace function miauboxd_private.sync_library_latest(
  expected uuid, request_id uuid, modified_at timestamptz,
  works jsonb, progress_rows jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); previous miauboxd_private.library_revision%rowtype;
  result jsonb;
begin
  if actor is null or expected is null or request_id is null
     or modified_at is null or modified_at<'1970-01-01T00:00:00Z'::timestamptz
     or modified_at>now()+interval '5 minutes'
     or request_id='00000000-0000-0000-0000-000000000000'::uuid
     or request_id=expected then
    raise exception 'Invalid modification time or request' using errcode='22023';
  end if;
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  select * into previous from miauboxd_private.library_revision where user_id=actor;
  if found then
    if previous.source_revision=request_id then
      return jsonb_build_object('applied',true,'revision',request_id,
        'modified_at',previous.source_modified_at);
    end if;
    -- Equal unknown timestamps keep the published version. A device that
    -- already owns the winning revision may refresh privacy projections.
    if modified_at<previous.source_modified_at or
      (modified_at=previous.source_modified_at and expected<>previous.source_revision) then
      return jsonb_build_object('applied',false,'revision',previous.source_revision,
        'modified_at',previous.source_modified_at);
    end if;
  end if;
  -- Only new events since the last accepted local modification qualify.
  -- Initial publication and privacy changes never replay old history.
  perform set_config('miauboxd.event_after',
    case when previous.revision is not null and previous.revision=previous.source_revision
      then previous.source_modified_at::text else '' end,true);
  perform set_config('miauboxd.event_until',modified_at::text,true);
  result:=miauboxd_private.sync_library_revision(
    miauboxd_private.current_library_revision(),request_id,works,progress_rows);
  if (result->>'applied')::boolean is distinct from true then
    raise exception 'Unexpected revision conflict' using errcode='40001';
  end if;
  update miauboxd_private.library_revision set source_modified_at=modified_at,
    source_revision=request_id where user_id=actor;
  return jsonb_build_object('applied',true,'revision',request_id,'modified_at',modified_at);
end;
$fn$;

create or replace function miauboxd_private.reconcile_progress(progress_rows jsonb, suppress boolean)
returns void language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); row_data record; before_count integer;
begin
  if actor is null then raise exception 'Invalid actor' using errcode='42501'; end if;
  if not exists(select 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library and p.share_progress) then return; end if;
  if jsonb_typeof(progress_rows) is distinct from 'array'
     or jsonb_array_length(progress_rows)>5000
     or octet_length(progress_rows::text)>1000000 then
    raise exception 'Invalid progress' using errcode='22023';
  end if;
  delete from public.miauboxd_social_progress p where p.user_id=actor
    and not exists(select 1 from jsonb_array_elements(progress_rows) x where x->>'work_key'=p.work_key);
  for row_data in select * from jsonb_to_recordset(progress_rows) as x(
    work_key text,watched integer,total integer,episode integer,event_at timestamptz)
  loop
    if not miauboxd_private.can_share_work(actor,row_data.work_key,'progress')
      or not exists(select 1 from public.miauboxd_social_works w where w.user_id=actor
        and w.work_key=row_data.work_key and w.kind in (0,2)) then continue; end if;
    select p.watched into before_count from public.miauboxd_social_progress p
      where p.user_id=actor and p.work_key=row_data.work_key;
    if before_count is not null and row_data.watched < before_count then
      delete from public.miauboxd_social_activity a where a.user_id=actor
        and a.work_key=row_data.work_key and a.episode is not null;
    end if;
    if not suppress and before_count is not null and row_data.watched>before_count
      and row_data.episode between 1 and 100000
      and row_data.event_at between now()-interval '30 days' and now()+interval '5 minutes'
      and row_data.event_at > nullif(current_setting('miauboxd.event_after',true),'')::timestamptz
      and row_data.event_at <= nullif(current_setting('miauboxd.event_until',true),'')::timestamptz
      and miauboxd_private.can_share_work(actor,row_data.work_key,'activity') then
      insert into public.miauboxd_social_activity(user_id,work_key,happened_at,episode)
      values(actor,row_data.work_key,least(now(),row_data.event_at),row_data.episode)
      on conflict(user_id,work_key) do update set happened_at=excluded.happened_at,episode=excluded.episode;
    end if;
    insert into public.miauboxd_social_progress(user_id,work_key,watched,total)
      values(actor,row_data.work_key,row_data.watched,row_data.total)
      on conflict(user_id,work_key) do update set watched=excluded.watched,total=excluded.total
      where (miauboxd_social_progress.watched,miauboxd_social_progress.total)
        is distinct from (excluded.watched,excluded.total);
  end loop;
end;
$fn$;

create or replace function miauboxd_private.record_status_change()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then
    raise exception 'Invalid actor' using errcode='42501';
  end if;
  if old.status is distinct from new.status
    and current_setting('miauboxd.suppress_events',true) is distinct from 'yes'
    and nullif(current_setting('miauboxd.event_after',true),'') is not null
    and nullif(current_setting('miauboxd.event_until',true),'')::timestamptz > nullif(current_setting('miauboxd.event_after',true),'')::timestamptz
    and nullif(current_setting('miauboxd.event_until',true),'')::timestamptz > now()-interval '30 days'
    and miauboxd_private.can_share_work(new.user_id,new.work_key,'activity') then
    insert into public.miauboxd_social_activity(user_id,work_key,happened_at)
      values(new.user_id,new.work_key,least(now(),nullif(current_setting('miauboxd.event_until',true),'')::timestamptz))
      on conflict(user_id,work_key) do update set happened_at=excluded.happened_at,episode=null;
  end if;
  return new;
end;
$fn$;


commit;
