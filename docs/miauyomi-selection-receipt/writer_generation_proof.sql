-- Proof-only fence. Run AFTER selection receipt fixture in a disposable schema.
-- Not part of production migrations. Existing candidate NULL gate remains intact.
begin;

create table miauboxd_private.miauyomi_work_generation_proof (
  user_id uuid not null,
  record_id text not null,
  generation bigint not null check (generation > 0),
  edition_signature bytea,
  primary key (user_id, record_id)
);
alter table miauboxd_private.miauyomi_work_generation_proof enable row level security;
revoke all on miauboxd_private.miauyomi_work_generation_proof from public, anon, authenticated, service_role;
grant select on miauboxd_private.miauyomi_work_generation_proof
  to miauboxd_match_reader, miauboxd_miauyomi_progress_writer,
    miauboxd_miauyomi_projection_reader;
create policy generation_own on miauboxd_private.miauyomi_work_generation_proof
 for select to miauboxd_match_reader, miauboxd_miauyomi_progress_writer,
   miauboxd_miauyomi_projection_reader
 using (user_id = (select auth.uid()));

-- Serialize before acquiring individual row locks. Identical seed to the
-- receipt/match/chapter transaction already using lock_miauyomi_progress.
create function miauboxd_private.generation_writer_lock_proof()
returns trigger language plpgsql security definer set search_path = '' as $fn$
declare owner_id uuid := auth.uid();
begin
  if owner_id is null then raise insufficient_privilege; end if;
  perform pg_advisory_xact_lock(hashtextextended(owner_id::text, 2587396104));
  return null;
end
$fn$;

-- Monotonic per record, including tombstones. No owner-level "bump everything"
-- toy generation; nonidentity fields and unrelated records do not stale links.
create function miauboxd_private.reconcile_generation_proof(owner_id uuid, entries jsonb)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if jsonb_typeof(entries) is distinct from 'array' then raise invalid_parameter_value; end if;
  -- Missing IDs become retained tombstones; an absent->present transition
  -- increments rather than resetting. Duplicate/malformed IDs are fail closed.
  update miauboxd_private.miauyomi_work_generation_proof g
  set edition_signature = null, generation = g.generation + 1
  where g.user_id = owner_id and g.edition_signature is not null
    and not exists (
      select 1 from jsonb_array_elements(entries) x
      where jsonb_typeof(x->'entry'->'id') = 'string'
        and x->'entry'->>'id' = g.record_id
    );
  with record_rows as (
    select x->'entry' as entry
    from jsonb_array_elements(entries) x
    where jsonb_typeof(x->'entry'->'id') = 'string'
      and length(x->'entry'->>'id') between 1 and 256
  ), groups as (
    select entry->>'id' as record_id, count(*) as occurrences,
      (jsonb_agg(entry)->0) as entry
    from record_rows group by entry->>'id'
  ), signatures as (
    -- The writer retains the ID supplied by the local record across CAS.
    -- A legacy or malformed snapshot must never inherit the previous ID.
    select record_id, case
      when occurrences = 1 and entry->>'kind' = 'book'
        and length(entry->>'incarnation_id') = 36
        and entry->>'incarnation_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      then sha256(convert_to(jsonb_build_array(
        entry->'id', entry->'incarnation_id', entry->'kind', entry->'title', entry->'bookAuthor',
        entry->'source', entry->'bookPublisher', entry->'bookLanguage',
        entry->'releaseYear', entry->'externalIds', entry->'bookIsbn',
        entry->'bookFanfic', entry->'platforms'
      )::text,'UTF8')) end as sig
    from groups
  )
  insert into miauboxd_private.miauyomi_work_generation_proof as g
    (user_id, record_id, generation, edition_signature)
  select owner_id, record_id, 1, sig from signatures
  on conflict (user_id, record_id) do update
    set generation = g.generation + 1, edition_signature = excluded.edition_signature
    where g.edition_signature is distinct from excluded.edition_signature;
end
$fn$;

create function miauboxd_private.generation_after_books_proof()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  if tg_op = 'DELETE' then
    if old.user_id is distinct from auth.uid() then raise insufficient_privilege; end if;
    perform miauboxd_private.reconcile_generation_proof(old.user_id, '[]'::jsonb);
  else
    if new.user_id is distinct from auth.uid() then raise insufficient_privilege; end if;
    if tg_op = 'UPDATE' and old.user_id is distinct from new.user_id then
      raise insufficient_privilege;
    end if;
    perform miauboxd_private.reconcile_generation_proof(new.user_id, new.entries);
  end if;
  return null;
