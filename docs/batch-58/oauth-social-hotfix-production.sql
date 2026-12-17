-- Production hotfix applied 2026-12-17: OAuth profiles, reviews and community.
-- Keep existing client/session/consent checks, exact routes and RLS.
-- Safe to rerun on the shared production database after reviewing registry.
do $hotfix$
declare body text; anchor constant text := '''/rpc/miauboxd_social_review_summary'''; extra text; t text; changed int;
begin
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into body;
  if position(anchor in body)=0 or position('miau_oauth_private.app_allowed(''miauboxd'')' in body)=0 then raise exception 'Unexpected OAuth hook; abort'; end if;
  select string_agg(quote_literal(r), ', ') into extra from unnest(array[
    '/rpc/miauboxd_social_review_interaction_summary',
    '/miauboxd_community_posts','/miauboxd_community_likes','/miauboxd_community_replies','/miauboxd_community_spoiler_flags',
    '/rpc/miauboxd_community_interaction_summary',
    '/rpc/miauboxd_inbox_status','/rpc/miauboxd_weekly_digest_preference','/rpc/miauboxd_weekly_digest_read'
  ]) r where position(quote_literal(r) in body)=0;
  if extra is not null then execute replace(body,anchor,anchor||', '||extra); end if;
  foreach t in array array['miauboxd_community_posts','miauboxd_community_likes','miauboxd_community_replies','miauboxd_community_spoiler_flags','miauboxd_weekly_digest'] loop
    if not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname=t and c.relrowsecurity) then raise exception 'Missing RLS on %',t; end if;
    if not exists(select 1 from pg_policies where schemaname='public' and tablename=t and policyname='miau_oauth_pilot_guard') then
      execute format('create policy miau_oauth_pilot_guard on public.%I as restrictive for all to authenticated using ((select miau_oauth_private.app_allowed(''miauboxd''))) with check ((select miau_oauth_private.app_allowed(''miauboxd'')))',t);
    end if;
  end loop;
  if (select count(*) from miau_oauth_private.clients c join auth.oauth_clients a on a.id=c.client_id where c.app_id='miauboxd' and a.deleted_at is null and a.client_name='Miauboxd')<>1 then raise exception 'Unexpected client registry'; end if;
  update miau_oauth_private.clients c set enabled=true from auth.oauth_clients a where c.client_id=a.id and c.app_id='miauboxd' and a.deleted_at is null and a.client_name='Miauboxd';
  get diagnostics changed = row_count;
  if changed<>1 then raise exception 'Unexpected client update'; end if;
end $hotfix$;
notify pgrst,'reload schema';
