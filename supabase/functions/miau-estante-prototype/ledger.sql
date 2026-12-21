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
  ready_version text,
  check (state <> 'ready' or ready_version is not null)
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
  result jsonb;
  instant timestamptz := clock_timestamp();
begin
  case op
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
    update miauboxd_estante.books b set state='removed'
      where b.state='pending' and b.upload_until <= instant;
    select count(*),coalesce(sum(b.bytes),0) into row_count,total_bytes
      from miauboxd_estante.books b where b.owner_id=miauboxd_estante_ledger.owner_id
        and (b.state <> 'removed' or b.upload_until + interval '5 minutes' > instant);
    if row_count >= 50 or total_bytes+requested>262144000 then return null; end if;
    select coalesce(sum(b.bytes),0) into total_bytes from miauboxd_estante.books b
      where b.state <> 'removed' or b.upload_until + interval '5 minutes'>instant;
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
    elsif op='ready' then
      update miauboxd_estante.books b set state='ready',ready_version=arg->>'version'
        where b.id=target and b.owner_id=miauboxd_estante_ledger.owner_id
          and ((b.state='pending' and b.upload_until>instant) or
               (b.state='ready' and b.ready_version=arg->>'version'));
      return to_jsonb(found);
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
