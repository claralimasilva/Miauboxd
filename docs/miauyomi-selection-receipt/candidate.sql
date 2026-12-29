-- Candidate only, for the disposable fixture. Apply after the #238 and #221
-- candidates, outside the migration chain.
begin;

-- The current writer keeps no per-edition generation, so none can be proven.
-- NULL blocks link confirmation and chapter writes. Do not replace this with a
-- content hash or the whole-snapshot revision: see README.md.
create function miauboxd_private.miauyomi_edition_generation(owner_id uuid, target_id text)
returns text language sql stable security invoker set search_path = ''
as $fn$ select null::text $fn$;

-- Disposable consent epochs; a re-enable never resurrects a receipt/link.
alter table miauboxd_private.miauyomi_match_consent add column epoch bigint not null default 1;
alter table miauboxd_private.miauyomi_progress_consent add column epoch bigint not null default 1;
create function miauboxd_private.bump_miauyomi_consent_epoch()
returns trigger language plpgsql security invoker set search_path = '' as $fn$
begin
  new.epoch := case when old.enabled is distinct from new.enabled then old.epoch + 1 else old.epoch end;
  return new;
end
$fn$;
revoke all on function miauboxd_private.bump_miauyomi_consent_epoch() from public;
create trigger match_consent_epoch before update on miauboxd_private.miauyomi_match_consent
for each row execute function miauboxd_private.bump_miauyomi_consent_epoch();
create trigger progress_consent_epoch before update on miauboxd_private.miauyomi_progress_consent
for each row execute function miauboxd_private.bump_miauyomi_consent_epoch();
grant execute on function miauboxd_private.lock_miauyomi_progress(text,text) to miauboxd_match_consent_writer;
create or replace function public.miauboxd_miauyomi_match_consent_v1(p_enabled boolean)
returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_miauyomi_match_consent_v1');
begin
  if p_enabled is null then raise invalid_parameter_value; end if;
  insert into miauboxd_private.miauyomi_match_consent(user_id, enabled)
  values (owner_id, p_enabled)
  on conflict (user_id) do update set enabled=excluded.enabled, changed_at=now();
  return p_enabled;
end
$fn$;

-- Only the SHA-256 of a receipt is stored. A receipt is used once link_id is set.
create table miauboxd_private.miauyomi_selection_receipts (
  receipt_hash bytea primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  client_id text not null,
  session_id text not null,
  work_key text not null check (work_key ~ '^[0-9a-f]{64}$'),
  record_id text not null,
  edition_hash bytea not null,
  generation text,
  match_epoch bigint not null,
  progress_epoch bigint not null,
  expires_at timestamptz not null,
  link_id uuid
);
create index on miauboxd_private.miauyomi_selection_receipts (user_id, work_key);
alter table miauboxd_private.miauyomi_selection_receipts enable row level security;
revoke all on miauboxd_private.miauyomi_selection_receipts
  from public, anon, authenticated, service_role;
alter table miauboxd_private.miauyomi_work_links add column generation text,
  add column match_epoch bigint, add column progress_epoch bigint;

-- The lookup owner issues receipts, the progress writer consumes them.
grant select, insert, delete on miauboxd_private.miauyomi_selection_receipts
  to miauboxd_match_reader;
grant select, update (link_id) on miauboxd_private.miauyomi_selection_receipts
  to miauboxd_miauyomi_progress_writer;
create policy miauyomi_selection_receipts_own on miauboxd_private.miauyomi_selection_receipts
  for all to miauboxd_match_reader, miauboxd_miauyomi_progress_writer
  using (user_id = (select miauboxd_private.monitor_uid()))
  with check (user_id = (select miauboxd_private.monitor_uid()));

grant select on miauboxd_private.miauyomi_progress_consent to miauboxd_match_reader;
create policy miauyomi_progress_consent_lookup on miauboxd_private.miauyomi_progress_consent
  for select to miauboxd_match_reader using (user_id = (select miauboxd_private.monitor_uid()));
grant select on miauboxd_private.miauyomi_match_consent to miauboxd_miauyomi_progress_writer;
create policy miauyomi_match_consent_confirm on miauboxd_private.miauyomi_match_consent
  for select to miauboxd_miauyomi_progress_writer using (user_id = (select miauboxd_private.monitor_uid()));

grant execute on function miauboxd_private.lock_miauyomi_progress(text,text),
  miauboxd_private.require_miauyomi_progress(uuid),
  miauboxd_private.miauyomi_progress_target(uuid,text)
  to miauboxd_match_reader;
revoke all on function miauboxd_private.miauyomi_edition_generation(uuid,text)
  from public, anon, authenticated, service_role;
grant execute on function miauboxd_private.miauyomi_edition_generation(uuid,text)
  to miauboxd_match_reader, miauboxd_miauyomi_progress_writer;

-- Reuse the #221 lookup as it is, including its consent check and quota. Its
-- only change is to accept being called while serving the v2 route.
do $patch$
declare
  body text := pg_get_functiondef(
    'public.miauboxd_miauyomi_match_v1(text[],text,text,text,integer)'::regprocedure);
  anchor constant text :=
    'current_setting(''request.path'', true) is distinct from ''/rpc/miauboxd_miauyomi_match_v1''';
