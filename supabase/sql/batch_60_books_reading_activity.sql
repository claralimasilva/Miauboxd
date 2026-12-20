-- Opt-in follower feed only. No new notification recipient or push event.
begin;
create or replace function miauboxd_private.reconcile_progress(progress_rows jsonb, suppress boolean)
returns void language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); row_data record; before_count integer; work_kind smallint; work_status smallint;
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
    work_key text,watched integer,total integer,episode integer,event_at timestamptz,book_update boolean)
  loop
    if not miauboxd_private.can_share_work(actor,row_data.work_key,'progress') then continue; end if;
    select w.kind,w.status into work_kind,work_status from public.miauboxd_social_works w
      where w.user_id=actor and w.work_key=row_data.work_key;
    if not found then continue; end if;
    if work_kind=4 then
      -- A book update has no page, percent or episode. The kind-4 activity
      -- marker reuses existing progress visibility/withdrawal (episode IS NOT NULL).
      if not suppress and work_status=1 and row_data.book_update is true
        and row_data.watched is null and row_data.total is null and row_data.episode is null
        and row_data.event_at between now()-interval '30 days' and now()+interval '5 minutes'
        and row_data.event_at > nullif(current_setting('miauboxd.event_after',true),'')::timestamptz
        and row_data.event_at <= nullif(current_setting('miauboxd.event_until',true),'')::timestamptz
        and miauboxd_private.can_share_work(actor,row_data.work_key,'activity') then
        insert into public.miauboxd_social_activity(user_id,work_key,happened_at,episode)
        values(actor,row_data.work_key,least(now(),row_data.event_at),100000)
        on conflict(user_id,work_key) do update
          set happened_at=excluded.happened_at,episode=excluded.episode
          where miauboxd_social_activity.happened_at < excluded.happened_at;
      end if;
      continue;
    end if;
    if work_kind not in (0,2) then continue; end if;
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
commit;
