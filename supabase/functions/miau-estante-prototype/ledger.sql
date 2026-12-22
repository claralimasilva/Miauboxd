-- Detached candidate; apply only after integration and operational review.
begin;
create schema if not exists miauboxd_estante;
revoke all on schema miauboxd_estante from public, anon, authenticated;
create table miauboxd_estante.books (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  work_id text not null check (length(work_id) between 1 and 240),
  title text not null check (length(title) between 1 and 240),
  author text not null check (length(author) <= 240),
  bytes integer not null check (bytes between 1 and 33554432),
  state text not null default 'pending' check (state in ('pending','ready','removed')),
  upload_until timestamptz not null,
  promotion_digest text check (promotion_digest ~ '^[0-9a-f]{64}$'),
  ready_version text,
  ready_s3_version text,
  ready_deleted_at timestamptz,
  stage_payload_version text,
  stage_seal_version text,
  stage_reconciled_at timestamptz,
  check (stage_reconciled_at is null or (state='removed' and stage_seal_version is not null)),
  check (ready_s3_version is null or ready_version is not null),
  check (ready_deleted_at is null or (state='removed' and ready_s3_version is not null)),
  check (state <> 'ready' or (ready_version is not null and ready_s3_version is not null))
);
create unique index estante_one_work on miauboxd_estante.books(owner_id, work_id)
  where state <> 'removed';
create index estante_owner_books on miauboxd_estante.books(owner_id,id);
create table miauboxd_estante.devices (
  id uuid primary key default gen_random_uuid(),
  code_digest text not null unique,
  poll_digest text not null unique,
  expires timestamptz not null default clock_timestamp() + interval '5 minutes',
  owner_id uuid,
  claimed timestamptz,
  token_digest text unique,
  token_expires timestamptz,
  revoked timestamptz
);
alter table miauboxd_estante.books enable row level security;
alter table miauboxd_estante.devices enable row level security;
revoke all on all tables in schema miauboxd_estante from public, anon, authenticated;

