-- Batch 51.3c: compare-and-swap publication, one revision per account.
begin;
create table miauboxd_private.library_revision (
  user_id uuid primary key references public.miauboxd_social_profiles(user_id) on delete cascade,
  revision uuid not null
);
alter table miauboxd_private.library_revision enable row level security;
revoke all on miauboxd_private.library_revision from public,anon,authenticated;

create function miauboxd_private.current_library_revision()
returns uuid language sql stable security definer set search_path=''
as $fn$
  select coalesce((select r.revision from miauboxd_private.library_revision r
    where r.user_id=auth.uid()), '00000000-0000-0000-0000-000000000000'::uuid)
  where auth.uid() is not null
    and exists(select 1 from public.miauboxd_social_profiles p where p.user_id=auth.uid());
$fn$;
revoke all on function miauboxd_private.current_library_revision() from public,anon,authenticated;
grant execute on function miauboxd_private.current_library_revision() to authenticated;
create function public.miauboxd_social_revision()
returns uuid language sql stable security invoker set search_path=''
as $fn$ select miauboxd_private.current_library_revision(); $fn$;
revoke all on function public.miauboxd_social_revision() from public,anon,authenticated;
grant execute on function public.miauboxd_social_revision() to authenticated;

-- The private entry point takes no owner ID. A lock on the caller's own
-- profile serializes retries, permission changes and device conflicts.
create function miauboxd_private.sync_library_revision(
  expected uuid, request_id uuid, works jsonb, progress_rows jsonb
) returns jsonb language plpgsql security definer set search_path=''
as $fn$
declare actor uuid:=auth.uid(); current_revision uuid;
begin
  if actor is null or expected is null or request_id is null
    or request_id='00000000-0000-0000-0000-000000000000'::uuid
    or expected=request_id then raise exception 'Invalid revision' using errcode='22023'; end if;
  perform 1 from public.miauboxd_social_profiles p
    where p.user_id=actor and p.share_library for no key update;
  if not found then raise exception 'Sharing disabled' using errcode='42501'; end if;
  current_revision:=miauboxd_private.current_library_revision();
  if current_revision=request_id then
    return jsonb_build_object('applied',true,'revision',current_revision);
  end if;
  if current_revision<>expected then
    return jsonb_build_object('applied',false,'revision',current_revision);
  end if;
  -- v2 validates payload size, derives owner from auth.uid(), excludes hidden
  -- works, and reconciles progress. No caller-supplied owner is accepted.
  perform public.miauboxd_social_sync_v2(works,progress_rows);
  insert into miauboxd_private.library_revision(user_id,revision)
    values(actor,request_id)
    on conflict(user_id) do update set revision=excluded.revision;
  return jsonb_build_object('applied',true,'revision',request_id);
end;
$fn$;
revoke all on function miauboxd_private.sync_library_revision(uuid,uuid,jsonb,jsonb) from public,anon,authenticated;
grant execute on function miauboxd_private.sync_library_revision(uuid,uuid,jsonb,jsonb) to authenticated;

create function public.miauboxd_social_sync_v3(expected uuid, request_id uuid, works jsonb, progress_rows jsonb)
returns jsonb language sql security invoker set search_path=''
as $fn$ select miauboxd_private.sync_library_revision(expected,request_id,works,progress_rows); $fn$;
revoke all on function public.miauboxd_social_sync_v3(uuid,uuid,jsonb,jsonb) from public,anon,authenticated;
grant execute on function public.miauboxd_social_sync_v3(uuid,uuid,jsonb,jsonb) to authenticated;

-- No stable release uses these obsolete whole-snapshot write endpoints.
revoke execute on function public.miauboxd_social_sync_library(jsonb) from authenticated;
revoke execute on function public.miauboxd_social_sync_v2(jsonb,jsonb) from authenticated;
revoke execute on function miauboxd_private.reconcile_progress(jsonb,boolean) from authenticated;
-- Only the guarded RPC can publish projections; owner deletion of feed
-- entries and profile/hidden-work privacy controls retain their grants.
revoke insert,update on public.miauboxd_social_works from authenticated;
revoke insert(work_key,kind,status,favorite,title,catalog_id,platform),
  update(kind,status,favorite,title,catalog_id,platform)
  on public.miauboxd_social_works from authenticated;
revoke insert,update on public.miauboxd_social_progress from authenticated;
revoke insert(work_key,watched,total),update(watched,total)
  on public.miauboxd_social_progress from authenticated;
-- Keep DELETE for owner privacy trigger and existing revocation operations.

-- Permission changes invalidate an outstanding snapshot even if no rows remain.
create function miauboxd_private.invalidate_library_revision()
returns trigger language plpgsql security definer set search_path=''
as $fn$
begin
  if auth.uid() is distinct from new.user_id then raise exception 'Invalid actor' using errcode='42501'; end if;
  if (old.share_library,old.share_progress,old.share_activity,old.share_reviews)
     is distinct from (new.share_library,new.share_progress,new.share_activity,new.share_reviews) then
    -- Only invalidate an already published library. First opt-in starts at zero.
    update miauboxd_private.library_revision set revision=pg_catalog.gen_random_uuid()
      where user_id=new.user_id;
  end if;
  return new;
end;
$fn$;
revoke all on function miauboxd_private.invalidate_library_revision() from public,anon,authenticated;
create trigger miauboxd_invalidate_revision after update of share_library,share_progress,share_activity,share_reviews
  on public.miauboxd_social_profiles for each row execute function miauboxd_private.invalidate_library_revision();
commit;
