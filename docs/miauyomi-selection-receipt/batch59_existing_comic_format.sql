-- Batch 59 #280. Reviewed candidate, not automatically deployed.
-- Keep raw edition identity, attachment keys, saved generations and all grants.
begin;
create function miauboxd_private.monitor_comic_format(entry jsonb)
returns boolean language plpgsql immutable security invoker set search_path='' as $fn$
declare formats text[]; subjects text[]; subject text; part text;
begin
 if entry->>'kind' is distinct from 'book' or entry->>'bookFanfic'='true' then return false; end if;
 -- Preserve the previously accepted canonical formats, including existing links.
 if jsonb_typeof(entry->'platforms')='array' and entry->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'] then return true; end if;
 select coalesce(array_agg(lower(btrim(regexp_replace(value#>>'{}','[[:space:]]+',' ','g')))),array[]::text[])
 into formats from jsonb_array_elements(case when jsonb_typeof(entry->'platforms')='array' then entry->'platforms' else '[]'::jsonb end) value
 where jsonb_typeof(value)='string';
 if formats && array['light novel','novel','romance leve'] then return false; end if;
 if formats && array['mangá','manga','mangas','mangás','manhwa','manhwas','manhua','manhuas','webtoon','webtoons','graphic novel','graphic novels','comic books, strips, etc','comic books, strips, etc.','comics & graphic novels','comics and graphic novels','quadrinhos e graphic novels','bandes dessinées et romans graphiques','bandes dessinees et romans graphiques','histórias em quadrinhos','historias em quadrinhos','hq','hqs','bandes dessinées','bande dessinée','bandes dessinees','bande dessinee','romans graphiques','roman graphique','comics','quadrinhos','one-shot','doujinshi','oel'] then return true; end if;
 select coalesce(array_agg(lower(btrim(regexp_replace(value#>>'{}','[[:space:]]+',' ','g')))),array[]::text[])
 into subjects from jsonb_array_elements(case when jsonb_typeof(entry->'genres')='array' then entry->'genres' else '[]'::jsonb end) value
 where jsonb_typeof(value)='string';
 foreach subject in array subjects loop
   foreach part in array regexp_split_to_array(subject,'[[:space:]]*(/|--|—|–)[[:space:]]*') loop
     if part=any(array['light novel','novel','romance leve','history and criticism','history & criticism','literary criticism','criticism','study and teaching','história e crítica','historia e critica','crítica literária','critica literaria','crítica','critica','estudo e ensino','how to draw','como desenhar','art techniques','histoire et critique','étude et enseignement','etude et enseignement','techniques de dessin','critique littéraire']) then return false; end if;
   end loop;
 end loop;
 foreach subject in array subjects loop
   if btrim(split_part(subject,'/',1))=any(array['graphic novel','graphic novels','comic books, strips, etc','comic books, strips, etc.','comics & graphic novels','comics and graphic novels','quadrinhos e graphic novels','bandes dessinées et romans graphiques','bandes dessinees et romans graphiques','histórias em quadrinhos','historias em quadrinhos','hq','hqs','bandes dessinées','bande dessinée','bandes dessinees','bande dessinee','romans graphiques','roman graphique']) then return true; end if;
 end loop;
 return false;
end $fn$;
revoke all on function miauboxd_private.monitor_comic_format(jsonb) from public,anon,authenticated,service_role;
grant execute on function miauboxd_private.monitor_comic_format(jsonb) to
 miauboxd_match_reader,miauboxd_miauyomi_progress_writer,miauboxd_miauyomi_projection_reader,
 miauboxd_miauyomi_consent_writer,miauboxd_native_add_writer;

-- Patch only the three format predicates; reject unexpected definitions.
-- CREATE OR REPLACE retains ownership/ACL and the existing OAuth, session,
-- consent, receipt, CAS, quotas, identity and RLS checks.
do $patch$
declare signature text; old_predicate text; new_predicate text; definition text;
begin
 for signature,old_predicate,new_predicate in values
 ('public.miauboxd_miauyomi_match_v1(text[],text,text,text,integer)',
 $old$(jsonb_typeof(e->'platforms')='array' and e->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'])$old$,
 'miauboxd_private.monitor_comic_format(e)'),
 ('miauboxd_private.miauyomi_progress_target(uuid,text)',
 $old$coalesce(
    jsonb_typeof(entry->'platforms') = 'array'
    and entry->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'], false
  )$old$,
 'miauboxd_private.monitor_comic_format(entry)'),
 ('public.miauboxd_miauyomi_prepare_add_v1(text,uuid,jsonb,boolean,boolean)',
 $old$coalesce(x->'entry'->'platforms' ?| array['Mangá','Manhwa','Manhua','Webtoon','HQ','Quadrinhos'],false)$old$,
 'miauboxd_private.monitor_comic_format(x->''entry'')')
 loop
   select pg_get_functiondef(signature::regprocedure) into strict definition;
   if (length(definition)-length(replace(definition,old_predicate,'')))<>length(old_predicate) then
     raise exception 'Unexpected comic predicate in %; stop',signature;
   end if;
   execute replace(definition,old_predicate,new_predicate);
 end loop;
end $patch$;
notify pgrst,'reload schema';
commit;