end
$fn$;

create function miauboxd_private.generation_no_truncate_proof()
returns trigger language plpgsql security invoker set search_path = '' as $fn$
begin
  raise insufficient_privilege using message = 'Generation fence: truncate forbidden';
end
$fn$;

revoke all on function miauboxd_private.generation_writer_lock_proof(),
  miauboxd_private.reconcile_generation_proof(uuid,jsonb),
  miauboxd_private.generation_after_books_proof(),
  miauboxd_private.generation_no_truncate_proof()
  from public, anon, authenticated, service_role;

-- Initial synthetic data only; lock the same tables at this one-time install.
lock table public.miau_backups, miauboxd_private.backup_books in share row exclusive mode;
select miauboxd_private.reconcile_generation_proof(b.user_id,b.entries)
 from miauboxd_private.backup_books b;
create trigger generation_before_parent_proof
 before insert or update or delete on public.miau_backups
 for each statement execute function miauboxd_private.generation_writer_lock_proof();
create trigger generation_before_books_proof
 before insert or update or delete on miauboxd_private.backup_books
 for each statement execute function miauboxd_private.generation_writer_lock_proof();
create trigger generation_after_books_proof
 after insert or update or delete on miauboxd_private.backup_books
 for each row execute function miauboxd_private.generation_after_books_proof();
create trigger generation_parent_no_truncate
 before truncate on public.miau_backups
 for each statement execute function miauboxd_private.generation_no_truncate_proof();
create trigger generation_books_no_truncate
 before truncate on miauboxd_private.backup_books
 for each statement execute function miauboxd_private.generation_no_truncate_proof();

-- Install the real repository v60 writer body separately, with a dedicated
-- no-login, no-bypass role. Direct sidecar mutation by clients is denied.
create role miauboxd_books_writer_proof nologin noinherit nobypassrls;
grant usage on schema auth, miau_oauth_private, miauboxd_private to miauboxd_books_writer_proof;
grant execute on function auth.uid(),auth.jwt(),miau_oauth_private.app_allowed(text),
  miauboxd_private.books_client()
  to miauboxd_books_writer_proof;
revoke insert,update,delete,truncate on miauboxd_private.backup_books
 from public, anon, authenticated, service_role;
grant select,insert,update,delete on miauboxd_private.backup_books to miauboxd_books_writer_proof;
create policy generation_writer_books_proof on miauboxd_private.backup_books
 for all to miauboxd_books_writer_proof
 using (user_id = (select auth.uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'))
 with check (user_id = (select auth.uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'));
grant select,insert,update on public.miau_backups to miauboxd_books_writer_proof;
create policy generation_writer_parent_proof on public.miau_backups
 for all to miauboxd_books_writer_proof
 using (user_id = (select auth.uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'))
 with check (user_id = (select auth.uid()) and app_id='miauboxd' and miau_oauth_private.app_allowed('miauboxd'));

-- The fixture earlier only granted SELECT on the parent. Reconstruct a
-- legacy direct DELETE route for this proof, with own-account/app RLS.
grant delete on public.miau_backups to authenticated;
create policy generation_legacy_delete_proof on public.miau_backups
 for delete to authenticated using (user_id = (select auth.uid()) and miau_oauth_private.app_allowed(app_id));

-- A known old parent-CAS trigger is absent from the repository fixture.
-- Reconstruct only its documented behavior; this is NOT production evidence.
create function miauboxd_private.generation_test_cas()
returns trigger language plpgsql security invoker set search_path = '' as $fn$
begin new.revision := old.revision + 1; return new; end
$fn$;
create trigger generation_test_cas before update on public.miau_backups
 for each row execute function miauboxd_private.generation_test_cas();

-- This replaces the stub ONLY in this separately invoked disposable proof.
create or replace function miauboxd_private.miauyomi_edition_generation(owner_id uuid,target_id text)
returns text language sql stable security invoker set search_path = '' as $fn$
  select g.generation::text from miauboxd_private.miauyomi_work_generation_proof g
  where g.user_id=owner_id and g.record_id=target_id and g.edition_signature is not null
$fn$;
commit;
