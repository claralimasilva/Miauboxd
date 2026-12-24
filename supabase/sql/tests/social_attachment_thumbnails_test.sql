-- Verify batch_74_social_attachment_thumbnails on top of social_attachments_fixture.
insert into public.miauboxd_community_posts values
  ('20000000-0000-4000-a000-000000000010', '10000000-0000-4000-a000-000000000001', false, false),
  ('20000000-0000-4000-a000-000000000011', '10000000-0000-4000-a000-000000000001', false, true),
  ('20000000-0000-4000-a000-000000000012', '10000000-0000-4000-a000-000000000001', false, false);

set role service_role;
do $$
declare
  owner_id constant uuid := '10000000-0000-4000-a000-000000000001';
  pub_post constant uuid := '20000000-0000-4000-a000-000000000010';
  priv_post constant uuid := '20000000-0000-4000-a000-000000000011';
  a_id uuid;
  b_id uuid;
begin
  a_id := public.miauboxd_social_attachment_reserve(owner_id, pub_post, null, null, null, 'image/gif');
  if a_id is null or not public.miauboxd_social_attachment_finish_v2(
    owner_id, a_id, 'orig-v1', 'thumb-v1', 'image/webp', 800, 600
  ) then
    raise exception 'finish_v2 with thumbnail failed';
  end if;

  -- Legacy 3-argument finish remains compatible for older gateway instances.
  b_id := public.miauboxd_social_attachment_reserve(owner_id, priv_post, null, null, null, 'image/png');
  if b_id is null or not public.miauboxd_social_attachment_finish(owner_id, b_id, 'legacy-v1') then
    raise exception 'legacy finish failed after batch_74';
  end if;
end;
$$;
reset role;

set role authenticated;
set test.actor = '10000000-0000-4000-a000-000000000002';
do $$
declare
  v_mime text;
  v_w integer;
  v_h integer;
begin
  if has_column_privilege(current_user, 'public.miauboxd_social_attachments', 'thumb_version', 'SELECT') then
    raise exception 'thumb_version leaked to authenticated';
  end if;
  if has_function_privilege(
    current_user,
    'public.miauboxd_social_attachment_finish_v2(uuid,uuid,text,text,text,integer,integer)',
    'EXECUTE'
  ) then
    raise exception 'authenticated can call finish_v2';
  end if;
  select thumb_mime, width, height into v_mime, v_w, v_h
  from public.miauboxd_social_attachments
  where post_id = '20000000-0000-4000-a000-000000000010';
  if v_mime <> 'image/webp' or v_w <> 800 or v_h <> 600 then
    raise exception 'unexpected thumbnail metadata visible to authorized reader';
  end if;
  if exists (
    select 1 from public.miauboxd_social_attachments
    where post_id = '20000000-0000-4000-a000-000000000011'
  ) then
    raise exception 'private post attachment leaked';
  end if;
end;
$$;
reset role;

-- Retiring preserves both original and thumbnail versions for cleanup worker.
set role service_role;
do $$
declare
  owner_id constant uuid := '10000000-0000-4000-a000-000000000001';
  a_id uuid;
begin
  select id into a_id from public.miauboxd_social_attachments
  where post_id = '20000000-0000-4000-a000-000000000010';
  if not public.miauboxd_social_attachment_retire_v2(owner_id, a_id, null, null, true) then
    raise exception 'retire_v2 failed';
  end if;
  if not exists (
    select 1 from public.miauboxd_social_attachments
    where id = a_id and state = 'cleanup' and version = 'orig-v1' and thumb_version = 'thumb-v1'
  ) then
    raise exception 'retire_v2 did not preserve both versions for cleanup';
  end if;
end;
$$;
reset role;

-- A thumbnail may have reached S3 before the reservation can be finalized.
set role service_role;
do $$
declare
  owner_id constant uuid := '10000000-0000-4000-a000-000000000001';
  a_id uuid;
begin
  a_id := public.miauboxd_social_attachment_reserve(
    owner_id, '20000000-0000-4000-a000-000000000012', null, null, null, 'image/png'
  );
  if a_id is null then raise exception 'reservation for abort failed'; end if;
  if public.miauboxd_social_attachment_finish_v2(
    owner_id, a_id, 'orig-v2', 'thumb-v2', null, 800, 600
  ) then
    raise exception 'ready thumbnail accepted missing MIME';
  end if;
  if not public.miauboxd_social_attachment_retire_v2(
    owner_id, a_id, 'orig-v2', 'thumb-v2', false
  ) then
    raise exception 'abort could not retain written thumbnail version';
  end if;
  if not exists (
    select 1 from public.miauboxd_social_attachments
    where id = a_id and state = 'cleanup' and version = 'orig-v2'
      and thumb_version = 'thumb-v2' and thumb_mime is null
  ) then
    raise exception 'abort did not queue exact versions for cleanup';
  end if;
end;
$$;
reset role;
