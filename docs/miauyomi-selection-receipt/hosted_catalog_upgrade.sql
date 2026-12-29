-- Upgrade from the already-installed history + scoped pilot schema, not a fresh installation.
-- Candidate only. Requires the pilot to be OFF before running. No data deletion or rollout activation.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
lock table miauboxd_private.miauyomi_generation_gate in access exclusive mode;
do $preflight$
begin
 if not exists (select 1 from miauboxd_private.miauyomi_generation_gate where singleton and not enabled)
 then raise exception 'Monitor must be OFF before catalog upgrade'; end if;
 if not exists (select 1 from pg_constraint where conrelid='miauboxd_private.miauyomi_work_links'::regclass
     and conname='miauyomi_work_links_user_id_work_key_generation_key' and contype='u')
   or to_regclass('miauboxd_private.miauyomi_link_catalog') is not null
 then raise exception 'Unexpected installed schema'; end if;
end
$preflight$;

alter table miauboxd_private.miauyomi_work_links
 add column retired_at timestamptz,
 drop constraint miauyomi_work_links_user_id_work_key_generation_key;
create unique index miauyomi_work_links_active_unique
 on miauboxd_private.miauyomi_work_links (user_id, work_key, generation)
 where retired_at is null;
grant update (retired_at) on miauboxd_private.miauyomi_work_links
 to miauboxd_miauyomi_progress_writer;
grant select (retired_at) on miauboxd_private.miauyomi_work_links
 to miauboxd_miauyomi_consent_writer, miauboxd_miauyomi_projection_reader;

do $upgrade$
declare body text; anchor text; replacement text;
begin
 body := pg_get_functiondef('public.miauboxd_miauyomi_work_consent_v1(text,text,jsonb,boolean,text)'::regprocedure);
 anchor := 'where l.user_id=owner_id and l.record_id=p_record_id and l.generation=active_generation)';
 replacement := 'where l.user_id=owner_id and l.record_id=p_record_id and l.generation=active_generation and l.retired_at is null)';
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected work consent; stop'; end if;
 execute replace(body,anchor,replacement);
 body := pg_get_functiondef('public.miauboxd_miauyomi_confirm_link_v2(text,text)'::regprocedure);
 anchor := 'where l.user_id = owner_id and l.work_key = p_work_key
    and l.generation = miauboxd_private.miauyomi_edition_generation(owner_id,l.record_id);';
 replacement := 'where l.user_id = owner_id and l.work_key = p_work_key
    and l.retired_at is null
    and l.generation = miauboxd_private.miauyomi_edition_generation(owner_id,l.record_id);';
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected confirm link; stop'; end if;
 execute replace(body,anchor,replacement);
end
$upgrade$;
create function miauboxd_private.miauyomi_require_active_link(owner_id uuid, p_link_id uuid)
returns text language plpgsql stable security invoker set search_path = ''
as $fn$
declare
  link record;
  current_edition bytea;
begin
  select l.record_id, l.edition_hash, l.generation, l.match_epoch, l.progress_epoch into link
  from miauboxd_private.miauyomi_work_links l
  where l.user_id = owner_id and l.link_id = p_link_id and l.retired_at is null;
  if not found then raise sqlstate 'PT409' using message = 'Monitor link unavailable'; end if;

  select t.edition_hash into current_edition
  from miauboxd_private.miauyomi_progress_target(owner_id, link.record_id) t;
  if not found or current_edition is distinct from link.edition_hash
     or link.match_epoch is null or link.progress_epoch is null
     or link.match_epoch is distinct from (select c.epoch from miauboxd_private.miauyomi_match_consent c where c.user_id = owner_id and c.enabled)
     or link.progress_epoch is distinct from (select c.epoch from miauboxd_private.miauyomi_progress_consent c where c.user_id = owner_id and c.enabled)
     or link.generation is null
     or miauboxd_private.miauyomi_edition_generation(owner_id, link.record_id)
        is distinct from link.generation then
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;
  return link.record_id;
end
$fn$;
revoke all on function miauboxd_private.miauyomi_require_active_link(uuid,uuid)
 from public, anon, authenticated, service_role;
grant execute on function miauboxd_private.miauyomi_require_active_link(uuid,uuid)
 to miauboxd_miauyomi_progress_writer;

create or replace function public.miauboxd_miauyomi_record_chapter_v1(
  p_link_id uuid, p_chapter_key text, p_chapter_label text,
  p_chapter_number double precision default null
)
returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_record_chapter_v1');
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null or p_chapter_key is null or p_chapter_key !~ '^[0-9a-f]{64}$'
     or p_chapter_label is null or length(p_chapter_label) > 160
     or btrim(p_chapter_label) = ''
     or (p_chapter_number is not null and not
         (p_chapter_number >= 0 and p_chapter_number < 'Infinity'::double precision))
     then raise invalid_parameter_value; end if;

  perform miauboxd_private.miauyomi_require_active_link(owner_id, p_link_id);

  insert into miauboxd_private.miauyomi_chapter_reads(user_id, link_id, chapter_key, chapter_label, chapter_number)
  values (owner_id, p_link_id, p_chapter_key, p_chapter_label, p_chapter_number)
  on conflict do nothing;
  return true;
end
$fn$;

