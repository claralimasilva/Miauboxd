-- CANDIDATE ONLY: disposable PG17, not an automatic/hosted migration.
-- Requires the existing OAuth registry/guard and the v60 books sidecar.
begin;
-- PG17 role ownership transfer and later patches need the creator's member
-- options. Only the creating administrator receives SET/INHERIT.
set local createrole_self_grant = 'set,inherit';
create role miauboxd_match_reader nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
create role miauboxd_match_consent_writer nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;

create table miauboxd_private.miauyomi_match_consent (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null default false,
  changed_at timestamptz not null default now()
);
alter table miauboxd_private.miauyomi_match_consent enable row level security;
revoke all on miauboxd_private.miauyomi_match_consent from public, anon, authenticated, service_role;

grant usage on schema miau_oauth_private, miauboxd_private to
  miauboxd_match_reader, miauboxd_match_consent_writer;
grant execute on function miauboxd_private.monitor_uid(), miauboxd_private.monitor_jwt(),
  miau_oauth_private.app_allowed(text) to
  miauboxd_match_reader, miauboxd_match_consent_writer;

-- Reader is neither table owner nor a member of authenticated/service_role.
-- It cannot access public.miau_backups or credential backups. Existing
-- authenticated policies and grants are left untouched.
grant select (user_id, app_id, entries) on miauboxd_private.backup_books
  to miauboxd_match_reader;
create policy miauyomi_match_read_own on miauboxd_private.backup_books
  for select to miauboxd_match_reader
  using (user_id = miauboxd_private.monitor_uid() and app_id = 'miauboxd'
    and miauboxd_private.monitor_jwt()->>'client_id' is not null
    and miau_oauth_private.app_allowed('miauyomi')
    and exists (select 1 from miauboxd_private.miauyomi_match_consent c
      where c.user_id=miauboxd_private.monitor_uid() and c.enabled));
grant select on miauboxd_private.miauyomi_match_consent to miauboxd_match_reader;
create policy miauyomi_match_consent_read on miauboxd_private.miauyomi_match_consent
  for select to miauboxd_match_reader
  using (user_id = miauboxd_private.monitor_uid() and miauboxd_private.monitor_jwt()->>'client_id' is not null
    and miau_oauth_private.app_allowed('miauyomi'));

grant select, insert, update on miauboxd_private.miauyomi_match_consent
  to miauboxd_match_consent_writer;
create policy miauyomi_match_consent_writer on miauboxd_private.miauyomi_match_consent
  for all to miauboxd_match_consent_writer
  using (user_id = miauboxd_private.monitor_uid() and miauboxd_private.monitor_jwt()->>'client_id' is not null
    and miau_oauth_private.app_allowed('miauboxd'))
  with check (user_id = miauboxd_private.monitor_uid() and miauboxd_private.monitor_jwt()->>'client_id' is not null
    and miau_oauth_private.app_allowed('miauboxd'));

-- One durable quota row per verified owner, shared by all registered Miauyomi
-- clients. No query strings or client-controlled keys are stored. Revoking and
-- re-enabling consent cannot reset counters; deleting the account cascades.
create table miauboxd_private.miauyomi_match_quota (
  user_id uuid primary key references auth.users(id) on delete cascade,
  minute_start timestamptz not null,
  minute_count integer not null check (minute_count between 1 and 20),
  day_start timestamptz not null,
  day_count integer not null check (day_count between 1 and 100)
);
alter table miauboxd_private.miauyomi_match_quota enable row level security;
revoke all on miauboxd_private.miauyomi_match_quota from public, anon, authenticated, service_role;
grant select, insert, update on miauboxd_private.miauyomi_match_quota to miauboxd_match_reader;
create policy miauyomi_match_quota_own on miauboxd_private.miauyomi_match_quota
  for all to miauboxd_match_reader
  using (user_id=miauboxd_private.monitor_uid() and miauboxd_private.monitor_jwt()->>'client_id' is not null
    and miau_oauth_private.app_allowed('miauyomi'))
  with check (user_id=miauboxd_private.monitor_uid() and miauboxd_private.monitor_jwt()->>'client_id' is not null
    and miau_oauth_private.app_allowed('miauyomi'));

-- Explicit per-owner application consent; not inferred from an OAuth email
-- scope. Only the Miauboxd account settings may enable/revoke it.
create function public.miauboxd_miauyomi_match_consent_v1(p_enabled boolean)
returns boolean language plpgsql volatile security definer set search_path = ''
as $fn$
begin
  if miauboxd_private.monitor_uid() is null or miauboxd_private.monitor_jwt()->>'client_id' is null
     or coalesce(miau_oauth_private.app_allowed('miauboxd'), false) is not true
     or current_setting('request.path', true) is distinct from '/rpc/miauboxd_miauyomi_match_consent_v1'
     or current_setting('request.method', true) is distinct from 'POST' then
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
  if p_enabled is null then raise invalid_parameter_value; end if;
  insert into miauboxd_private.miauyomi_match_consent(user_id, enabled)
  values (miauboxd_private.monitor_uid(), p_enabled)
  on conflict (user_id) do update set enabled=excluded.enabled, changed_at=now();
  return p_enabled;
