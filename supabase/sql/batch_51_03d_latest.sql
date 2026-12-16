-- Batch 51.3d: newest actual library modification wins, not upload time.
begin;
alter table miauboxd_private.library_revision
  add column source_modified_at timestamptz not null default '1970-01-01T00:00:00Z',
  add column source_revision uuid;
update miauboxd_private.library_revision set source_revision=revision;
alter table miauboxd_private.library_revision alter column source_revision set not null;

-- The existing v3 helper inserts the revision row; supply a default for
-- that insertion, then set both source fields in the same transaction.
alter table miauboxd_private.library_revision alter column source_revision
  set default '00000000-0000-0000-0000-000000000000'::uuid;

create function miauboxd_private.sync_library_latest(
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
revoke all on function miauboxd_private.sync_library_latest(uuid,uuid,timestamptz,jsonb,jsonb) from public,anon,authenticated;
grant execute on function miauboxd_private.sync_library_latest(uuid,uuid,timestamptz,jsonb,jsonb) to authenticated;
create function public.miauboxd_social_sync_v4(expected uuid,request_id uuid,
  modified_at timestamptz,works jsonb,progress_rows jsonb)
returns jsonb language sql security invoker set search_path=''
as $fn$ select miauboxd_private.sync_library_latest(expected,request_id,modified_at,works,progress_rows); $fn$;
revoke all on function public.miauboxd_social_sync_v4(uuid,uuid,timestamptz,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.miauboxd_social_sync_v4(uuid,uuid,timestamptz,jsonb,jsonb) to authenticated;
revoke execute on function public.miauboxd_social_sync_v3(uuid,uuid,jsonb,jsonb) from authenticated;
revoke execute on function miauboxd_private.sync_library_revision(uuid,uuid,jsonb,jsonb) from authenticated;
commit;
