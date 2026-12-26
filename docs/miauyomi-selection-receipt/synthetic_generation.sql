-- TEST DOUBLE ONLY. It pretends a writer proves generations, so the fixture can
-- exercise the rest of the receipt. It says nothing about the real writer and
-- must never be applied outside the disposable database.
\set ON_ERROR_STOP on
create table miauboxd_private.synthetic_generation (
  user_id uuid primary key,
  value bigint not null
);
insert into miauboxd_private.synthetic_generation
  select b.user_id, 1 from miauboxd_private.backup_books b;
create function miauboxd_private.bump_synthetic_generation()
returns trigger language plpgsql security definer set search_path = ''
as $fn$
begin
  insert into miauboxd_private.synthetic_generation as g (user_id, value)
  values (case when tg_op = 'DELETE' then old.user_id else new.user_id end, 1)
  on conflict (user_id) do update set value = g.value + 1;
  return null;
end
$fn$;
create trigger synthetic_generation after insert or update or delete
  on miauboxd_private.backup_books
  for each row execute function miauboxd_private.bump_synthetic_generation();
grant select on miauboxd_private.synthetic_generation
  to miauboxd_match_reader, miauboxd_miauyomi_progress_writer;
create or replace function miauboxd_private.miauyomi_edition_generation(owner_id uuid, target_id text)
returns text language sql stable security invoker set search_path = ''
as $fn$
  select g.value::text from miauboxd_private.synthetic_generation g where g.user_id = owner_id
$fn$;