grant usage,create on schema public to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_record_chapter_v1(uuid,text,text,double precision)
 owner to miauboxd_miauyomi_progress_writer;
revoke create on schema public from miauboxd_miauyomi_progress_writer;
revoke all on function public.miauboxd_miauyomi_record_chapter_v1(uuid,text,text,double precision)
 from public,anon,service_role;
grant execute on function public.miauboxd_miauyomi_record_chapter_v1(uuid,text,text,double precision)
 to authenticated;

-- Per-link chapter catalog. Imported read state carries no fabricated date and
-- stays separate from real completion receipts in miauyomi_chapter_reads.
create table miauboxd_private.miauyomi_link_catalog (
  user_id uuid not null,
  link_id uuid not null,
  catalog_revision bigint not null default 0 check (catalog_revision >= 0),
  total_chapters integer not null check (total_chapters between 0 and 50000),
  manifest_digest text not null check (manifest_digest ~ '^[0-9a-f]{64}$'),
  updated_at timestamptz not null default clock_timestamp(),
  primary key (user_id, link_id),
  foreign key (user_id, link_id)
    references miauboxd_private.miauyomi_work_links(user_id, link_id) on delete cascade
);
create table miauboxd_private.miauyomi_catalog_chapters (
  user_id uuid not null,
  link_id uuid not null,
  catalog_revision bigint not null check (catalog_revision > 0),
  position integer not null check (position >= 0 and position < 50000),
  chapter_key text not null check (chapter_key ~ '^[0-9a-f]{64}$'),
  chapter_label text not null check (length(chapter_label) between 1 and 160 and btrim(chapter_label) <> ''),
  chapter_number double precision check (
    chapter_number is null or (chapter_number >= 0 and chapter_number <= 1000000000 and chapter_number < 'Infinity'::double precision)
  ),
  imported_read boolean not null default false,
  primary key (user_id, link_id, catalog_revision, position),
  unique (user_id, link_id, catalog_revision, chapter_key),
  foreign key (user_id, link_id)
    references miauboxd_private.miauyomi_link_catalog(user_id, link_id) on delete cascade
);
create table miauboxd_private.miauyomi_catalog_batches (
  user_id uuid not null,
  link_id uuid not null,
  batch_id uuid not null,
  expected_revision bigint not null check (expected_revision >= 0),
  total_chapters integer not null check (total_chapters between 0 and 50000),
  page_count integer not null check (page_count between 0 and 500),
  manifest_digest text not null check (manifest_digest ~ '^[0-9a-f]{64}$'),
  client_id text not null,
  session_id text not null,
  created_at timestamptz not null default clock_timestamp(),
  finalized_revision bigint,
  primary key (user_id, link_id, batch_id),
  foreign key (user_id, link_id)
    references miauboxd_private.miauyomi_work_links(user_id, link_id) on delete cascade
);
create table miauboxd_private.miauyomi_catalog_batch_pages (
  user_id uuid not null,
  link_id uuid not null,
  batch_id uuid not null,
  page_index integer not null check (page_index >= 0 and page_index < 500),
  item_count integer not null check (item_count between 1 and 100),
  page_digest text not null check (page_digest ~ '^[0-9a-f]{64}$'),
  items jsonb not null,
  primary key (user_id, link_id, batch_id, page_index),
  foreign key (user_id, link_id, batch_id)
    references miauboxd_private.miauyomi_catalog_batches(user_id, link_id, batch_id) on delete cascade
);

alter table miauboxd_private.miauyomi_link_catalog enable row level security;
alter table miauboxd_private.miauyomi_catalog_chapters enable row level security;
alter table miauboxd_private.miauyomi_catalog_batches enable row level security;
alter table miauboxd_private.miauyomi_catalog_batch_pages enable row level security;
revoke all on miauboxd_private.miauyomi_link_catalog,
  miauboxd_private.miauyomi_catalog_chapters,
  miauboxd_private.miauyomi_catalog_batches,
  miauboxd_private.miauyomi_catalog_batch_pages
  from public, anon, authenticated, service_role;

grant select, insert, update, delete on miauboxd_private.miauyomi_link_catalog,
  miauboxd_private.miauyomi_catalog_chapters,
  miauboxd_private.miauyomi_catalog_batches,
  miauboxd_private.miauyomi_catalog_batch_pages
  to miauboxd_miauyomi_progress_writer;
create policy catalog_writer_link on miauboxd_private.miauyomi_link_catalog
  for all to miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));
create policy catalog_writer_chapters on miauboxd_private.miauyomi_catalog_chapters
  for all to miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));
create policy catalog_writer_batches on miauboxd_private.miauyomi_catalog_batches
  for all to miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));
create policy catalog_writer_batch_pages on miauboxd_private.miauyomi_catalog_batch_pages
  for all to miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));

-- The reader role can never see staged batches or pages before finalize.
grant select on miauboxd_private.miauyomi_link_catalog,
  miauboxd_private.miauyomi_catalog_chapters
  to miauboxd_miauyomi_projection_reader;
create policy catalog_reader_link on miauboxd_private.miauyomi_link_catalog
  for select to miauboxd_miauyomi_projection_reader
  using (user_id = (select miauboxd_private.monitor_uid()));
