-- Candidate only, outside migrations and offline production. Requires the
-- selection receipt candidate and its proof of edition generation.
begin;
-- PG17 role ownership transfer and later patches need the creator's member
-- options. Only the creating administrator receives SET/INHERIT.
set local createrole_self_grant = 'set,inherit';

create role miauboxd_miauyomi_projection_reader nologin noinherit nobypassrls;
grant usage on schema miau_oauth_private, miauboxd_private
  to miauboxd_miauyomi_projection_reader;
grant execute on function miauboxd_private.monitor_uid(), miauboxd_private.monitor_jwt(), miau_oauth_private.app_allowed(text),
  miauboxd_private.lock_miauyomi_progress(text,text),
  miauboxd_private.require_miauyomi_progress(uuid),
  miauboxd_private.miauyomi_progress_target(uuid,text),
  miauboxd_private.miauyomi_edition_generation(uuid,text)
  to miauboxd_miauyomi_projection_reader;

grant select (user_id, app_id, entries) on miauboxd_private.backup_books
  to miauboxd_miauyomi_projection_reader;
grant select (user_id, enabled, epoch) on miauboxd_private.miauyomi_match_consent,
  miauboxd_private.miauyomi_progress_consent to miauboxd_miauyomi_projection_reader;
grant select (user_id, link_id, record_id, edition_hash, generation, match_epoch, progress_epoch)
  on miauboxd_private.miauyomi_work_links to miauboxd_miauyomi_projection_reader;
grant select (user_id, link_id) on miauboxd_private.miauyomi_chapter_reads
  to miauboxd_miauyomi_projection_reader;

create policy miauyomi_projection_books on miauboxd_private.backup_books
  for select to miauboxd_miauyomi_projection_reader
  using (user_id = (select miauboxd_private.monitor_uid()) and app_id = 'miauboxd');
create policy miauyomi_projection_match_consent on miauboxd_private.miauyomi_match_consent
  for select to miauboxd_miauyomi_projection_reader using (user_id = (select miauboxd_private.monitor_uid()));
create policy miauyomi_projection_progress_consent on miauboxd_private.miauyomi_progress_consent
  for select to miauboxd_miauyomi_projection_reader using (user_id = (select miauboxd_private.monitor_uid()));
create policy miauyomi_projection_links on miauboxd_private.miauyomi_work_links
  for select to miauboxd_miauyomi_projection_reader using (user_id = (select miauboxd_private.monitor_uid()));
create policy miauyomi_projection_reads on miauboxd_private.miauyomi_chapter_reads
  for select to miauboxd_miauyomi_projection_reader using (user_id = (select miauboxd_private.monitor_uid()));

-- No search, list, pagination, raw sidecar, labels or account identifiers.
-- The one opaque link ID must already be confirmed. Return only one object.
create function public.miauboxd_miauyomi_read_link_v1(p_link_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_read_link_v1');
  projected jsonb;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null then raise invalid_parameter_value; end if;

  -- One post-lock SQL snapshot for the edition, generation, consent and
  -- selected data. The real writer's generation remains unproven (NULL).
  with eligible as materialized (
    select l.record_id, t.selection
    from miauboxd_private.miauyomi_work_links l
    join miauboxd_private.miauyomi_match_consent m on m.user_id = l.user_id
    join miauboxd_private.miauyomi_progress_consent p on p.user_id = l.user_id
    cross join lateral miauboxd_private.miauyomi_progress_target(owner_id, l.record_id) t
    where l.user_id = owner_id and l.link_id = p_link_id
      and m.enabled and p.enabled and l.match_epoch = m.epoch and l.progress_epoch = p.epoch
      and l.edition_hash = t.edition_hash and l.generation is not null
      and l.generation = miauboxd_private.miauyomi_edition_generation(owner_id, l.record_id)
      and miau_oauth_private.app_allowed('miauyomi')
  ), selected as materialized (
    select e.selection, item->'entry' as entry
    from eligible e
    join miauboxd_private.backup_books b on b.user_id = owner_id and b.app_id = 'miauboxd'
    cross join lateral jsonb_array_elements(case
      when octet_length(b.entries::text) <= 11534336 and jsonb_array_length(b.entries) <= 20000
      then b.entries else '[]'::jsonb end) item
    where item->'entry'->>'id' = e.record_id
    limit 2
  ), counts as (
    select count(r.link_id) as n from (
      select link_id from miauboxd_private.miauyomi_chapter_reads
      where user_id = owner_id and link_id = p_link_id
        and exists (select 1 from selected) limit 100001
    ) r
  )
  select jsonb_build_object(
    'title', s.selection->>'title',
    'status', case when jsonb_typeof(s.entry->'status') = 'string'
      and s.entry->>'status' in ('planned','active','completed','paused','dropped')
      then s.entry->>'status' end,
    'rating_5', case when jsonb_typeof(s.entry->'rating') = 'number' then
      case when (s.entry->>'rating')::numeric > 0 and (s.entry->>'rating')::numeric <= 5
      then s.entry->'rating' end end,
    'linked_chapter_reads', case when c.n <= 100000 then c.n end,
    'total_chapters', null::bigint, 'started_at', null::text, 'completed_at', null::text
  ) into projected
  from selected s cross join counts c
  where (select count(*) from selected) = 1;
  if not found or projected is null then
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;
  return projected;
end
$fn$;

grant usage, create on schema public to miauboxd_miauyomi_projection_reader;
alter function public.miauboxd_miauyomi_read_link_v1(uuid)
  owner to miauboxd_miauyomi_projection_reader;
revoke create on schema public from miauboxd_miauyomi_projection_reader;
revoke all on function public.miauboxd_miauyomi_read_link_v1(uuid) from public, anon, service_role;
grant execute on function public.miauboxd_miauyomi_read_link_v1(uuid) to authenticated;

-- Same guarded route extension pattern as #240. Disposable fixtures only.
do $guard$
declare
  body text := pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
  anchor constant text := 'if auth.jwt()->>''client_id'' is null then return; end if;';
  routes constant text := $routes$
  -- MIAUBOXD_MIAUYOMI_LINK_PROJECTION_CANDIDATE_V1
  if route = '/rpc/miauboxd_miauyomi_read_link_v1' then
    if auth.uid() is not null and auth.jwt()->>'role' = 'authenticated'
       and auth.jwt()->>'client_id' is not null
       and current_setting('request.method', true) = 'POST'
       and miau_oauth_private.app_allowed('miauyomi') then
      return;
    end if;
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
$routes$;
begin
  if strpos(body, 'MIAUBOXD_MIAUYOMI_LINK_PROJECTION_CANDIDATE_V1') > 0
     or (length(body) - length(replace(body, anchor, ''))) <> length(anchor) then
    raise exception 'Unexpected OAuth guard; review manually';
  end if;
  execute replace(body, anchor, routes || anchor);
end
$guard$;
commit;
