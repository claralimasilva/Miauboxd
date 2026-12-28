-- Proposed pilot scope only. Apply while the existing singleton is OFF.
-- No account, record, or activation is supplied by this migration.
begin;
lock table miauboxd_private.miauyomi_generation_gate in access exclusive mode;
do $guard$
begin
 if not exists (
   select 1 from miauboxd_private.miauyomi_generation_gate
    where singleton and not enabled
 ) then raise exception 'Monitor must be OFF before installing pilot scope'; end if;
end
$guard$;

alter table miauboxd_private.miauyomi_generation_gate
 add column pilot_owner uuid,
 add column pilot_record_id text,
 add constraint monitor_pilot_pair
   check ((pilot_owner is null) = (pilot_record_id is null)),
 add constraint monitor_pilot_record
   check (pilot_record_id is null or length(pilot_record_id) between 1 and 256),
 add constraint monitor_pilot_required_when_enabled
   check (not enabled or (pilot_owner is not null and pilot_record_id is not null));

-- Existing permissive policies remain. This restrictive policy is ANDed
-- with them, so none of the four request roles can see another owner's gate.
create policy monitor_pilot_scope on miauboxd_private.miauyomi_generation_gate
 as restrictive for select to miauboxd_match_reader,
   miauboxd_miauyomi_progress_writer, miauboxd_miauyomi_projection_reader,
   miauboxd_miauyomi_consent_writer
 using (pilot_owner = (select miauboxd_private.monitor_uid()));

-- Work consent, link lookup/confirmation, progress, read_link and history
-- already depend on the same saved/effective generation. Scope that proof
-- to the single selected record, without altering the writer or ledger.
do $patch$
declare
 body text := pg_get_functiondef(
   'miauboxd_private.miauyomi_saved_generation(uuid,text)'::regprocedure);
 anchor constant text :=
   'and exists (select 1 from miauboxd_private.miauyomi_generation_gate d where d.singleton and d.enabled)';
 replacement constant text :=
   'and exists (select 1 from miauboxd_private.miauyomi_generation_gate d where d.singleton and d.enabled'
    || ' and d.pilot_owner=owner_id and d.pilot_record_id=target_id)';
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then
   raise exception 'Unexpected saved generation definition; review manually';
 end if;
 execute replace(body,anchor,replacement);
end
$patch$;

-- The Diary deliberately bypasses per-work consent to display old receipts
-- after revocation. Its existing account-level gate is owner-scoped by RLS;
-- independently constrain the selected rows to the pilot record.
do $patch$
declare
 body text := pg_get_functiondef(
   'public.miauboxd_miauyomi_diary_v1(jsonb)'::regprocedure);
 anchor constant text := 'where r.user_id=owner_id
     and g.edition_signature';
 replacement constant text := 'where r.user_id=owner_id
     and exists (select 1 from miauboxd_private.miauyomi_generation_gate d
       where d.singleton and d.enabled and d.pilot_owner=owner_id
         and d.pilot_record_id=l.record_id)
     and g.edition_signature';
begin
 if (length(body)-length(replace(body,anchor,'')))<>length(anchor) then
   raise exception 'Unexpected Diary definition; review manually';
 end if;
 execute replace(body,anchor,replacement);
end
$patch$;
commit;
