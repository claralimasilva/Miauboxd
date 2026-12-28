begin;

-- The legacy table JSON stays readable by binaries that know four kinds.
-- This private sidecar shares its owner's lifetime and revision boundary.
create table miauboxd_private.backup_books (
  user_id uuid not null,
  app_id text not null check (app_id = 'miauboxd'),
  entries jsonb not null check (jsonb_typeof(entries) = 'array'),
  primary key (user_id, app_id),
  foreign key (user_id, app_id) references public.miau_backups(user_id, app_id)
    on delete cascade
);

alter table miauboxd_private.backup_books enable row level security;
revoke all on miauboxd_private.backup_books from public, anon, authenticated;
grant usage on schema miauboxd_private to authenticated;
grant select, insert, update, delete on miauboxd_private.backup_books to authenticated;
create policy miauboxd_backup_books_own
  on miauboxd_private.backup_books for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create function miauboxd_private.split_backup_documents(snapshot jsonb)
returns table (legacy_payload jsonb, book_entries jsonb)
language sql immutable security invoker set search_path = ''
as $$
  select jsonb_set(snapshot, '{library,entries}', coalesce(
    jsonb_agg(doc.entry order by doc.ordinal)
      filter (where doc.entry ->> 'kind' is distinct from 'book'),
    '[]'::jsonb
  )), coalesce(
    jsonb_agg(jsonb_build_object('position', doc.ordinal - 1, 'entry', doc.entry) order by doc.ordinal)
      filter (where doc.entry ->> 'kind' = 'book'),
    '[]'::jsonb
  )
  from jsonb_array_elements(snapshot #> '{library,entries}')
    with ordinality as doc(entry, ordinal);
$$;
revoke all on function miauboxd_private.split_backup_documents(jsonb) from public, anon;
grant execute on function miauboxd_private.split_backup_documents(jsonb) to authenticated;

-- If there is inline data from a preview, split it without bypassing the
-- original revision trigger. Old cached revisions then conflict safely.
-- Keep this lock through trigger creation so no inline write can slip in.
set local lock_timeout = '5s';
lock table public.miau_backups in share row exclusive mode;

do $$
declare
  existing record;
  parts record;
begin
  for existing in
    select b.user_id, b.app_id, b.payload from public.miau_backups b
     where b.app_id = 'miauboxd'
       and b.payload #> '{library,entries}' @> '[{"kind":"book"}]'::jsonb
    for update
  loop
    select * into strict parts
      from miauboxd_private.split_backup_documents(existing.payload);
    update public.miau_backups b set payload = parts.legacy_payload
     where b.user_id = existing.user_id and b.app_id = existing.app_id;
    insert into miauboxd_private.backup_books(user_id, app_id, entries)
      values (existing.user_id, existing.app_id, parts.book_entries);
  end loop;
end;
$$;

create function miauboxd_private.guard_legacy_backup()
returns trigger
language plpgsql security invoker set search_path = ''
as $$
begin
  if new.app_id = 'miauboxd'
     and new.payload #> '{library,entries}' @> '[{"kind":"book"}]'::jsonb then
    raise exception 'Books must be written through the Miauboxd books backup protocol'
      using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function miauboxd_private.guard_legacy_backup() from public, anon;
create trigger miauboxd_legacy_backup_no_inline_books
  before insert or update of payload on public.miau_backups
  for each row execute function miauboxd_private.guard_legacy_backup();

create function public.miauboxd_books_backup_fetch()
returns table (revision bigint, payload jsonb)
language plpgsql stable security invoker set search_path = ''
as $$
declare
  backup record;
  combined jsonb;
  item record;
  book_position integer;
begin
  if auth.uid() is null or not coalesce(miauboxd_private.books_client(), false) then
    raise exception 'Miauboxd books client required' using errcode = '42501';
  end if;

  select b.revision, b.payload, coalesce(s.entries, '[]'::jsonb) as books
    into backup
    from public.miau_backups b
    left join miauboxd_private.backup_books s
      on s.user_id = b.user_id and s.app_id = b.app_id
   where b.user_id = auth.uid() and b.app_id = 'miauboxd';
  if not found then return; end if;

  combined := backup.payload #> '{library,entries}';
  if jsonb_typeof(combined) is distinct from 'array' then
    raise exception 'Malformed Miauboxd backup' using errcode = '22023';
  end if;
  for item in select b.value from jsonb_array_elements(backup.books) with ordinality b(value, n) order by b.n loop
    book_position := (item.value ->> 'position')::integer;
    if book_position >= jsonb_array_length(combined) then
      combined := combined || jsonb_build_array(item.value -> 'entry');
    else
      combined := jsonb_insert(combined, array[book_position::text], item.value -> 'entry');
    end if;
  end loop;
  return query select backup.revision::bigint, jsonb_set(backup.payload, '{library,entries}', combined);
end;
$$;

create function public.miauboxd_books_backup_upload(snapshot jsonb, expected_revision bigint default null)
returns table (revision bigint)
language plpgsql security invoker set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
  next_revision bigint;
  parts record;
begin
  if owner_id is null or not coalesce(miauboxd_private.books_client(), false) then
    raise exception 'Miauboxd books client required' using errcode = '42501';
  end if;
  if expected_revision < 0
     or jsonb_typeof(snapshot) is distinct from 'object'
     or jsonb_typeof(snapshot #> '{library,entries}') is distinct from 'array'
     or coalesce(octet_length(snapshot::text), 0) > 10485760 then
    raise exception 'Malformed Miauboxd backup' using errcode = '22023';
  end if;
  -- Split complete entries, including optional incarnation_id. Old clients
  -- can omit it. Never recover identity from another snapshot or from an ID
  -- or fingerprint shared by two instances of the same catalog work.
  select * into strict parts from miauboxd_private.split_backup_documents(snapshot);

  if expected_revision is null then
    insert into public.miau_backups as b (user_id, app_id, payload)
      values (owner_id, 'miauboxd', parts.legacy_payload)
      on conflict (user_id, app_id) do nothing
      returning b.revision into next_revision;
  else
    -- The existing CAS locks the row until its sidecar write commits.
    update public.miau_backups b set payload = parts.legacy_payload
      where b.user_id = owner_id and b.app_id = 'miauboxd' and b.revision = expected_revision
      returning b.revision into next_revision;
  end if;
  if not found then return; end if;

  if jsonb_array_length(parts.book_entries) = 0 then
    delete from miauboxd_private.backup_books s
      where s.user_id = owner_id and s.app_id = 'miauboxd';
  else
    insert into miauboxd_private.backup_books (user_id, app_id, entries)
      values (owner_id, 'miauboxd', parts.book_entries)
      on conflict (user_id, app_id) do update set entries = excluded.entries;
  end if;
  return query select next_revision;
end;
$$;

revoke all on function public.miauboxd_books_backup_fetch() from public, anon, service_role;
revoke all on function public.miauboxd_books_backup_upload(jsonb, bigint) from public, anon, service_role;
grant execute on function public.miauboxd_books_backup_fetch() to authenticated;
grant execute on function public.miauboxd_books_backup_upload(jsonb, bigint) to authenticated;

-- Hosted OAuth tokens use an exact PostgREST pre-request allowlist. Widen
-- only that allowlist; the existing parent-table RLS remains authoritative.
do $$
declare
  guard regprocedure := to_regprocedure('miau_oauth_private.pre_request()');
  definition text;
  -- Other Miau apps also allow /miau_backups. Only match the Miauboxd branch.
  anchor constant text := $rx$if not miau_oauth_private[.]app_allowed[(]'miauboxd'[)][[:space:]]+or[[:space:]]+coalesce[(]route, ''[)] not in [(][[:space:]]*'/miau_backups'$rx$;
  fetch_path constant text := '''/rpc/miauboxd_books_backup_fetch''';
  upload_path constant text := '''/rpc/miauboxd_books_backup_upload''';
begin
  if guard is null then return; end if;
  select pg_get_functiondef(guard) into definition;
  if position(fetch_path in definition) > 0 and position(upload_path in definition) > 0 then
    return;
  end if;
  if position('''request.path''' in definition) = 0
     or position('app_allowed(''miauboxd'')' in definition) = 0
     or position('''client_id''' in definition) = 0 then
    raise exception 'Unexpected Miauboxd OAuth guard definition';
  end if;
  if regexp_count(definition, anchor) <> 1 then
    raise exception 'Miauboxd backup OAuth allowlist anchor not found';
  end if;
  if position(fetch_path in definition) > 0 or position(upload_path in definition) > 0 then
    raise exception 'Miauboxd books backup OAuth routes already partially configured';
  end if;
  execute regexp_replace(definition, '(' || anchor || ')',
    E'\\1, ' || fetch_path || ', ' || upload_path);
end;
$$;

notify pgrst, 'reload schema';
commit;
