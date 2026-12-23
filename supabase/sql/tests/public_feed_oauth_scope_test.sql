-- Run in its own empty database: fixtures, batch 68, a stub of the feed with the
-- real signature, then the hosted scope migration twice.
-- psql -d <empty db> -f supabase/sql/tests/public_feed_oauth_scope_test.sql
\set ON_ERROR_STOP 1
\ir fixtures/batch_68_oauth_fixture.sql
\ir fixtures/pre_request_after_67.sql
\ir ../hosted/batch_68_oauth_current_routes.sql
create function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text)
returns integer language sql stable as $$ select 1 $$;
revoke all on function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text) from public;
grant execute on function public.miauboxd_public_feed_v1(smallint,timestamptz,uuid,integer,uuid,text) to authenticated;
create temp table before_guard as
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) as body;
\ir ../hosted/batch_70_public_feed_oauth_scope.sql
create temp table once_guard as
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) as body;
\ir ../hosted/batch_70_public_feed_oauth_scope.sql
do $t$
declare client text; route text; method text; allowed boolean; expected boolean;
begin
  if (select body from once_guard) is distinct from
    pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) then
    raise exception 'Not idempotent'; end if;
  if (select o.body=b.body from once_guard o,before_guard b) then raise exception 'Nothing added'; end if;
  foreach client in array array['miauboxd','miau-treino','miauyomi','miaugic'] loop
    foreach route in array array['/rpc/miauboxd_public_feed_v1','/rpc/miauboxd_public_feed_v1_x','/rpc/miauboxd_friend_feed_v1'] loop
      foreach method in array array['GET','POST','PATCH','DELETE'] loop
        perform set_config('request.jwt.claims',jsonb_build_object('client_id',client)::text,true),
          set_config('request.path',route,true),set_config('request.method',method,true);
        expected:=client='miauboxd' and method='POST' and route<>'/rpc/miauboxd_public_feed_v1_x';
        begin perform miau_oauth_private.pre_request(); allowed:=true;
        exception when insufficient_privilege then allowed:=false; end;
        if allowed<>expected then raise exception '% % % -> %',client,method,route,allowed; end if;
      end loop;
    end loop;
  end loop;
end $t$;