end
$fn$;

-- One opened work per call: a single known catalog identifier, or one
-- exact title with optional exact author/source. No broad browse or paging.
create function public.miauboxd_miauyomi_match_v1(
  p_ids text[] default null,
  p_title text default null,
  p_author text default null,
  p_source text default null,
  p_limit integer default 5
)
returns table(
  record_id text,
  title text,
  author text,
  source text,
  publisher text,
  language text,
  release_year text,
  external_ids text[],
  more_candidates boolean
)
language plpgsql volatile security definer set search_path = ''
as $fn$
declare
  docs jsonb;
  request_time timestamptz := statement_timestamp();
  ids text[] := coalesce(p_ids, array[]::text[]);
  wanted_title text := nullif(btrim(p_title), '');
  wanted_author text := nullif(btrim(p_author), '');
  wanted_source text := nullif(btrim(p_source), '');
  identity_pattern constant text := '^(anilist:manga|mal:manga|kitsu:manga):[1-9][0-9]{0,11}$';
begin
  if miauboxd_private.monitor_uid() is null or miauboxd_private.monitor_jwt()->>'client_id' is null
     or coalesce(miau_oauth_private.app_allowed('miauyomi'), false) is not true
     or current_setting('request.path', true) is distinct from '/rpc/miauboxd_miauyomi_match_v1'
     or current_setting('request.method', true) is distinct from 'POST' then
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
  if not exists (
    select 1 from miauboxd_private.miauyomi_match_consent c
    where c.user_id=miauboxd_private.monitor_uid() and c.enabled
  ) then raise insufficient_privilege using message = 'Monitor consent required'; end if;
  if p_limit is null or p_limit not between 1 and 5
     or cardinality(ids) > 1 or coalesce(array_ndims(ids),1) <> 1
     or exists (select 1 from unnest(ids) i where i is null or i !~ identity_pattern)
     or (cardinality(ids) = 0 and (wanted_title is null or length(wanted_title) < 3))
     or (cardinality(ids) > 0 and (wanted_title is not null or wanted_author is not null or wanted_source is not null))
     or coalesce(length(p_title),0) > 200
     or coalesce(length(p_author),0) > 160
     or coalesce(length(p_source),0) > 80 then
    raise invalid_parameter_value using message = 'Specify one work';
  end if;
  -- Atomically consume quota before any sidecar read, including zero matches.
  -- Fixed UTC windows, twenty successful calls/minute and one hundred/day.
  -- Old queued statements never rewind a window. UPSERT serializes concurrent
  -- requests on the same row; rejected requests do not alter quota.
  insert into miauboxd_private.miauyomi_match_quota as q
    (user_id, minute_start, minute_count, day_start, day_count)
  values (miauboxd_private.monitor_uid(), date_trunc('minute',request_time,'UTC'), 1,
    date_trunc('day',request_time,'UTC'), 1)
  on conflict (user_id) do update set
    minute_start=greatest(q.minute_start,excluded.minute_start),
    minute_count=case when excluded.minute_start>q.minute_start then 1 else q.minute_count+1 end,
    day_start=greatest(q.day_start,excluded.day_start),
    day_count=case when excluded.day_start>q.day_start then 1 else q.day_count+1 end
  where (excluded.minute_start>q.minute_start or q.minute_count<20)
    and (excluded.day_start>q.day_start or q.day_count<100);
  if not found then
    raise sqlstate 'PT429' using message = 'Monitor lookup quota reached';
  end if;
  -- Exact indexed owner/app lookup; no access to the general snapshot.
  select b.entries into docs from miauboxd_private.backup_books b
  where b.user_id=miauboxd_private.monitor_uid() and b.app_id='miauboxd';
  if not found then return; end if;
  -- Existing v60 upload caps the parent snapshot at 10 MiB. Refuse oversized
  -- or malformed sidecars, don't guess/recover their contents.
  if jsonb_typeof(docs) is distinct from 'array'
     or octet_length(docs::text) > 11534336
     or jsonb_array_length(docs) > 20000 then
    raise invalid_parameter_value using message = 'Monitor snapshot unavailable';
  end if;
  return query
    with entries as (
      select item->'entry' as e
      from jsonb_array_elements(docs) item
      where jsonb_typeof(item->'entry')='object'
        and item->'entry'->>'kind'='book'
        and item->'entry'->>'bookFanfic' is distinct from 'true'
    ), candidates as (
      select e, array(
        select distinct_id.candidate from (
          select distinct candidate
          from unnest(array[e->>'id'] || array(
          select val #>> '{}'
          from jsonb_array_elements(case
            when jsonb_typeof(e->'externalIds')='array'
              then case when jsonb_array_length(e->'externalIds')<=64
                then e->'externalIds' else '[]'::jsonb end
              else '[]'::jsonb end) val
          where jsonb_typeof(val)='string'
        )) candidate
          where candidate ~ identity_pattern
        ) distinct_id
        order by (distinct_id.candidate=any(ids)) desc, distinct_id.candidate
        limit 12
      ) as known_ids
      from entries
      where jsonb_typeof(e->'id')='string'
        and jsonb_typeof(e->'title')='string'
        and length(e->>'id') between 1 and 256
        and length(e->>'title') between 1 and 200
        and (case when jsonb_typeof(e->'externalIds')='array'
              then jsonb_array_length(e->'externalIds')<=64
              else true end)
    ), matches as (
      select e,known_ids from candidates
      where
        (cardinality(ids)>0 and known_ids && ids)
        or (cardinality(ids)=0 and lower(btrim(e->>'title'))=lower(wanted_title)
            and (wanted_author is null or (jsonb_typeof(e->'bookAuthor')='string' and lower(btrim(e->>'bookAuthor'))=lower(wanted_author)))
            and (wanted_source is null or (jsonb_typeof(e->'source')='string' and lower(btrim(e->>'source'))=lower(wanted_source)))
            and (cardinality(known_ids)>0 or
              (jsonb_typeof(e->'platforms')='array' and e->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'])))
      order by e->>'id'
      limit p_limit+1
    )
    select e->>'id', e->>'title',
      case when jsonb_typeof(e->'bookAuthor')='string' and length(e->>'bookAuthor') between 1 and 160 then e->>'bookAuthor' end,
      case when jsonb_typeof(e->'source')='string' and length(e->>'source') between 1 and 80 then e->>'source' end,
      case when jsonb_typeof(e->'bookPublisher')='string' and length(e->>'bookPublisher') between 1 and 160 then e->>'bookPublisher' end,
      case when jsonb_typeof(e->'bookLanguage')='string' and length(e->>'bookLanguage') between 1 and 32 then e->>'bookLanguage' end,
      case when jsonb_typeof(e->'releaseYear')='string' and e->>'releaseYear' ~ '^[0-9]{4}$' then e->>'releaseYear' end,
      known_ids, (select count(*) from matches)>p_limit
    from matches
    order by e->>'id'
    limit p_limit;
end
$fn$;

-- No role membership is granted to login roles. Temporarily grant schema
-- CREATE only to transfer ownership, then remove it before COMMIT.
grant usage, create on schema public to miauboxd_match_reader, miauboxd_match_consent_writer;
alter function public.miauboxd_miauyomi_match_v1(text[],text,text,text,integer)
  owner to miauboxd_match_reader;
alter function public.miauboxd_miauyomi_match_consent_v1(boolean)
  owner to miauboxd_match_consent_writer;
revoke create on schema public from miauboxd_match_reader, miauboxd_match_consent_writer;
revoke all on function public.miauboxd_miauyomi_match_v1(text[],text,text,text,integer),
  public.miauboxd_miauyomi_match_consent_v1(boolean) from public, anon, service_role;
grant execute on function public.miauboxd_miauyomi_match_v1(text[],text,text,text,integer),
  public.miauboxd_miauyomi_match_consent_v1(boolean) to authenticated;

-- Exact guard addition before the legacy no-client bypass. Abort on unknown
-- guard; do not replace the live allowlist or grant access to backup tables.
do $guard$
declare
  body text := pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
  anchor constant text := 'if auth.jwt()->>''client_id'' is null then return; end if;';
  extra constant text := $routes$
  -- MIAUBOXD_MIAUYOMI_MATCH_CANDIDATE_V1
  if route in ('/rpc/miauboxd_miauyomi_match_v1','/rpc/miauboxd_miauyomi_match_consent_v1') then
    if auth.uid() is not null and auth.jwt()->>'client_id' is not null
       and current_setting('request.method', true) = 'POST'
       and ((route='/rpc/miauboxd_miauyomi_match_v1' and miau_oauth_private.app_allowed('miauyomi'))
         or (route='/rpc/miauboxd_miauyomi_match_consent_v1' and miau_oauth_private.app_allowed('miauboxd'))) then
      return;
    end if;
    raise insufficient_privilege using message = 'Monitor permission denied';
  end if;
$routes$;
begin
  if body is null or strpos(body,'MIAUBOXD_MIAUYOMI_MATCH_CANDIDATE_V1')>0
     or (length(body)-length(replace(body,anchor,'')))<>length(anchor)
     or strpos(body,'app_allowed(''miauyomi'')')=0
     or strpos(body,'app_allowed(''miauboxd'')')=0 then
    raise exception 'Unexpected OAuth guard; review manually';
  end if;
  execute replace(body,anchor,extra||anchor);
end
$guard$;
commit;