create policy catalog_reader_chapters on miauboxd_private.miauyomi_catalog_chapters
  for select to miauboxd_miauyomi_projection_reader
  using (user_id = (select miauboxd_private.monitor_uid()));

-- Retire a link under owner + session without requiring the Miauboxd work to
-- still exist. Replaying retirement on an old UUID never affects a newer link.
create function public.miauboxd_miauyomi_retire_link_v1(p_link_id uuid)
returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_retire_link_v1');
begin
  if p_link_id is null then raise invalid_parameter_value; end if;
  update miauboxd_private.miauyomi_work_links l
  set retired_at = coalesce(l.retired_at, clock_timestamp())
  where l.user_id = owner_id and l.link_id = p_link_id;
  if not found then
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;
  delete from miauboxd_private.miauyomi_catalog_batches b
  where b.user_id = owner_id and b.link_id = p_link_id and b.finalized_revision is null;
  return true;
end
$fn$;

create function public.miauboxd_miauyomi_catalog_state_v1(p_link_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_catalog_state_v1');
  cat record;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null then raise invalid_parameter_value; end if;
  perform miauboxd_private.miauyomi_require_active_link(owner_id, p_link_id);
  select c.catalog_revision, c.total_chapters, c.manifest_digest into cat
  from miauboxd_private.miauyomi_link_catalog c
  where c.user_id = owner_id and c.link_id = p_link_id;
  if not found then
    return jsonb_build_object('catalog_revision', 0, 'total_chapters', 0, 'manifest_digest', null);
  end if;
  return jsonb_build_object(
    'catalog_revision', cat.catalog_revision,
    'total_chapters', cat.total_chapters,
    'manifest_digest', cat.manifest_digest
  );
end
$fn$;

create function public.miauboxd_miauyomi_catalog_begin_v1(
  p_link_id uuid, p_batch_id uuid, p_expected_revision bigint,
  p_total_chapters integer, p_page_count integer, p_manifest_digest text
) returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_catalog_begin_v1');
  jwt_client text := miauboxd_private.monitor_jwt()->>'client_id';
  jwt_session text := miauboxd_private.monitor_jwt()->>'session_id';
  current_rev bigint := 0;
  existing record;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null or p_batch_id is null or jwt_client is null or jwt_session is null
     or p_expected_revision is null or p_expected_revision < 0
     or p_total_chapters is null or p_total_chapters not between 0 and 50000
     or p_page_count is null or p_page_count not between 0 and 500
     or p_manifest_digest is null or p_manifest_digest !~ '^[0-9a-f]{64}$'
     or (p_total_chapters = 0 and p_page_count <> 0)
     or (p_total_chapters > 0 and (p_page_count < 1 or p_page_count * 100 < p_total_chapters or (p_page_count - 1) * 100 >= p_total_chapters))
  then raise invalid_parameter_value; end if;

  perform miauboxd_private.miauyomi_require_active_link(owner_id, p_link_id);

  select coalesce(c.catalog_revision, 0) into current_rev
  from miauboxd_private.miauyomi_link_catalog c
  where c.user_id = owner_id and c.link_id = p_link_id;
  if not found then current_rev := 0; end if;

  select b.* into existing
  from miauboxd_private.miauyomi_catalog_batches b
  where b.user_id = owner_id and b.link_id = p_link_id and b.batch_id = p_batch_id;
  if found then
    if existing.expected_revision = p_expected_revision
       and existing.total_chapters = p_total_chapters
       and existing.page_count = p_page_count
       and existing.manifest_digest = p_manifest_digest
       and existing.client_id = jwt_client
       and existing.session_id = jwt_session then
      return jsonb_build_object(
        'batch_id', p_batch_id,
        'current_revision', current_rev,
        'finalized_revision', existing.finalized_revision
      );
    end if;
    raise sqlstate 'PT409' using message = 'Monitor catalog conflict';
  end if;

  if p_expected_revision <> current_rev then
    raise sqlstate 'PT409' using message = 'Monitor catalog revision conflict';
  end if;

  delete from miauboxd_private.miauyomi_catalog_batches b
  where b.user_id = owner_id and b.link_id = p_link_id and b.finalized_revision is null;

  insert into miauboxd_private.miauyomi_catalog_batches(
    user_id, link_id, batch_id, expected_revision, total_chapters,
    page_count, manifest_digest, client_id, session_id)
  values (
    owner_id, p_link_id, p_batch_id, p_expected_revision, p_total_chapters,
    p_page_count, p_manifest_digest, jwt_client, jwt_session);

  return jsonb_build_object(
    'batch_id', p_batch_id,
    'current_revision', current_rev,
    'finalized_revision', null
  );
end
$fn$;

create function public.miauboxd_miauyomi_catalog_page_v1(
  p_link_id uuid, p_batch_id uuid, p_page_index integer, p_items jsonb
) returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_catalog_page_v1');
  jwt_client text := miauboxd_private.monitor_jwt()->>'client_id';
  jwt_session text := miauboxd_private.monitor_jwt()->>'session_id';
  batch record;
  existing_digest text;
  item jsonb;
  idx integer := 0;
  item_count integer;
  expected_pos integer;
  pos integer;
  ckey text;
  clabel text;
  cnum double precision;
  cread boolean;
  key_name text;
  seen_keys text[] := array[]::text[];
  normalized jsonb := '[]'::jsonb;
  computed_page_digest text;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null or p_batch_id is null or p_page_index is null
     or jsonb_typeof(p_items) is distinct from 'array'
     or octet_length(p_items::text) > 65536 then
    raise invalid_parameter_value;
  end if;
  item_count := jsonb_array_length(p_items);
  if item_count not between 1 and 100 then raise invalid_parameter_value; end if;

  perform miauboxd_private.miauyomi_require_active_link(owner_id, p_link_id);

  select b.* into batch
  from miauboxd_private.miauyomi_catalog_batches b
  where b.user_id = owner_id and b.link_id = p_link_id and b.batch_id = p_batch_id;
  if not found or batch.finalized_revision is not null
     or batch.client_id is distinct from jwt_client
     or batch.session_id is distinct from jwt_session then
    raise sqlstate 'PT409' using message = 'Monitor catalog conflict';
  end if;

  if p_page_index < 0 or p_page_index >= batch.page_count then
    raise invalid_parameter_value;
  end if;
  if (p_page_index < batch.page_count - 1 and item_count <> 100)
     or (p_page_index = batch.page_count - 1 and p_page_index * 100 + item_count <> batch.total_chapters) then
    raise invalid_parameter_value;
  end if;

  for item in select value from jsonb_array_elements(p_items)
  loop
    if jsonb_typeof(item) is distinct from 'object' then raise invalid_parameter_value; end if;
    for key_name in select jsonb_object_keys(item)
    loop
      if key_name not in ('position','chapter_key','chapter_label','chapter_number','is_read') then
        raise invalid_parameter_value;
      end if;
    end loop;
    if not (item ?& array['position','chapter_key','chapter_label','is_read'])
       or jsonb_typeof(item->'position') is distinct from 'number'
       or jsonb_typeof(item->'chapter_key') is distinct from 'string'
       or jsonb_typeof(item->'chapter_label') is distinct from 'string'
       or jsonb_typeof(item->'is_read') is distinct from 'boolean' then
      raise invalid_parameter_value;
    end if;
    if (item->>'position') !~ '^[0-9]+$' then raise invalid_parameter_value; end if;
    pos := (item->>'position')::integer;
    expected_pos := p_page_index * 100 + idx;
    if pos <> expected_pos or pos >= batch.total_chapters then raise invalid_parameter_value; end if;
    ckey := item->>'chapter_key';
    if ckey !~ '^[0-9a-f]{64}$' or ckey = any(seen_keys) then raise invalid_parameter_value; end if;
    seen_keys := array_append(seen_keys, ckey);
    clabel := item->>'chapter_label';
    if length(clabel) not between 1 and 160 or btrim(clabel) = '' or clabel ~ '[[:cntrl:]]' then
      raise invalid_parameter_value;
    end if;
    cread := (item->'is_read')::boolean;
    if not (item ? 'chapter_number') or jsonb_typeof(item->'chapter_number') = 'null' then
      cnum := null;
    elsif jsonb_typeof(item->'chapter_number') = 'number' then
      cnum := (item->>'chapter_number')::double precision;
      if not (cnum >= 0 and cnum <= 1000000000 and cnum < 'Infinity'::double precision) then
        raise invalid_parameter_value;
      end if;
    else
      raise invalid_parameter_value;
    end if;
    normalized := normalized || jsonb_build_array(jsonb_build_object(
      'position', pos,
      'chapter_key', ckey,
      'chapter_label', clabel,
      'chapter_number', cnum,
      'is_read', cread
    ));
    idx := idx + 1;
  end loop;

  computed_page_digest := encode(sha256(convert_to(normalized::text, 'UTF8')), 'hex');
  select p.page_digest into existing_digest
  from miauboxd_private.miauyomi_catalog_batch_pages p
  where p.user_id = owner_id and p.link_id = p_link_id
    and p.batch_id = p_batch_id and p.page_index = p_page_index;
  if found then
    if existing_digest = computed_page_digest then return true; end if;
    raise sqlstate 'PT409' using message = 'Monitor catalog page conflict';
  end if;

  insert into miauboxd_private.miauyomi_catalog_batch_pages(
    user_id, link_id, batch_id, page_index, item_count, page_digest, items)
  values (
    owner_id, p_link_id, p_batch_id, p_page_index, item_count, computed_page_digest, normalized);
  return true;
end
$fn$;

create function public.miauboxd_miauyomi_catalog_finalize_v1(p_link_id uuid, p_batch_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_catalog_finalize_v1');
  jwt_client text := miauboxd_private.monitor_jwt()->>'client_id';
  jwt_session text := miauboxd_private.monitor_jwt()->>'session_id';
  batch record;
  current_rev bigint := 0;
  received_pages integer;
  row_count integer;
  distinct_keys integer;
  distinct_positions integer;
  min_pos integer;
  max_pos integer;
  computed_digest text;
  next_rev bigint;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null or p_batch_id is null then raise invalid_parameter_value; end if;
  perform miauboxd_private.miauyomi_require_active_link(owner_id, p_link_id);

  select b.* into batch
  from miauboxd_private.miauyomi_catalog_batches b
  where b.user_id = owner_id and b.link_id = p_link_id and b.batch_id = p_batch_id;
  if not found
     or batch.client_id is distinct from jwt_client
     or batch.session_id is distinct from jwt_session then
    raise sqlstate 'PT409' using message = 'Monitor catalog conflict';
  end if;

  if batch.finalized_revision is not null then
    return jsonb_build_object(
      'catalog_revision', batch.finalized_revision,
      'total_chapters', batch.total_chapters
    );
  end if;

  select coalesce(c.catalog_revision, 0) into current_rev
  from miauboxd_private.miauyomi_link_catalog c
  where c.user_id = owner_id and c.link_id = p_link_id;
  if not found then current_rev := 0; end if;
  if current_rev <> batch.expected_revision then
    raise sqlstate 'PT409' using message = 'Monitor catalog revision conflict';
  end if;

  select count(*) into received_pages
  from miauboxd_private.miauyomi_catalog_batch_pages p
  where p.user_id = owner_id and p.link_id = p_link_id and p.batch_id = p_batch_id;
  if received_pages <> batch.page_count then
    raise sqlstate 'PT409' using message = 'Monitor catalog incomplete';
  end if;

  with staged as (
    select
      (item->>'position')::integer as position,
      item->>'chapter_key' as chapter_key,
      item->>'chapter_label' as chapter_label,
      case when jsonb_typeof(item->'chapter_number') = 'number'
           then (item->>'chapter_number')::double precision end as chapter_number,
      (item->'is_read')::boolean as imported_read
    from miauboxd_private.miauyomi_catalog_batch_pages p
    cross join lateral jsonb_array_elements(p.items) item
    where p.user_id = owner_id and p.link_id = p_link_id and p.batch_id = p_batch_id
  ), lines as (
    select
      position,
      chapter_key,
      position::text || '|' || chapter_key || '|'
        || case when imported_read then '1' else '0' end || '|'
        || case when chapter_number is null then '' else round(chapter_number::numeric * 1000)::bigint::text end || '|'
        || encode(sha256(convert_to(chapter_label, 'UTF8')), 'hex') as digest_line
    from staged
  )
  select
    count(*),
    count(distinct chapter_key),
    count(distinct position),
    min(position),
    max(position),
    encode(sha256(convert_to(coalesce(string_agg(digest_line, E'\n' order by position), ''), 'UTF8')), 'hex')
  into row_count, distinct_keys, distinct_positions, min_pos, max_pos, computed_digest
  from lines;

  if row_count <> batch.total_chapters
     or distinct_keys <> batch.total_chapters
     or distinct_positions <> batch.total_chapters
     or (batch.total_chapters > 0 and (min_pos <> 0 or max_pos <> batch.total_chapters - 1))
     or computed_digest is distinct from batch.manifest_digest then
    raise sqlstate 'PT409' using message = 'Monitor catalog digest mismatch';
  end if;

  next_rev := current_rev + 1;
  insert into miauboxd_private.miauyomi_link_catalog(
    user_id, link_id, catalog_revision, total_chapters, manifest_digest, updated_at)
  values (owner_id, p_link_id, next_rev, batch.total_chapters, batch.manifest_digest, clock_timestamp())
  on conflict (user_id, link_id) do update
  set catalog_revision = excluded.catalog_revision,
      total_chapters = excluded.total_chapters,
      manifest_digest = excluded.manifest_digest,
      updated_at = excluded.updated_at;

  insert into miauboxd_private.miauyomi_catalog_chapters(
    user_id, link_id, catalog_revision, position, chapter_key, chapter_label, chapter_number, imported_read)
  select
    owner_id,
    p_link_id,
    next_rev,
    (item->>'position')::integer,
    item->>'chapter_key',
    item->>'chapter_label',
    case when jsonb_typeof(item->'chapter_number') = 'number'
         then (item->>'chapter_number')::double precision end,
    (item->'is_read')::boolean
  from miauboxd_private.miauyomi_catalog_batch_pages p
  cross join lateral jsonb_array_elements(p.items) item
  where p.user_id = owner_id and p.link_id = p_link_id and p.batch_id = p_batch_id
  order by (item->>'position')::integer;

  delete from miauboxd_private.miauyomi_catalog_chapters c
  where c.user_id = owner_id and c.link_id = p_link_id and c.catalog_revision < next_rev;

  update miauboxd_private.miauyomi_catalog_batches b
  set finalized_revision = next_rev
  where b.user_id = owner_id and b.link_id = p_link_id and b.batch_id = p_batch_id;

  delete from miauboxd_private.miauyomi_catalog_batch_pages p
  where p.user_id = owner_id and p.link_id = p_link_id and p.batch_id = p_batch_id;

  return jsonb_build_object('catalog_revision', next_rev, 'total_chapters', batch.total_chapters);
end
$fn$;

grant usage,create on schema public to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_retire_link_v1(uuid)
 owner to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_catalog_state_v1(uuid)
 owner to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_catalog_begin_v1(uuid,uuid,bigint,integer,integer,text)
 owner to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_catalog_page_v1(uuid,uuid,integer,jsonb)
 owner to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_catalog_finalize_v1(uuid,uuid)
 owner to miauboxd_miauyomi_progress_writer;
revoke create on schema public from miauboxd_miauyomi_progress_writer;
revoke all on function public.miauboxd_miauyomi_retire_link_v1(uuid),
 public.miauboxd_miauyomi_catalog_state_v1(uuid),
 public.miauboxd_miauyomi_catalog_begin_v1(uuid,uuid,bigint,integer,integer,text),
 public.miauboxd_miauyomi_catalog_page_v1(uuid,uuid,integer,jsonb),
 public.miauboxd_miauyomi_catalog_finalize_v1(uuid,uuid)
 from public,anon,service_role;
grant execute on function public.miauboxd_miauyomi_retire_link_v1(uuid),
 public.miauboxd_miauyomi_catalog_state_v1(uuid),
 public.miauboxd_miauyomi_catalog_begin_v1(uuid,uuid,bigint,integer,integer,text),
 public.miauboxd_miauyomi_catalog_page_v1(uuid,uuid,integer,jsonb),
 public.miauboxd_miauyomi_catalog_finalize_v1(uuid,uuid)
 to authenticated;

grant select (chapter_key, chapter_label, chapter_number, recorded_at)
 on miauboxd_private.miauyomi_chapter_reads to miauboxd_miauyomi_projection_reader;

-- The existing endpoint's eligible-link and count bounds are unchanged.
create or replace function public.miauboxd_miauyomi_read_link_v1(p_link_id uuid)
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
    where l.user_id = owner_id and l.link_id = p_link_id and l.retired_at is null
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
    'max_chapter_number', case when c.n <= 100000 then
      (select max(r.chapter_number) from miauboxd_private.miauyomi_chapter_reads r
       where r.user_id=owner_id and r.link_id=p_link_id) end,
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


create or replace function public.miauboxd_miauyomi_history_v1(p_record_id text,p_incarnation_id text,p_identity jsonb)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
 owner_id uuid := miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_miauyomi_history_v1');
 saved_generation text;
 selected_link uuid;
 result jsonb;
begin
 saved_generation := miauboxd_private.miauyomi_validate_work(owner_id,p_record_id,p_incarnation_id,p_identity);
 -- The owner can still read receipts for this saved edition after revoking
 -- consent or retiring a link. Cross-app reads and writes use active grants.
 select l.link_id into selected_link
 from miauboxd_private.miauyomi_work_links l
 where l.user_id=owner_id and l.record_id=p_record_id
   and split_part(l.generation,':',1)=saved_generation
 order by (l.retired_at is null and l.generation=miauboxd_private.miauyomi_edition_generation(owner_id,p_record_id)) desc nulls last,
          l.retired_at desc nulls first,
          l.link_id
 limit 1;
 if not found then return null; end if;

 with all_reads as materialized (
   select r.chapter_key,r.chapter_label,r.chapter_number,r.recorded_at,r.link_id
   from miauboxd_private.miauyomi_chapter_reads r
   join miauboxd_private.miauyomi_work_links l using (user_id,link_id)
   where l.user_id=owner_id and l.record_id=p_record_id
     and split_part(l.generation,':',1)=saved_generation
 ), bounded as materialized (
   select chapter_key,chapter_label,chapter_number,recorded_at from (
     select distinct on (r.chapter_key) r.chapter_key,r.chapter_label,r.chapter_number,r.recorded_at
     from all_reads r
     order by r.chapter_key,r.recorded_at desc,r.link_id
   ) latest order by recorded_at desc,chapter_key limit 101
 ), visible as (
   select * from bounded order by recorded_at desc,chapter_key limit 100
 )
 select jsonb_build_object('record_id',p_record_id,'incarnation_id',p_incarnation_id,
   'link_id',selected_link,'truncated',(select count(*) from bounded)>100,
   'progress',jsonb_build_object(
     'max_chapter_number',(select max(chapter_number) from all_reads),
     'latest_chapter_label',(select chapter_label from bounded
       order by recorded_at desc,chapter_key limit 1)),
   'chapters',coalesce(jsonb_agg(to_jsonb(v) order by recorded_at desc,chapter_key),'[]'::jsonb))
 into result from visible v;
 return result;
end
$fn$;

-- Owner-only paginated chapter drawer projection. Combines finalized catalog
-- (original order, imported read state with NULL date) with real completion
-- receipts (real recorded_at) without inventing dates or mixing revisions.
create function public.miauboxd_miauyomi_chapters_v1(
  p_record_id text, p_incarnation_id text, p_identity jsonb,
  p_expected_revision bigint default null, p_offset integer default 0, p_limit integer default 100
) returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
 owner_id uuid := miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_miauyomi_chapters_v1');
 saved_generation text;
 active_generation text;
 selected record;
 cat record;
 effective_rev bigint := 0;
 cat_updated_at timestamptz := null;
 result jsonb;
begin
 if p_offset is null or p_offset < 0 or p_limit is null or p_limit not between 1 and 100
    or (p_expected_revision is not null and p_expected_revision < 0) then
   raise invalid_parameter_value;
 end if;
 saved_generation := miauboxd_private.miauyomi_validate_work(owner_id,p_record_id,p_incarnation_id,p_identity);
 active_generation := miauboxd_private.miauyomi_edition_generation(owner_id,p_record_id);

 select l.link_id,
        (l.retired_at is null and active_generation is not null and l.generation = active_generation) as link_active
 into selected
 from miauboxd_private.miauyomi_work_links l
 left join miauboxd_private.miauyomi_link_catalog c using (user_id, link_id)
 where l.user_id = owner_id and l.record_id = p_record_id
   and split_part(l.generation,':',1) = saved_generation
 order by (l.retired_at is null and active_generation is not null and l.generation = active_generation) desc,
          (c.catalog_revision is not null) desc,
          c.updated_at desc nulls last,
          l.retired_at desc nulls first,
          l.link_id
 limit 1;
 if not found then return null; end if;

 select c.catalog_revision, c.total_chapters, c.updated_at into cat
 from miauboxd_private.miauyomi_link_catalog c
 where c.user_id = owner_id and c.link_id = selected.link_id;
 if found then
   effective_rev := cat.catalog_revision;
   cat_updated_at := cat.updated_at;
 end if;

 if p_expected_revision is not null and p_expected_revision <> effective_rev then
   raise sqlstate 'PT409' using message = 'Monitor catalog revision changed';
 end if;

 if effective_rev > 0 then
   with all_reads as materialized (
     select distinct on (r.chapter_key)
       r.chapter_key, r.chapter_label, r.chapter_number, r.recorded_at
     from miauboxd_private.miauyomi_chapter_reads r
     join miauboxd_private.miauyomi_work_links l using (user_id, link_id)
     where l.user_id = owner_id and l.record_id = p_record_id
       and split_part(l.generation,':',1) = saved_generation
     order by r.chapter_key, r.recorded_at desc, r.link_id
   ), merged as materialized (
     select
       c.position,
       c.chapter_key,
       c.chapter_label,
       coalesce(c.chapter_number, r.chapter_number) as chapter_number,
       (c.imported_read or r.chapter_key is not null) as is_read,
       case
         when r.chapter_key is not null then 'event'
         when c.imported_read then 'imported'
         else 'unread'
       end as read_source,
       r.recorded_at as recorded_at
     from miauboxd_private.miauyomi_catalog_chapters c
     left join all_reads r on r.chapter_key = c.chapter_key
     where c.user_id = owner_id and c.link_id = selected.link_id
       and c.catalog_revision = effective_rev
   ), page_rows as (
     select position, chapter_key, chapter_label, chapter_number, is_read, read_source, recorded_at
     from merged
     order by position asc
     offset p_offset limit p_limit
   ), totals as (
     select
       count(*)::integer as total_chapters,
       count(*) filter (where is_read)::integer as read_chapters,
       count(*) filter (where not is_read)::integer as unread_chapters,
       max(chapter_number) filter (where is_read) as max_chapter_number
     from merged
   ), extra as (
     select
       count(*)::integer as extra_read_count,
       max(r.chapter_number) as extra_max_number
     from all_reads r
     where not exists (select 1 from merged m where m.chapter_key = r.chapter_key)
   ), latest_event as (
     select chapter_label from all_reads order by recorded_at desc, chapter_key limit 1
   )
   select jsonb_build_object(
     'record_id', p_record_id,
     'incarnation_id', p_incarnation_id,
     'link_id', selected.link_id,
     'link_active', selected.link_active,
     'catalog_revision', effective_rev,
     'updated_at', cat_updated_at,
     'offset', p_offset,
     'has_more', (p_offset + (select count(*) from page_rows)) < t.total_chapters,
     'next_offset', case when (p_offset + (select count(*) from page_rows)) < t.total_chapters
       then p_offset + (select count(*) from page_rows) else null end,
     'progress', jsonb_build_object(
       'total_chapters', t.total_chapters,
       'read_chapters', t.read_chapters,
       'unread_chapters', t.unread_chapters,
       'max_chapter_number', greatest(t.max_chapter_number, e.extra_max_number),
       'latest_chapter_label', (select chapter_label from latest_event),
       'extra_read_count', e.extra_read_count
     ),
     'chapters', coalesce((select jsonb_agg(to_jsonb(p) order by position asc) from page_rows p), '[]'::jsonb)
   ) into result
   from totals t cross join extra e;
 else
   with all_reads as materialized (
     select distinct on (r.chapter_key)
       r.chapter_key, r.chapter_label, r.chapter_number, r.recorded_at
     from miauboxd_private.miauyomi_chapter_reads r
     join miauboxd_private.miauyomi_work_links l using (user_id, link_id)
     where l.user_id = owner_id and l.record_id = p_record_id
       and split_part(l.generation,':',1) = saved_generation
     order by r.chapter_key, r.recorded_at desc, r.link_id
   ), ordered as materialized (
     select
       (row_number() over (order by recorded_at desc, chapter_key) - 1)::integer as position,
       chapter_key, chapter_label, chapter_number,
       true as is_read, 'event'::text as read_source, recorded_at
     from all_reads
   ), page_rows as (
     select position, chapter_key, chapter_label, chapter_number, is_read, read_source, recorded_at
     from ordered
     order by position asc
     offset p_offset limit p_limit
   ), totals as (
     select count(*)::integer as total_reads, max(chapter_number) as max_chapter_number from all_reads
   )
   select jsonb_build_object(
     'record_id', p_record_id,
     'incarnation_id', p_incarnation_id,
     'link_id', selected.link_id,
     'link_active', selected.link_active,
     'catalog_revision', 0,
     'updated_at', null,
     'offset', p_offset,
     'has_more', (p_offset + (select count(*) from page_rows)) < t.total_reads,
     'next_offset', case when (p_offset + (select count(*) from page_rows)) < t.total_reads
       then p_offset + (select count(*) from page_rows) else null end,
     'progress', jsonb_build_object(
       'total_chapters', t.total_reads,
       'read_chapters', t.total_reads,
       'unread_chapters', 0,
       'max_chapter_number', t.max_chapter_number,
       'latest_chapter_label', (select chapter_label from all_reads order by recorded_at desc, chapter_key limit 1),
       'extra_read_count', 0
     ),
     'chapters', coalesce((select jsonb_agg(to_jsonb(p) order by position asc) from page_rows p), '[]'::jsonb)
   ) into result
   from totals t;
 end if;
 return result;
end
$fn$;

grant usage,create on schema public to miauboxd_miauyomi_projection_reader;
alter function public.miauboxd_miauyomi_history_v1(text,text,jsonb) owner to miauboxd_miauyomi_projection_reader;
alter function public.miauboxd_miauyomi_chapters_v1(text,text,jsonb,bigint,integer,integer) owner to miauboxd_miauyomi_projection_reader;
revoke create on schema public from miauboxd_miauyomi_projection_reader;
revoke all on function public.miauboxd_miauyomi_history_v1(text,text,jsonb),
 public.miauboxd_miauyomi_chapters_v1(text,text,jsonb,bigint,integer,integer) from public,anon,service_role;
grant execute on function public.miauboxd_miauyomi_history_v1(text,text,jsonb),
 public.miauboxd_miauyomi_chapters_v1(text,text,jsonb,bigint,integer,integer) to authenticated;
-- Extend the existing restricted pilot gate with an explicit rollout mode.
-- This migration never enables the gate; all existing consents/links are preserved.
alter table miauboxd_private.miauyomi_generation_gate
 add column rollout_enabled boolean not null default false,
 drop constraint monitor_pilot_required_when_enabled,
 add constraint monitor_scope_required_when_enabled
 check (not enabled or rollout_enabled or (pilot_owner is not null and pilot_record_id is not null)),
 add constraint monitor_rollout_exclusive
 check (not rollout_enabled or (pilot_owner is null and pilot_record_id is null));
alter policy monitor_pilot_scope on miauboxd_private.miauyomi_generation_gate
 using (rollout_enabled or pilot_owner = (select miauboxd_private.monitor_uid()));
do $gate$
declare body text; anchor text; replacement text;
begin
 body := pg_get_functiondef('miauboxd_private.miauyomi_saved_generation(uuid,text)'::regprocedure);
 anchor := 'and d.pilot_owner=owner_id and d.pilot_record_id=target_id)';
 replacement := 'and (d.rollout_enabled or (d.pilot_owner=owner_id and d.pilot_record_id=target_id)))';
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected saved generation gate'; end if;
 execute replace(body,anchor,replacement);
 body := pg_get_functiondef('public.miauboxd_miauyomi_diary_v1(jsonb)'::regprocedure);
 anchor := 'and d.enabled and d.pilot_owner=owner_id
         and d.pilot_record_id=l.record_id)';
 replacement := 'and d.enabled and (d.rollout_enabled or (d.pilot_owner=owner_id
         and d.pilot_record_id=l.record_id)))';
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then raise exception 'Unexpected Diary pilot gate'; end if;
 execute replace(body,anchor,replacement);
