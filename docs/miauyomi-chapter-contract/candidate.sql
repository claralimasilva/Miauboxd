-- Candidate only. Apply to the disposable fixture, outside the migration chain.
begin;
-- PG17 role ownership transfer and later patches need the creator's member
-- options. Only the creating administrator receives SET/INHERIT.
set local createrole_self_grant = 'set,inherit';

create role miauboxd_miauyomi_progress_writer nologin noinherit nobypassrls;
create role miauboxd_miauyomi_consent_writer nologin noinherit nobypassrls;

create table miauboxd_private.miauyomi_progress_consent (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null
);
create table miauboxd_private.miauyomi_work_links (
  user_id uuid not null references auth.users(id) on delete cascade,
  link_id uuid not null default gen_random_uuid(),
  work_key text not null check (work_key ~ '^[0-9a-f]{64}$'),
  record_id text not null,
  edition_hash bytea not null,
  primary key (user_id, link_id),
  unique (user_id, work_key)
);
create table miauboxd_private.miauyomi_chapter_reads (
  user_id uuid not null,
  link_id uuid not null,
  chapter_key text not null check (chapter_key ~ '^[0-9a-f]{64}$'),
  chapter_label text not null check (length(chapter_label) between 1 and 160),
  recorded_at timestamptz not null default statement_timestamp(),
  primary key (user_id, link_id, chapter_key),
  foreign key (user_id, link_id)
    references miauboxd_private.miauyomi_work_links(user_id, link_id) on delete cascade
);

alter table miauboxd_private.miauyomi_progress_consent enable row level security;
alter table miauboxd_private.miauyomi_work_links enable row level security;
alter table miauboxd_private.miauyomi_chapter_reads enable row level security;
revoke all on miauboxd_private.miauyomi_progress_consent,
  miauboxd_private.miauyomi_work_links, miauboxd_private.miauyomi_chapter_reads
  from public, anon, authenticated, service_role;

grant usage on schema miau_oauth_private, miauboxd_private to
  miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_consent_writer;
grant execute on function miauboxd_private.monitor_uid(), miauboxd_private.monitor_jwt(), miau_oauth_private.app_allowed(text)
  to miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_consent_writer;

grant select, insert, update (enabled) on miauboxd_private.miauyomi_progress_consent
  to miauboxd_miauyomi_consent_writer;
create policy miauyomi_progress_consent_manage on miauboxd_private.miauyomi_progress_consent
  for all to miauboxd_miauyomi_consent_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));

grant select on miauboxd_private.miauyomi_progress_consent
  to miauboxd_miauyomi_progress_writer;
create policy miauyomi_progress_consent_read on miauboxd_private.miauyomi_progress_consent
  for select to miauboxd_miauyomi_progress_writer using (user_id = (select miauboxd_private.monitor_uid()));

grant select (user_id, app_id, entries) on miauboxd_private.backup_books
  to miauboxd_miauyomi_progress_writer;
create policy miauyomi_progress_books_read on miauboxd_private.backup_books
  for select to miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()) and app_id = 'miauboxd');

grant select, insert on miauboxd_private.miauyomi_work_links
  to miauboxd_miauyomi_progress_writer;
create policy miauyomi_progress_links_own on miauboxd_private.miauyomi_work_links
  for all to miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));

grant insert on miauboxd_private.miauyomi_chapter_reads to miauboxd_miauyomi_progress_writer;
create policy miauyomi_progress_reads_insert on miauboxd_private.miauyomi_chapter_reads
  for insert to miauboxd_miauyomi_progress_writer with check (user_id = (select miauboxd_private.monitor_uid()));

-- All mutations take the same transaction lock for the verified account.
-- At READ COMMITTED, SQL after the lock sees a revocation that committed first.
create function miauboxd_private.lock_miauyomi_progress(app text, rpc text)
returns uuid language plpgsql volatile security invoker set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.monitor_uid();
begin
  if owner_id is null or miauboxd_private.monitor_jwt()->>'role' is distinct from 'authenticated'
     or miauboxd_private.monitor_jwt()->>'client_id' is null
     or current_setting('request.path', true) is distinct from ('/rpc/' || rpc)
     or current_setting('request.method', true) is distinct from 'POST'
     or miau_oauth_private.app_allowed(app) is not true then
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(owner_id::text, 2587396104));
  if miau_oauth_private.app_allowed(app) is not true then
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
  return owner_id;
end
$fn$;

create function miauboxd_private.require_miauyomi_progress(owner_id uuid)
returns void language plpgsql stable security invoker set search_path = ''
as $fn$
begin
  if not exists (select 1 from miauboxd_private.miauyomi_progress_consent c
                 where c.user_id = owner_id and c.enabled) then
    raise insufficient_privilege using message = 'Monitor progress consent required';
  end if;
