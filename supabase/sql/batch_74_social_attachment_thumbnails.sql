-- Additive migration: optional lightweight thumbnail version and dimensions
-- for private social attachments. Do not apply in production without explicit
-- authorization. Backwards-compatible with older gateway and app versions.
begin;

alter table public.miauboxd_social_attachments
  add column if not exists thumb_version text
    check (thumb_version is null or (length(thumb_version) between 1 and 1024 and thumb_version <> 'null')),
  add column if not exists thumb_mime text
    check (thumb_mime is null or thumb_mime in ('image/jpeg', 'image/png', 'image/webp')),
  add column if not exists width integer
    check (width is null or width between 1 and 4096),
  add column if not exists height integer
    check (height is null or height between 1 and 4096);

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'miauboxd_social_attachments_thumb_consistency'
      and conrelid = 'public.miauboxd_social_attachments'::regclass
  ) then
    alter table public.miauboxd_social_attachments
      add constraint miauboxd_social_attachments_thumb_consistency
      check (
        thumb_version is null
        or (giphy_id is null and (thumb_mime is not null or state = 'cleanup'))
      );
  end if;
end;
$$;

-- Never expose storage version IDs (version or thumb_version) to authenticated.
grant select(thumb_mime, width, height)
  on public.miauboxd_social_attachments to authenticated;

create or replace function public.miauboxd_social_attachment_finish_v2(
  actor uuid,
  attachment uuid,
  stored_version text,
  stored_thumb_version text default null,
  stored_thumb_mime text default null,
  media_width integer default null,
  media_height integer default null
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.miauboxd_social_attachments%rowtype;
begin
  if stored_version is null or stored_version = 'null' or length(stored_version) not between 1 and 1024 then
    return false;
  end if;
  if stored_thumb_version is not null and (
    stored_thumb_version = 'null'
    or length(stored_thumb_version) not between 1 and 1024
    or stored_thumb_mime is null
    or stored_thumb_mime not in ('image/jpeg', 'image/png', 'image/webp')
  ) then
    return false;
  end if;
  if (media_width is not null and media_width not between 1 and 4096)
    or (media_height is not null and media_height not between 1 and 4096) then
    return false;
  end if;
  select * into a
  from public.miauboxd_social_attachments
  where id = attachment and owner_id = actor;
  if not found or a.state <> 'reserved'
    or not miauboxd_private.social_attachment_owner_lock(
      actor, a.post_id, a.review_kind, a.review_catalog, a.review_episode
    ) then
    return false;
  end if;
  update public.miauboxd_social_attachments
  set version = stored_version,
      thumb_version = stored_thumb_version,
      thumb_mime = case when stored_thumb_version is null then null else stored_thumb_mime end,
      width = media_width,
      height = media_height,
      state = 'ready'
  where id = attachment
    and owner_id = actor
    and state = 'reserved'
    and created_at > now() - interval '10 minutes';
  return found;
end;
$$;

create or replace function public.miauboxd_social_attachment_retire_v2(
  actor uuid,
  attachment uuid,
  stored_version text default null,
  stored_thumb_version text default null,
  allow_ready boolean default false
) returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.miauboxd_social_attachments
  set state = 'cleanup',
      version = coalesce(version, stored_version),
      thumb_version = coalesce(thumb_version, stored_thumb_version)
  where id = attachment
    and owner_id = actor
    and (state <> 'ready' or allow_ready)
    and (giphy_id is null or (stored_version is null and stored_thumb_version is null))
    and (stored_version is null or version is null or version = stored_version)
    and (stored_thumb_version is null or thumb_version is null or thumb_version = stored_thumb_version);
  return found;
end;
$$;

revoke all on function
  public.miauboxd_social_attachment_finish_v2(uuid, uuid, text, text, text, integer, integer),
  public.miauboxd_social_attachment_retire_v2(uuid, uuid, text, text, boolean)
  from public, anon, authenticated;

grant execute on function
  public.miauboxd_social_attachment_finish_v2(uuid, uuid, text, text, text, integer, integer),
  public.miauboxd_social_attachment_retire_v2(uuid, uuid, text, text, boolean)
  to service_role;

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'miauboxd_media_gateway') then
    grant execute on function
      public.miauboxd_social_attachment_finish_v2(uuid, uuid, text, text, text, integer, integer),
      public.miauboxd_social_attachment_retire_v2(uuid, uuid, text, text, boolean)
      to miauboxd_media_gateway;
  end if;
  if exists (select 1 from pg_roles where rolname = 'miauboxd_media_cleanup') then
    grant select(thumb_version)
      on public.miauboxd_social_attachments to miauboxd_media_cleanup;
  end if;
end;
$$;

commit;
