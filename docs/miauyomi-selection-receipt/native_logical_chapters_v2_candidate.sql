-- Read-only logical chapter projection, after native public metadata/status.
-- Raw v1 history, catalog rows, links, and receipts remain untouched.
begin;
create function public.miauboxd_miauyomi_chapters_v2(
  p_record_id text, p_incarnation_id text, p_identity jsonb,
  p_expected_revision bigint default null, p_offset integer default 0, p_limit integer default 100,
  p_expected_progress_digest text default null
) returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
 owner_id uuid := miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_miauyomi_chapters_v2');
 saved_generation text;
 active_generation text;
 selected record;
 cat record;
 effective_rev bigint := 0;
 cat_updated_at timestamptz := null;
 result jsonb;
begin
 if p_offset is null or p_offset < 0 or p_limit is null or p_limit not between 1 and 100
    or (p_expected_revision is not null and p_expected_revision < 0)
    or (p_expected_progress_digest is not null and p_expected_progress_digest !~ '^[0-9a-f]{64}$')
    or (p_offset > 0 and (p_expected_revision is null or p_expected_progress_digest is null)) then
   raise invalid_parameter_value;
 end if;
 saved_generation := miauboxd_private.miauyomi_validate_work(owner_id,p_record_id,p_incarnation_id,p_identity);
 active_generation := miauboxd_private.miauyomi_edition_generation(owner_id,p_record_id);

 select l.link_id,
        (l.retired_at is null and active_generation is not null and l.generation = active_generation) as link_active
 into selected
 from miauboxd_private.miauyomi_work_links l
 left join miauboxd_private.miauyomi_link_catalog c using (user_id, link_id)
 where l.user_id = owner_id and l.record_id = p_record_id
   and split_part(l.generation,':',1) = saved_generation
 order by (l.retired_at is null and active_generation is not null and l.generation = active_generation) desc,
          (c.catalog_revision is not null) desc,
          c.updated_at desc nulls last,
          l.retired_at desc nulls first,
          l.link_id
 limit 1;
 if not found then return null; end if;

 select c.catalog_revision, c.total_chapters, c.updated_at into cat
 from miauboxd_private.miauyomi_link_catalog c
 where c.user_id = owner_id and c.link_id = selected.link_id;
 if found then
   effective_rev := cat.catalog_revision;
   cat_updated_at := cat.updated_at;
 end if;

 if p_expected_revision is not null and p_expected_revision <> effective_rev then
   raise sqlstate 'PT409' using message = 'Monitor catalog revision changed';
 end if;

 if effective_rev > 0 then
   with all_reads as materialized (
     select distinct on (r.chapter_key)
       r.chapter_key, r.chapter_label, r.chapter_number, r.recorded_at, r.link_id as event_link_id
     from miauboxd_private.miauyomi_chapter_reads r
     join miauboxd_private.miauyomi_work_links l using (user_id, link_id)
     where l.user_id = owner_id and l.record_id = p_record_id
       and split_part(l.generation,':',1) = saved_generation
     order by r.chapter_key, r.recorded_at desc, r.link_id
   ), merged as materialized (
     select
       c.position,
       c.chapter_key,
       c.chapter_label,
       coalesce(c.chapter_number, r.chapter_number) as chapter_number,
       c.chapter_number as catalog_number,
       (c.imported_read or r.chapter_key is not null) as is_read,
       case
         when r.chapter_key is not null then 'event'
         when c.imported_read then 'imported'
         else 'unread'
       end as read_source,
       r.recorded_at as recorded_at
     from miauboxd_private.miauyomi_catalog_chapters c
     left join all_reads r on r.chapter_key = c.chapter_key
     where c.user_id = owner_id and c.link_id = selected.link_id
       and c.catalog_revision = effective_rev
   ), tagged as materialized (
     select m.*,
       case
         -- Only the typed number of this exact catalog/link is grouping
         -- evidence. Never parse a label or group an absent/unknown number.
         -- Explicit volume/part/extra markers are conservative ambiguity
         -- evidence, so those raw records remain distinct.
         when m.catalog_number between 0 and 1000000000
           and m.chapter_label !~* '(^|[^[:alnum:]_])(vol[.]?|volume|part[.]?|partie|parte|extra|special|especial|bonus|bônus|omake|interlude|prologue|prólogo|epilogue|epílogo|side story)([^[:alnum:]_]|$)'
           and m.chapter_label !~* '(^|[^[:alnum:]_])pt[.]?[[:space:]]*([0-9]+|[ivxlcdm]+)([^[:alnum:]_]|$)'
           and m.chapter_label !~ '(番外|外伝|外傳|특별편|외전)'
           then 'n:' || encode(float8send(
             case when m.catalog_number=0 then 0::double precision else m.catalog_number end),'hex')
         else 'k:' || m.chapter_key
       end as group_identity
     from merged m
   ), groups as materialized (
     select group_identity,
       min(position) as first_position,
       count(*)::integer as variant_count,
       bool_or(is_read) as is_read,
       bool_or(read_source='event') as has_event,
       max(chapter_number) as chapter_number,
       max(recorded_at) as recorded_at
     from tagged group by group_identity
   ), representatives as (
     select distinct on (group_identity) group_identity,chapter_key,chapter_label
     from tagged order by group_identity,position,chapter_key
   ), ordered_groups as materialized (
     select (row_number() over(order by g.first_position,g.group_identity)-1)::integer as position,
       encode(sha256(convert_to(selected.link_id::text||'|'||g.group_identity,'UTF8')),'hex') as group_key,
       case when left(g.group_identity,2)='n:' then 'number' else 'raw' end as grouping,
       g.variant_count,r.chapter_key,r.chapter_label,g.chapter_number,g.is_read,
       case when g.has_event then 'event' when g.is_read then 'imported' else 'unread' end as read_source,
       g.recorded_at
     from groups g join representatives r using(group_identity)
   ), page_rows as (
     select position,group_key,grouping,variant_count,chapter_key,chapter_label,chapter_number,is_read,read_source,recorded_at
     from ordered_groups order by position asc offset p_offset limit p_limit
   ), totals as (
     select count(*)::integer as total_chapters,
       count(*) filter (where is_read)::integer as read_chapters,
       count(*) filter (where not is_read)::integer as unread_chapters,
       coalesce(sum(variant_count),0)::integer as raw_variant_count,
       max(chapter_number) filter (where is_read) as max_chapter_number,
       coalesce(string_agg(jsonb_build_array(
         position,group_key,grouping,variant_count,chapter_key,chapter_label,
         chapter_number,is_read,read_source,extract(epoch from recorded_at)
       )::text,E'\n' order by position),'') as progress_lines
     from ordered_groups
   ), event_digest as (
     select coalesce(string_agg(jsonb_build_array(
       chapter_key,chapter_label,chapter_number,extract(epoch from recorded_at),event_link_id
       )::text,E'\n' order by chapter_key),'') as event_lines
     from all_reads
   ), extra as (
     select
       count(*)::integer as extra_read_count,
       max(r.chapter_number) as extra_max_number
     from all_reads r
     where not exists (select 1 from merged m where m.chapter_key = r.chapter_key)
   ), latest_event as (
     select chapter_label from all_reads order by recorded_at desc, chapter_key limit 1
   )
   select jsonb_build_object(
     'record_id', p_record_id,
     'incarnation_id', p_incarnation_id,
     'link_id', selected.link_id,
     'link_active', selected.link_active,
     'catalog_revision', effective_rev,
     'progress_digest', encode(sha256(convert_to(
        jsonb_build_array(p_record_id,p_incarnation_id,selected.link_id,selected.link_active,
          effective_rev,extract(epoch from cat_updated_at),t.progress_lines,d.event_lines)::text,'UTF8')),'hex'),
     'updated_at', cat_updated_at,
     'offset', p_offset,
     'has_more', (p_offset + (select count(*) from page_rows)) < t.total_chapters,
     'next_offset', case when (p_offset + (select count(*) from page_rows)) < t.total_chapters
       then p_offset + (select count(*) from page_rows) else null end,
     'progress', jsonb_build_object(
       'total_chapters', t.total_chapters,
       'raw_variant_count', t.raw_variant_count,
       'read_chapters', t.read_chapters,
       'unread_chapters', t.unread_chapters,
       'max_chapter_number', greatest(t.max_chapter_number, e.extra_max_number),
       'latest_chapter_label', (select chapter_label from latest_event),
       'extra_read_count', e.extra_read_count
     ),
     'chapters', coalesce((select jsonb_agg(to_jsonb(p) order by position asc) from page_rows p), '[]'::jsonb)
   ) into result
   from totals t cross join extra e cross join event_digest d;
 else
   with all_reads as materialized (
     select distinct on (r.chapter_key)
       r.chapter_key, r.chapter_label, r.chapter_number, r.recorded_at, r.link_id as event_link_id
     from miauboxd_private.miauyomi_chapter_reads r
     join miauboxd_private.miauyomi_work_links l using (user_id, link_id)
     where l.user_id = owner_id and l.record_id = p_record_id
       and split_part(l.generation,':',1) = saved_generation
     order by r.chapter_key, r.recorded_at desc, r.link_id
   ), ordered as materialized (
     select
       (row_number() over (order by recorded_at desc, chapter_key) - 1)::integer as position,
       encode(sha256(convert_to(selected.link_id::text||'|k:'||chapter_key,'UTF8')),'hex') as group_key,
       'raw'::text as grouping, 1::integer as variant_count,
       chapter_key, chapter_label, chapter_number,
       true as is_read, 'event'::text as read_source, recorded_at
     from all_reads
   ), page_rows as (
     select position,group_key,grouping,variant_count,chapter_key,chapter_label,chapter_number,is_read,read_source,recorded_at
     from ordered
     order by position asc
     offset p_offset limit p_limit
   ), totals as (
     select count(*)::integer as total_reads, max(chapter_number) as max_chapter_number,
       coalesce(string_agg(jsonb_build_array(
       chapter_key,chapter_label,chapter_number,extract(epoch from recorded_at),event_link_id
       )::text,E'\n' order by chapter_key),'') as event_lines
     from all_reads
   )
   select jsonb_build_object(
     'record_id', p_record_id,
     'incarnation_id', p_incarnation_id,
     'link_id', selected.link_id,
     'link_active', selected.link_active,
     'catalog_revision', 0,
     'progress_digest', encode(sha256(convert_to(jsonb_build_array(p_record_id,p_incarnation_id,selected.link_id,
       selected.link_active,0,t.event_lines)::text,'UTF8')),'hex'),
     'updated_at', null,
     'offset', p_offset,
     'has_more', (p_offset + (select count(*) from page_rows)) < t.total_reads,
     'next_offset', case when (p_offset + (select count(*) from page_rows)) < t.total_reads
       then p_offset + (select count(*) from page_rows) else null end,
     'progress', jsonb_build_object(
       'total_chapters', t.total_reads,
       'raw_variant_count', t.total_reads,
       'read_chapters', t.total_reads,
       'unread_chapters', 0,
       'max_chapter_number', t.max_chapter_number,
       'latest_chapter_label', (select chapter_label from all_reads order by recorded_at desc, chapter_key limit 1),
       'extra_read_count', 0
     ),
     'chapters', coalesce((select jsonb_agg(to_jsonb(p) order by position asc) from page_rows p), '[]'::jsonb)
   ) into result
   from totals t;
 end if;
 if p_expected_progress_digest is not null
    and result->>'progress_digest' is distinct from p_expected_progress_digest then
   raise sqlstate 'PT409' using message='Monitor chapter progress changed';
 end if;
 return result;