end
$fn$;

-- The #221 record_id is account-local. Resolve exactly that ID even if another
-- edition shares its provider aliases. Reject duplicate IDs and stale selections.
create function miauboxd_private.miauyomi_progress_target(owner_id uuid, target_id text)
returns table (selection jsonb, edition_hash bytea, aliases text[])
language plpgsql stable security invoker set search_path = ''
as $fn$
declare
  docs jsonb;
  entry jsonb;
  matches jsonb[];
  external_ids jsonb;
begin
  select b.entries into docs from miauboxd_private.backup_books b
  where b.user_id = owner_id and b.app_id = 'miauboxd';
  if not found or octet_length(docs::text) > 11534336
     or jsonb_array_length(docs) > 20000 then return; end if;

  select array(
    select item->'entry' from jsonb_array_elements(docs) item
    where jsonb_typeof(item->'entry'->'id') = 'string'
      and item->'entry'->>'id' = target_id
    limit 2
  ) into matches;
  if cardinality(matches) <> 1 then return; end if;
  entry := matches[1];
  if entry->>'kind' is distinct from 'book'
     or entry->>'bookFanfic' = 'true'
     or jsonb_typeof(entry->'title') is distinct from 'string'
     or length(entry->>'title') not between 1 and 200 then return; end if;

  external_ids := case when jsonb_typeof(entry->'externalIds') = 'array'
                       then entry->'externalIds' else '[]'::jsonb end;
  if jsonb_array_length(external_ids) > 64 then return; end if;
  select array(
    select distinct id from (
      select target_id as id
      union all
      select value #>> '{}' from jsonb_array_elements(external_ids)
      where jsonb_typeof(value) = 'string'
    ) raw_ids where id ~ '^(anilist:manga|mal:manga|kitsu:manga):[1-9][0-9]{0,11}$'
    order by id
  ) into aliases;
  if cardinality(aliases) = 0 and not coalesce(
    jsonb_typeof(entry->'platforms') = 'array'
    and entry->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'], false
  ) then return; end if;

  selection := jsonb_build_object(
    'record_id', target_id, 'title', entry->>'title',
    'author', case when jsonb_typeof(entry->'bookAuthor') = 'string'
      and length(entry->>'bookAuthor') between 1 and 160 then entry->>'bookAuthor' end,
    'source', case when jsonb_typeof(entry->'source') = 'string'
      and length(entry->>'source') between 1 and 80 then entry->>'source' end,
    'publisher', case when jsonb_typeof(entry->'bookPublisher') = 'string'
      and length(entry->>'bookPublisher') between 1 and 160 then entry->>'bookPublisher' end,
    'language', case when jsonb_typeof(entry->'bookLanguage') = 'string'
      and length(entry->>'bookLanguage') between 1 and 32 then entry->>'bookLanguage' end,
    'release_year', case when jsonb_typeof(entry->'releaseYear') = 'string'
      and entry->>'releaseYear' ~ '^[0-9]{4}$' then entry->>'releaseYear' end
  );
  edition_hash := sha256(convert_to(jsonb_build_array(
    selection, aliases, nullif(entry->>'bookIsbn', '')
  )::text, 'UTF8'));
  return next;
end
$fn$;

create function public.miauboxd_miauyomi_progress_consent_v1(p_enabled boolean)
returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauboxd', 'miauboxd_miauyomi_progress_consent_v1');
begin
  if p_enabled is null then raise invalid_parameter_value; end if;
  insert into miauboxd_private.miauyomi_progress_consent(user_id, enabled)
  values (owner_id, p_enabled)
  on conflict (user_id) do update set enabled = excluded.enabled;
  return p_enabled;
end
$fn$;

create function public.miauboxd_miauyomi_confirm_link_v1(
  p_work_key text, p_selection jsonb, p_catalog_id text default null
)
returns uuid language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_confirm_link_v1');
  target_id text := p_selection->>'record_id';
  target record;
  link record;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_work_key is null or p_work_key !~ '^[0-9a-f]{64}$'
     or jsonb_typeof(p_selection) is distinct from 'object'
     or octet_length(p_selection::text) > 4096
     or jsonb_typeof(p_selection->'record_id') is distinct from 'string'
     or length(target_id) not between 1 and 256
     or (p_catalog_id is not null
         and p_catalog_id !~ '^(anilist:manga|mal:manga|kitsu:manga):[1-9][0-9]{0,11}$')
  then raise invalid_parameter_value; end if;

  select * into target from miauboxd_private.miauyomi_progress_target(owner_id, target_id);
  if not found or target.selection is distinct from p_selection
     or (p_catalog_id is not null and not (p_catalog_id = any(target.aliases))) then
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;

  select l.link_id, l.record_id, l.edition_hash into link
  from miauboxd_private.miauyomi_work_links l
  where l.user_id = owner_id and l.work_key = p_work_key;
  if found then
    if link.record_id = target_id and link.edition_hash = target.edition_hash then
      return link.link_id;
    end if;
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;

  insert into miauboxd_private.miauyomi_work_links(user_id, work_key, record_id, edition_hash)
  values (owner_id, p_work_key, target_id, target.edition_hash)
  returning link_id into link;
  return link.link_id;