end
$gate$;
do $guard$
declare
 body text := pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 anchor constant text := 'if auth.jwt()->>''client_id'' is null then return; end if;';
 route constant text := $routes$
 -- MIAUBOXD_MIAUYOMI_CATALOG_UPGRADE_V1
 if route = '/rpc/miauboxd_miauyomi_chapters_v1' then
   if auth.uid() is not null and auth.jwt()->>'role'='authenticated'
      and auth.jwt()->>'client_id' is not null
      and current_setting('request.method',true)='POST'
      and miau_oauth_private.app_allowed('miauboxd') then return; end if;
   raise insufficient_privilege using message='Monitor permission denied';
 end if;
 if route in ('/rpc/miauboxd_miauyomi_retire_link_v1','/rpc/miauboxd_miauyomi_catalog_state_v1','/rpc/miauboxd_miauyomi_catalog_begin_v1','/rpc/miauboxd_miauyomi_catalog_page_v1','/rpc/miauboxd_miauyomi_catalog_finalize_v1') then
   if auth.uid() is not null and auth.jwt()->>'role'='authenticated'
      and auth.jwt()->>'client_id' is not null
      and current_setting('request.method',true)='POST'
      and miau_oauth_private.app_allowed('miauyomi') then return; end if;
   raise insufficient_privilege using message='Monitor permission denied';
 end if;
 $routes$;
begin
 if strpos(body,'MIAUBOXD_MIAUYOMI_HISTORY_CANDIDATE_V1')=0
    or strpos(body,'MIAUBOXD_MIAUYOMI_CATALOG_UPGRADE_V1')>0
    or strpos(body,'/rpc/miauboxd_miauyomi_chapters_v1')>0
    or (length(body)-length(replace(body,anchor,'')))<>length(anchor)
 then raise exception 'Unexpected OAuth guard; stop'; end if;
 execute replace(body,anchor,route||anchor);
end
$guard$;

commit;