create function public.miauboxd_estante_ledger(op text, owner_id uuid, arg jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  selected miauboxd_estante.books%rowtype;
  device miauboxd_estante.devices%rowtype;
  row_count bigint;
  total_bytes bigint;
  target uuid;
  requested integer;
  cursor_id uuid;
  lifetime_count bigint;
  result jsonb;
  instant timestamptz := clock_timestamp();
begin
  case op
  when 'cleanup_stage_candidates' then
    if owner_id is not null then return '[]'::jsonb; end if;
    update miauboxd_estante.books b set state='removed'
      where b.state='pending' and b.upload_until <= instant;
    return (select coalesce(jsonb_agg(jsonb_build_object(
      'id',q.id::text,'bytes',q.bytes,'uploadUntil',q.upload_until,
      'payloadVersion',q.stage_payload_version,'sealVersion',q.stage_seal_version)
      order by q.id),'[]'::jsonb)
      from (select b.* from miauboxd_estante.books b where b.state='removed'
        and b.stage_reconciled_at is null and b.upload_until + interval '5 minutes' <= instant
        and (b.promotion_digest is null or b.ready_s3_version is not null)
        order by b.id limit 50) q);
  when 'cleanup_stage_payload', 'cleanup_stage_seal', 'cleanup_stage_finish' then
    if owner_id is not null then return 'false'::jsonb; end if;
    target := (arg->>'id')::uuid;
    select * into selected from miauboxd_estante.books b
      where b.id=target and b.state='removed'
        and b.upload_until + interval '5 minutes' <= instant
        and (b.promotion_digest is null or b.ready_s3_version is not null) for update;
    if not found then return 'false'::jsonb; end if;
    if op='cleanup_stage_payload' then
      if selected.stage_seal_version is not null or selected.stage_reconciled_at is not null
        or coalesce(arg->>'payloadVersion','') in ('','null') or length(arg->>'payloadVersion')>1024
        or (selected.stage_payload_version is not null
            and selected.stage_payload_version<>arg->>'payloadVersion') then return 'false'::jsonb; end if;
      update miauboxd_estante.books b set stage_payload_version=arg->>'payloadVersion' where b.id=target;
    else
      if (arg->>'payloadVersion') is distinct from selected.stage_payload_version
        or coalesce(arg->>'sealVersion','') in ('','null') or length(arg->>'sealVersion')>1024
        or (selected.stage_seal_version is not null and selected.stage_seal_version<>arg->>'sealVersion')
        or (arg->>'sealVersion') = selected.stage_payload_version then return 'false'::jsonb; end if;
      if op='cleanup_stage_seal' then
        if selected.stage_seal_version is null then
          update miauboxd_estante.books b set stage_seal_version=arg->>'sealVersion' where b.id=target;
        end if;
      else
        if selected.stage_seal_version is null then return 'false'::jsonb; end if;
        if selected.stage_reconciled_at is null then
          update miauboxd_estante.books b set stage_reconciled_at=instant where b.id=target;
        end if;
      end if;
    end if;
    return 'true'::jsonb;
  when 'cleanup_ready_candidates' then
    return (select coalesce(jsonb_agg(jsonb_build_object(
      'key','ready/'||q.id::text||'/'||q.ready_version,
      'versionId',q.ready_s3_version,'proof',q.id::text) order by q.id),'[]'::jsonb)
      from (select b.id,b.ready_version,b.ready_s3_version
        from miauboxd_estante.books b where b.state='removed'
          and b.ready_s3_version is not null and b.ready_deleted_at is null
        order by b.id limit 50) q);
  when 'cleanup_ready_claim', 'cleanup_ready_finish' then
    if owner_id is not null then return 'false'::jsonb; end if;
    target := (arg->>'proof')::uuid;
    select * into selected from miauboxd_estante.books b
      where b.id=target and b.state='removed' and b.ready_s3_version=arg->>'versionId'
        and 'ready/'||b.id::text||'/'||b.ready_version=arg->>'key' for update;
    if not found then return 'false'::jsonb; end if;
    if op='cleanup_ready_finish' and selected.ready_deleted_at is null then
      update miauboxd_estante.books b set ready_deleted_at=instant where b.id=target;
    end if;
    return 'true'::jsonb;
  when 'pair_start' then
    -- Expired codes may be reused only after no active device can reference them:
    -- retain active token rows, delete expired unclaimed rows before allocating.
    delete from miauboxd_estante.devices d where d.expires <= instant and d.token_digest is null;
    insert into miauboxd_estante.devices(code_digest,poll_digest)
      values(arg->>'codeDigest',arg->>'pollDigest') on conflict do nothing
      returning * into device;
    return to_jsonb(device.id);
  when 'pair_confirm' then
    if owner_id is null then return null; end if;
    update miauboxd_estante.devices d set owner_id = miauboxd_estante_ledger.owner_id
      where d.code_digest = arg->>'codeDigest' and d.owner_id is null
        and d.revoked is null and d.expires > instant returning * into device;
    return to_jsonb(device.id);
  when 'pair_poll' then
    select * into device from miauboxd_estante.devices d
      where d.poll_digest=arg->>'pollDigest' and d.expires>instant and
        d.revoked is null and d.claimed is null for update;
    if not found then return null; end if;
    if device.owner_id is null then return '{"state":"pending"}'::jsonb; end if;
    if coalesce(arg->>'tokenDigest','') = '' then return null; end if;
    update miauboxd_estante.devices d
      set claimed=instant,token_digest=arg->>'tokenDigest',
          token_expires=instant+interval '180 days'
      where d.id=device.id;
    return '{"state":"paired"}'::jsonb;
  when 'device_owner' then
    select * into device from miauboxd_estante.devices d
      where d.token_digest=arg->>'tokenDigest' and d.revoked is null and d.token_expires>instant;
    return to_jsonb(device.owner_id);
  when 'pair_revoke' then
    if owner_id is null then return 'false'::jsonb; end if;
    update miauboxd_estante.devices d set revoked=instant
      where d.id=(arg->>'id')::uuid and d.owner_id=miauboxd_estante_ledger.owner_id
        and d.revoked is null;
    return to_jsonb(found);
  else null;
  end case;
  if owner_id is null then return null; end if;
  if op='reserve' then
    requested := (arg->>'bytes')::integer;
    if requested is null or requested not between 1 and 33554432 then return null; end if;
    -- One bounded global serialization point until a production tenant budget exists.
    perform pg_advisory_xact_lock(3482196031::bigint);
    instant := clock_timestamp();
    update miauboxd_estante.books b set state='removed'
      where b.state='pending' and b.upload_until <= instant;
    -- Seals remain current forever in this namespace. Cap lifetime admission
    -- separately; byte quota never acts as an unbounded seal allowance.
    select count(*) into lifetime_count from miauboxd_estante.books b;
    if lifetime_count>=10000 then return null; end if;
    select count(*) into lifetime_count from miauboxd_estante.books b
      where b.owner_id=miauboxd_estante_ledger.owner_id;
    if lifetime_count>=500 then return null; end if;
    select count(*),coalesce(sum(b.bytes),0) into row_count,total_bytes
      from miauboxd_estante.books b where b.owner_id=miauboxd_estante_ledger.owner_id
        and (b.stage_reconciled_at is null or (b.promotion_digest is not null and b.ready_deleted_at is null));
    if row_count >= 50 or total_bytes+requested>262144000 then return null; end if;
    select coalesce(sum(b.bytes),0) into total_bytes from miauboxd_estante.books b
      where b.stage_reconciled_at is null or (b.promotion_digest is not null and b.ready_deleted_at is null);
    if total_bytes+requested>10737418240 then return null; end if;
    insert into miauboxd_estante.books(owner_id,work_id,title,author,bytes,upload_until)
      values(miauboxd_estante_ledger.owner_id,arg->>'workId',arg->>'title',arg->>'author',requested,instant+interval '5 minutes')
      on conflict do nothing returning * into selected;
    if selected.id is null then return null; end if;
  elsif op='list' then
    cursor_id := (arg->>'cursor')::uuid;
    select coalesce(jsonb_agg(jsonb_build_object('id',b.id,'workId',b.work_id,
      'title',b.title,'author',b.author,'bytes',b.bytes) order by b.id),'[]'::jsonb)
      into result from (select * from miauboxd_estante.books x
        where x.owner_id=miauboxd_estante_ledger.owner_id and x.state='ready'
          and (cursor_id is null or x.id>cursor_id) order by x.id limit 25) b;
    return jsonb_build_object('items',result,'nextCursor',case when jsonb_array_length(result)=25
      then result->24->>'id' else null end);
  else
    target := (arg->>'id')::uuid;
    if op='remove' then
      update miauboxd_estante.books b set state='removed'
        where b.id=target and b.owner_id=miauboxd_estante_ledger.owner_id and b.state<>'removed';
      return to_jsonb(found);
    elsif op='promote_once' then
      if not coalesce(arg->>'version' ~ '^[0-9a-f]{64}$',false) then return 'false'::jsonb; end if;
      update miauboxd_estante.books b set promotion_digest=arg->>'version'
        where b.id=target and b.owner_id=miauboxd_estante_ledger.owner_id
          and b.state='pending' and b.upload_until>instant and b.promotion_digest is null;
      return to_jsonb(found);
    elsif op='ready' then
      if coalesce(arg->>'s3Version','') in ('','null') or length(arg->>'s3Version')>1024
        then return 'false'::jsonb; end if;
      -- Delay/expiry or removal never recovers account visibility.
      update miauboxd_estante.books b set
          state=case when b.state='pending' and b.upload_until>instant then 'ready' else 'removed' end,
          ready_version=arg->>'version', ready_s3_version=arg->>'s3Version'
        where b.id=target and b.owner_id=miauboxd_estante_ledger.owner_id
          and b.promotion_digest=arg->>'version' and b.ready_s3_version is null
        returning * into selected;
      if not found then return 'false'::jsonb; end if;
      return to_jsonb(selected.state='ready');
    end if;
    select * into selected from miauboxd_estante.books b where b.id=target
      and b.owner_id=miauboxd_estante_ledger.owner_id
      and ((op='pending' and b.state='pending' and b.upload_until>instant)
        or (op='readable' and b.state='ready'));
    if not found then return null; end if;
    if op='readable' then return to_jsonb('ready/'||selected.id::text||'/'||selected.ready_version); end if;
  end if;
  return jsonb_build_object('id',selected.id,'workId',selected.work_id,'title',selected.title,
    'author',selected.author,'bytes',selected.bytes,'staging','staging/'||selected.id::text,
    'readyKey','ready/'||selected.id::text);
end; $$;
revoke all on function public.miauboxd_estante_ledger(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.miauboxd_estante_ledger(text,uuid,jsonb) to service_role;
commit;
