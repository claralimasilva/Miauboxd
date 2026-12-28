-- Proposed history read only, after hosted_writer_candidate.sql. No activation.
begin;
grant select (chapter_key, chapter_label, recorded_at)
 on miauboxd_private.miauyomi_chapter_reads to miauboxd_miauyomi_projection_reader;
create index miauyomi_history_lookup on miauboxd_private.miauyomi_work_links(user_id,record_id);
create index miauyomi_history_order on miauboxd_private.miauyomi_chapter_reads(user_id,link_id,recorded_at desc,chapter_key);

create function public.miauboxd_miauyomi_history_v1(p_record_id text,p_incarnation_id text,p_identity jsonb)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $fn$
declare
 owner_id uuid := miauboxd_private.lock_miauyomi_progress('miauboxd','miauboxd_miauyomi_history_v1');
 selected_link uuid;
 result jsonb;
begin
 perform miauboxd_private.require_miauyomi_progress(owner_id);
 if p_record_id is null or length(p_record_id) not between 1 and 256
    or p_incarnation_id is null or p_incarnation_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    or jsonb_typeof(p_identity) is distinct from 'array'
    or jsonb_array_length(p_identity) is distinct from 13
    or octet_length(p_identity::text) > 8192 then raise invalid_parameter_value; end if;

 -- Exact own-row identity and current link, not a lookup by title/alias.
 -- Generation NULL (including the private OFF gate) makes this ineligible.
 with eligible as materialized (
   select l.link_id
   from miauboxd_private.miauyomi_work_links l
   join miauboxd_private.miauyomi_match_consent m on m.user_id=l.user_id
   join miauboxd_private.miauyomi_progress_consent p on p.user_id=l.user_id
   cross join lateral miauboxd_private.miauyomi_progress_target(owner_id,p_record_id) t
   where l.user_id=owner_id and l.record_id=p_record_id and m.enabled and p.enabled
     and l.match_epoch=m.epoch and l.progress_epoch=p.epoch
     and l.edition_hash=t.edition_hash and l.generation is not null
     and l.generation=miauboxd_private.miauyomi_edition_generation(owner_id,p_record_id)
   limit 2
 ), matching as materialized (
   select e.link_id from eligible e
   join miauboxd_private.backup_books b on b.user_id=owner_id and b.app_id='miauboxd'
   cross join lateral jsonb_array_elements(case
     when octet_length(b.entries::text)<=11534336 and jsonb_array_length(b.entries)<=20000
     then b.entries else '[]'::jsonb end) item
   where item->'entry'->>'id'=p_record_id
     and item->'entry'->>'incarnation_id'=p_incarnation_id
     and jsonb_build_array(item->'entry'->'id',
       item->'entry'->'incarnation_id',
       item->'entry'->'kind',
       item->'entry'->'title',
       item->'entry'->'bookAuthor',
       item->'entry'->'source',
       item->'entry'->'bookPublisher',
       item->'entry'->'bookLanguage',
       item->'entry'->'releaseYear',
       item->'entry'->'externalIds',
       item->'entry'->'bookIsbn',
       item->'entry'->'bookFanfic',
       item->'entry'->'platforms')=p_identity
   limit 2
 )
 select link_id into selected_link from matching where (select count(*) from matching)=1;
 if not found then raise sqlstate 'PT409' using message='Monitor link unavailable'; end if;

 with bounded as materialized (
   select chapter_key,chapter_label,recorded_at
   from miauboxd_private.miauyomi_chapter_reads
   where user_id=owner_id and link_id=selected_link
   order by recorded_at desc,chapter_key limit 101
 ), visible as (
   select * from bounded order by recorded_at desc,chapter_key limit 100
 )
 select jsonb_build_object('record_id',p_record_id,'incarnation_id',p_incarnation_id,
   'link_id',selected_link,'truncated',(select count(*) from bounded)>100,
   'chapters',coalesce(jsonb_agg(to_jsonb(v) order by recorded_at desc,chapter_key),'[]'::jsonb))
 into result from visible v;
 return result;
end
$fn$;

grant usage,create on schema public to miauboxd_miauyomi_projection_reader;
alter function public.miauboxd_miauyomi_history_v1(text,text,jsonb) owner to miauboxd_miauyomi_projection_reader;
revoke create on schema public from miauboxd_miauyomi_projection_reader;
revoke all on function public.miauboxd_miauyomi_history_v1(text,text,jsonb) from public,anon,service_role;
grant execute on function public.miauboxd_miauyomi_history_v1(text,text,jsonb) to authenticated;
do $guard$
declare body text := pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure);
 anchor constant text := 'if auth.jwt()->>''client_id'' is null then return; end if;';
 route constant text := $routes$
 -- MIAUBOXD_MIAUYOMI_HISTORY_CANDIDATE_V1
 if route='/rpc/miauboxd_miauyomi_history_v1' then
   if auth.uid() is not null and auth.jwt()->>'role'='authenticated'
      and auth.jwt()->>'client_id' is not null
      and current_setting('request.method',true)='POST'
      and miau_oauth_private.app_allowed('miauboxd') then return; end if;
   raise insufficient_privilege using message='Monitor permission denied';
 end if;
 $routes$;
begin
 if strpos(body,'MIAUBOXD_MIAUYOMI_HISTORY_CANDIDATE_V1')>0 or
   (length(body)-length(replace(body,anchor,'')))<>length(anchor)
 then raise exception 'Unexpected OAuth guard; review manually'; end if;
 execute replace(body,anchor,route||anchor);
end
$guard$;
commit;