begin
  if (length(body) - length(replace(body, anchor, ''))) <> length(anchor) then
    raise exception 'Unexpected lookup definition; review manually';
  end if;
  execute replace(body, anchor,
    'coalesce(current_setting(''request.path'', true), '''') not in '
    || '(''/rpc/miauboxd_miauyomi_match_v1'', ''/rpc/miauboxd_miauyomi_match_v2'')');
end
$patch$;

create function public.miauboxd_miauyomi_match_v2(
  p_work_key text,
  p_ids text[] default null,
  p_title text default null,
  p_author text default null,
  p_source text default null,
  p_limit integer default 5
)
returns table(
  record_id text, title text, author text, source text, publisher text,
  language text, release_year text, external_ids text[], more_candidates boolean,
  selection_receipt text, receipt_expires_at timestamptz
)
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_match_v2');
  candidate record;
  target record;
  token text;
  current_match_epoch bigint;
  current_progress_epoch bigint;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if p_work_key is null or p_work_key !~ '^[0-9a-f]{64}$' then
    raise invalid_parameter_value;
  end if;

  select c.epoch into current_match_epoch from miauboxd_private.miauyomi_match_consent c
  where c.user_id = owner_id and c.enabled;
  select c.epoch into current_progress_epoch from miauboxd_private.miauyomi_progress_consent c
  where c.user_id = owner_id and c.enabled;
  if current_match_epoch is null or current_progress_epoch is null then
    raise insufficient_privilege using message = 'Monitor consent required';
  end if;

  -- A new lookup supersedes unused receipts of the same work. A rejected
  -- lookup rolls this back together with the rest of the request.
  delete from miauboxd_private.miauyomi_selection_receipts r
  where r.user_id = owner_id
    and (r.expires_at <= clock_timestamp()
         or (r.work_key = p_work_key and r.link_id is null));

  for candidate in
    select * from public.miauboxd_miauyomi_match_v1(p_ids, p_title, p_author, p_source, p_limit)
  loop
    record_id := candidate.record_id;
    title := candidate.title;
    author := candidate.author;
    source := candidate.source;
    publisher := candidate.publisher;
    language := candidate.language;
    release_year := candidate.release_year;
    external_ids := candidate.external_ids;
    more_candidates := candidate.more_candidates;
    selection_receipt := null;
    receipt_expires_at := null;

    select * into target
    from miauboxd_private.miauyomi_progress_target(owner_id, candidate.record_id);
    -- No receipt for a duplicate ID or a record that changed during the lookup.
    if found and target.selection = jsonb_build_object(
      'record_id', candidate.record_id, 'title', candidate.title,
      'author', candidate.author, 'source', candidate.source,
      'publisher', candidate.publisher, 'language', candidate.language,
      'release_year', candidate.release_year
    ) then
      token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
      receipt_expires_at := clock_timestamp() + interval '5 minutes';
      insert into miauboxd_private.miauyomi_selection_receipts(
        receipt_hash, user_id, client_id, session_id, work_key, record_id,
        edition_hash, generation, match_epoch, progress_epoch, expires_at)
      values (sha256(convert_to(token, 'UTF8')), owner_id,
        miauboxd_private.monitor_jwt()->>'client_id', miauboxd_private.monitor_jwt()->>'session_id', p_work_key,
        candidate.record_id, target.edition_hash,
        miauboxd_private.miauyomi_edition_generation(owner_id, candidate.record_id),
        current_match_epoch, current_progress_epoch, receipt_expires_at);
      selection_receipt := token;
    end if;
    return next;
  end loop;
end
$fn$;

-- v1 took a record ID and fields assembled by the client as proof of selection.
drop function public.miauboxd_miauyomi_confirm_link_v1(text,jsonb,text);

create function public.miauboxd_miauyomi_confirm_link_v2(p_receipt text, p_work_key text)
returns uuid language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  owner_id uuid := miauboxd_private.lock_miauyomi_progress(
    'miauyomi', 'miauboxd_miauyomi_confirm_link_v2');
  receipt record;
  target record;
  link record;
  current_generation text;
begin
  perform miauboxd_private.require_miauyomi_progress(owner_id);
  if not exists (select 1 from miauboxd_private.miauyomi_match_consent c
                 where c.user_id = owner_id and c.enabled) then
    raise insufficient_privilege using message = 'Monitor consent required';
  end if;
  if p_receipt is null or p_receipt !~ '^[0-9a-f]{64}$'
     or p_work_key is null or p_work_key !~ '^[0-9a-f]{64}$' then
    raise invalid_parameter_value;
  end if;

  -- One answer for unknown, foreign, expired and stale receipts.
  select r.* into receipt from miauboxd_private.miauyomi_selection_receipts r
  where r.user_id = owner_id
    and r.receipt_hash = sha256(convert_to(p_receipt, 'UTF8'));
  if not found
     or receipt.client_id is distinct from miauboxd_private.monitor_jwt()->>'client_id'
     or receipt.session_id is distinct from miauboxd_private.monitor_jwt()->>'session_id'
     or receipt.work_key is distinct from p_work_key
     or receipt.expires_at <= clock_timestamp()
     or receipt.match_epoch is distinct from (select c.epoch from miauboxd_private.miauyomi_match_consent c where c.user_id = owner_id and c.enabled)
     or receipt.progress_epoch is distinct from (select c.epoch from miauboxd_private.miauyomi_progress_consent c where c.user_id = owner_id and c.enabled) then
    raise sqlstate 'PT409' using message = 'Monitor selection unavailable';
  end if;

  select * into target
  from miauboxd_private.miauyomi_progress_target(owner_id, receipt.record_id);
  if not found or target.edition_hash is distinct from receipt.edition_hash then
    raise sqlstate 'PT409' using message = 'Monitor selection unavailable';
  end if;
  current_generation := miauboxd_private.miauyomi_edition_generation(owner_id, receipt.record_id);
  if current_generation is null or receipt.generation is null then
    raise sqlstate 'PT409' using message = 'Monitor edition generation unproven';
  end if;
  if current_generation <> receipt.generation then
    raise sqlstate 'PT409' using message = 'Monitor selection unavailable';
  end if;

  select l.link_id, l.record_id, l.edition_hash, l.generation, l.match_epoch, l.progress_epoch into link
  from miauboxd_private.miauyomi_work_links l
  where l.user_id = owner_id and l.work_key = p_work_key;
  if found then
    -- Also serves the retry of a used receipt, which must yield its own link.
    if link.record_id = receipt.record_id and link.edition_hash = receipt.edition_hash
       and link.generation = receipt.generation
       and link.match_epoch = receipt.match_epoch and link.progress_epoch = receipt.progress_epoch
       and (receipt.link_id is null or receipt.link_id = link.link_id) then
      update miauboxd_private.miauyomi_selection_receipts r set link_id = link.link_id
      where r.receipt_hash = receipt.receipt_hash;
      return link.link_id;
    end if;
    raise sqlstate 'PT409' using message = 'Monitor link unavailable';
  end if;
  -- A used receipt never recreates a link that is gone.
  if receipt.link_id is not null then
    raise sqlstate 'PT409' using message = 'Monitor selection unavailable';
  end if;

  insert into miauboxd_private.miauyomi_work_links(
    user_id, work_key, record_id, edition_hash, generation, match_epoch, progress_epoch)
  values (owner_id, p_work_key, receipt.record_id, receipt.edition_hash, receipt.generation, receipt.match_epoch, receipt.progress_epoch)
  returning link_id into link;
  update miauboxd_private.miauyomi_selection_receipts r set link_id = link.link_id
  where r.receipt_hash = receipt.receipt_hash;
  return link.link_id;
end
$fn$;

-- Same #238 function, now also requiring the generation proven at confirmation.
create or replace function public.miauboxd_miauyomi_record_chapter_v1(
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

  select l.record_id, l.edition_hash, l.generation, l.match_epoch, l.progress_epoch into link
  from miauboxd_private.miauyomi_work_links l
  where l.user_id = owner_id and l.link_id = p_link_id;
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

  insert into miauboxd_private.miauyomi_chapter_reads(user_id, link_id, chapter_key, chapter_label)
  values (owner_id, p_link_id, p_chapter_key, p_chapter_label)
  on conflict do nothing;
  return true;
end
$fn$;

grant usage, create on schema public to miauboxd_match_reader, miauboxd_miauyomi_progress_writer;
alter function public.miauboxd_miauyomi_match_v2(text,text[],text,text,text,integer)
  owner to miauboxd_match_reader;
alter function public.miauboxd_miauyomi_confirm_link_v2(text,text)
  owner to miauboxd_miauyomi_progress_writer;
revoke create on schema public from miauboxd_match_reader, miauboxd_miauyomi_progress_writer;

revoke all on function public.miauboxd_miauyomi_match_v2(text,text[],text,text,text,integer),
  public.miauboxd_miauyomi_confirm_link_v2(text,text) from public, anon, service_role;
grant execute on function public.miauboxd_miauyomi_match_v2(text,text[],text,text,text,integer),
  public.miauboxd_miauyomi_confirm_link_v2(text,text) to authenticated;

do $guard$
declare
  body text := pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
  anchor constant text := 'if auth.jwt()->>''client_id'' is null then return; end if;';
  routes constant text := $routes$
  -- MIAUBOXD_MIAUYOMI_RECEIPT_CANDIDATE_V1
  if route in ('/rpc/miauboxd_miauyomi_match_v2',
               '/rpc/miauboxd_miauyomi_confirm_link_v2') then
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
  if strpos(body, 'MIAUBOXD_MIAUYOMI_RECEIPT_CANDIDATE_V1') > 0
     or (length(body) - length(replace(body, anchor, ''))) <> length(anchor) then
    raise exception 'Unexpected OAuth guard; review manually';
  end if;
  execute replace(body, anchor, routes || anchor);
end
$guard$;
commit;