end
$fn$;

create function public.miauboxd_miauyomi_record_chapter_v1(
  p_link_id uuid, p_chapter_key text, p_chapter_label text
)
returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_record_chapter_v1');
  link record;
  current_edition bytea;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_link_id is null or p_chapter_key is null or p_chapter_key !~ '^[0-9a-f]{64}$'
     or p_chapter_label is null or length(p_chapter_label) > 160
     or btrim(p_chapter_label) = '' then raise invalid_parameter_value; end if;

  select l.record_id, l.edition_hash into link
  from miauboxd_private.miauyomi_work_links l
  where l.user_id = owner_id and l.link_id = p_link_id;
  if not found then raise sqlstate 'PT409' using message = 'Monitor link unavailable'; end if;

  select t.edition_hash into current_edition
  from miauboxd_private.miauyomi_progress_target(owner_id, link.record_id) t;
  if not found or current_edition is distinct from link.edition_hash then
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;

  -- Insert-only: a retry cannot rewrite the first label/date or another edition.
  insert into miauboxd_private.miauyomi_chapter_reads(user_id, link_id, chapter_key, chapter_label)
  values (owner_id, p_link_id, p_chapter_key, p_chapter_label)
  on conflict do nothing;
  return true;
end
$fn$;

revoke all on function miauboxd_private.lock_miauyomi_progress(text,text),
  miauboxd_private.require_miauyomi_progress(uuid),
  miauboxd_private.miauyomi_progress_target(uuid,text)
  from public, anon, authenticated, service_role;
grant execute on function miauboxd_private.lock_miauyomi_progress(text,text)
  to miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_consent_writer;
grant execute on function miauboxd_private.require_miauyomi_progress(uuid),
  miauboxd_private.miauyomi_progress_target(uuid,text)
  to miauboxd_miauyomi_progress_writer;

grant usage, create on schema public to miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_consent_writer;
alter function public.miauboxd_miauyomi_progress_consent_v1(boolean)
  owner to miauboxd_miauyomi_consent_writer;
alter function public.miauboxd_miauyomi_confirm_link_v1(text,jsonb,text)
  owner to miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_record_chapter_v1(uuid,text,text)
  owner to miauboxd_miauyomi_progress_writer;
revoke create on schema public from miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_consent_writer;

revoke all on function public.miauboxd_miauyomi_progress_consent_v1(boolean),
  public.miauboxd_miauyomi_confirm_link_v1(text,jsonb,text),
  public.miauboxd_miauyomi_record_chapter_v1(uuid,text,text) from public, anon, service_role;
grant execute on function public.miauboxd_miauyomi_progress_consent_v1(boolean),
  public.miauboxd_miauyomi_confirm_link_v1(text,jsonb,text),
  public.miauboxd_miauyomi_record_chapter_v1(uuid,text,text) to authenticated;

-- Compose with the #221 addition and keep existing routes intact.
do $guard$
declare
  body text := pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
  anchor constant text := 'if auth.jwt()->>''client_id'' is null then return; end if;';
  routes constant text := $routes$
  -- MIAUBOXD_MIAUYOMI_PROGRESS_CANDIDATE_V1
  if route in ('/rpc/miauboxd_miauyomi_progress_consent_v1',
               '/rpc/miauboxd_miauyomi_confirm_link_v1',
               '/rpc/miauboxd_miauyomi_record_chapter_v1') then
    if auth.uid() is not null and auth.jwt()->>'role' = 'authenticated'
       and auth.jwt()->>'client_id' is not null
       and current_setting('request.method', true) = 'POST'
       and miau_oauth_private.app_allowed(case
         when route = '/rpc/miauboxd_miauyomi_progress_consent_v1' then 'miauboxd'
         else 'miauyomi' end) then
      return;
    end if;
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
$routes$;
begin
  if strpos(body, 'MIAUBOXD_MIAUYOMI_PROGRESS_CANDIDATE_V1') > 0
     or (length(body) - length(replace(body, anchor, ''))) <> length(anchor)
     or strpos(body, 'app_allowed(''miauyomi'')') = 0
     or strpos(body, 'app_allowed(''miauboxd'')') = 0 then
    raise exception 'Unexpected OAuth guard; review manually';
  end if;
  execute replace(body, anchor, routes || anchor);
end
$guard$;
commit;