end
$fn$;
grant usage,create on schema public to miauboxd_miauyomi_projection_reader;
alter function public.miauboxd_miauyomi_chapters_v2(text,text,jsonb,bigint,integer,integer,text)
  owner to miauboxd_miauyomi_projection_reader;
revoke create on schema public from miauboxd_miauyomi_projection_reader;
revoke all on function public.miauboxd_miauyomi_chapters_v2(text,text,jsonb,bigint,integer,integer,text)
  from public,anon,service_role;
grant execute on function public.miauboxd_miauyomi_chapters_v2(text,text,jsonb,bigint,integer,integer,text)
  to authenticated;

-- Preserve exact hosted guard, replacing only the single Boxd read route.
do $logical_guard$
declare
 body text:=pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 old_block constant text:=$old$if route = '/rpc/miauboxd_miauyomi_chapters_v1' then$old$;
 new_block constant text:=$new$if route in ('/rpc/miauboxd_miauyomi_chapters_v1','/rpc/miauboxd_miauyomi_chapters_v2') then$new$;
 expected_before constant text:='ef9b50c830e1df12b195fc781ff6530b';
 expected_after constant text:='2848ee8d12e95b6db6ce565e7a826c26';
begin
 if md5(body) is distinct from expected_before
  or (length(body)-length(replace(body,old_block,'')))<>length(old_block)
  or md5(replace(body,old_block,new_block)) is distinct from expected_after
 then raise exception 'Unexpected logical chapter OAuth guard; review manually'; end if;
 execute replace(body,old_block,new_block);
 if md5(pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure)) is distinct from expected_after
 then raise exception 'Logical chapter OAuth guard postflight mismatch'; end if;
end
$logical_guard$;
commit;
