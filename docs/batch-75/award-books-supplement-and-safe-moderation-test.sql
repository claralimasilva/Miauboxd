-- Disposable DB test only; rolls back all fixture data.
-- Runs after docs/batch-71/award-moderation-test.sql and
-- docs/batch-75/award-books-supplement-and-safe-moderation-candidate.sql.
begin;

-- Prepare a draft edition with approved non-book nominees + pending non-book suggestions,
-- then publish and open voting, recording an existing user vote before testing batch 75.
insert into public.miauboxd_award_editions(year, rules, opens_at, closes_at, nominees_visible)
values (2199, 'Supplement test', clock_timestamp() + interval '1 second', clock_timestamp() + interval '2 hours', true);

set local role service_role;
insert into miauboxd_award_private.admins(user_id, note)
values ('00000000-0000-0000-0000-000000000001', 'CI admin fixture')
on conflict (user_id) do nothing;
reset role;

do $seed$
declare
  v_film_id uuid;
begin
  insert into public.miauboxd_award_works(year, kind, title, release_date, poster_url, evidence_url)
  values (2199, 'film', 'Filme Ja Aprovado', date '2026-01-01', 'https://image.tmdb.org/t/p/w342/a.jpg', 'https://www.themoviedb.org/movie/100')
  returning id into v_film_id;

  insert into public.miauboxd_award_work_aliases(work_id, year, kind, catalog_id)
  values (v_film_id, 2199, 'film', 'tmdb:movie:100');

  insert into public.miauboxd_award_nominees(year, category_key, kind, work_id, moderation, origin)
  values (2199, 'best_film', 'film', v_film_id, 'approved', 'award');
end $seed$;

-- Two pending non-book suggestions arrive before publication (one alias duplicate, one to reject).
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
select public.miauboxd_award_suggest(2199, 'best_film', 'imdb:tt0000100', 'Filme Ja Aprovado');
select public.miauboxd_award_suggest(2199, 'best_film', 'tmdb:movie:999', 'Filme Novo Bloqueado');
reset role;

-- Publish and open the 2199 edition (bypassing opens_at wait by setting opens_at slightly in past after publish).
update public.miauboxd_award_editions set published = true where year = 2199;
alter table public.miauboxd_award_editions disable trigger award_freeze_edition;
update public.miauboxd_award_editions set opens_at = clock_timestamp() - interval '1 minute' where year = 2199;
alter table public.miauboxd_award_editions enable trigger award_freeze_edition;

-- Record an existing community vote in best_film that MUST remain intact throughout.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
do $vote_before$
declare
  v_film_id uuid;
begin
  select id into v_film_id from public.miauboxd_award_works where year = 2199 and title = 'Filme Ja Aprovado';
  perform public.miauboxd_award_cast_vote(2199, 'best_film', v_film_id);
end $vote_before$;

-- 1) Non-admin fails closed on supplement RPCs and safe moderation.
do $non_admin$
begin
  begin
    perform public.miauboxd_award_start_books_supplement(2199);
    raise exception 'Non-admin started supplement' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.miauboxd_award_open_books_supplement(2199);
    raise exception 'Non-admin opened supplement' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.miauboxd_award_moderate_suggestion(2199, 'best_film', 'tmdb:movie:999', 'rejected');
    raise exception 'Non-admin rejected suggestion' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
end $non_admin$;

-- 2) Admin moderates frozen ballot safely:
--    * Cannot approve a new non-book nominee.
--    * Can reject a pending non-book suggestion.
--    * Can link_alias to an already-approved nominee without changing nominees/votes.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
do $safe_mod$
declare
  v_film_id uuid;
  v_res jsonb;
  v_nominees_before integer;
  v_votes_before integer;
begin
  select id into v_film_id from public.miauboxd_award_works where year = 2199 and title = 'Filme Ja Aprovado';
  select count(*) into v_nominees_before from public.miauboxd_award_nominees where year = 2199;
  select count(*) into v_votes_before from public.miauboxd_award_votes where year = 2199;

  begin
    perform public.miauboxd_award_moderate_suggestion(2199, 'best_film', 'tmdb:movie:999', 'approved', 'Filme Novo Bloqueado', 2026);
    raise exception 'Approved new nominee on frozen ballot' using errcode = 'XX000';
  exception when invalid_parameter_value then null; end;

  v_res := public.miauboxd_award_moderate_suggestion(2199, 'best_film', 'tmdb:movie:999', 'rejected');
  if v_res->>'decision' <> 'rejected' then raise exception 'Expected rejected'; end if;

  v_res := public.miauboxd_award_moderate_suggestion(2199, 'best_film', 'imdb:tt0000100', 'link_alias', null, null, null, null, v_film_id);
  if v_res->>'decision' <> 'link_alias' or (v_res->>'work_id')::uuid <> v_film_id then
    raise exception 'Expected link_alias to approved film';
  end if;

  if (select count(*) from public.miauboxd_award_nominees where year = 2199) <> v_nominees_before then
    raise exception 'Safe moderation altered nominee count';
  end if;
  if (select count(*) from public.miauboxd_award_votes where year = 2199) <> v_votes_before then
    raise exception 'Safe moderation altered existing votes';
  end if;
  if not exists (
    select 1 from public.miauboxd_award_work_aliases
    where year = 2199 and kind = 'film' and work_id = v_film_id and catalog_id = 'imdb:tt0000100'
  ) then
    raise exception 'Alias was not linked';
  end if;
end $safe_mod$;

-- 3) Admin starts book supplement -> state='collecting', books_enabled=false, book_nominations_open=true.
do $start_sup$
declare
  v_res jsonb;
  v_cur jsonb;
begin
  v_res := public.miauboxd_award_start_books_supplement(2199);
  if v_res->>'books_supplement_state' <> 'collecting' then
    raise exception 'Expected collecting state';
  end if;
  v_cur := public.miauboxd_award_current_v3();
  if (v_cur->>'books_enabled')::boolean <> false
    or (v_cur->>'book_nominations_open')::boolean <> true
    or v_cur->>'books_supplement_state' <> 'collecting' then
    raise exception 'Unexpected current_v3 during collecting: %', v_cur;
  end if;
end $start_sup$;

-- 4) Regular user can suggest books in best_book/worst_book during collecting, but NOT non-books.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
select public.miauboxd_award_suggest(2199, 'best_book', 'isbn:9786555657630', 'Livro Bom 1');
select public.miauboxd_award_suggest(2199, 'best_book', 'isbn:9786555657631', 'Livro Bom 2');
select public.miauboxd_award_suggest(2199, 'worst_book', 'isbn:9786555657632', 'Livro Ruim 1');
select public.miauboxd_award_suggest(2199, 'worst_book', 'isbn:9786555657633', 'Livro Ruim 2');
do $no_nonbook$
begin
  begin
    perform public.miauboxd_award_suggest(2199, 'best_film', 'tmdb:movie:555', 'Nao Deve Entrar');
    raise exception 'Allowed non-book suggestion during book supplement' using errcode = 'XX000';
  exception when invalid_parameter_value then null; end;
end $no_nonbook$;

-- 5) Admin approves 1 book per category -> open_books_supplement MUST fail (< 2 per category).
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
select public.miauboxd_award_moderate_suggestion(2199, 'best_book', 'isbn:9786555657630', 'approved', 'Livro Bom 1', 2026);
select public.miauboxd_award_moderate_suggestion(2199, 'worst_book', 'isbn:9786555657632', 'approved', 'Livro Ruim 1', 2026);
do $need_two$
begin
  begin
    perform public.miauboxd_award_open_books_supplement(2199);
    raise exception 'Opened supplement with fewer than 2 books per category' using errcode = 'XX000';
  exception when invalid_parameter_value then null; end;
end $need_two$;

-- Voting on best_book is still blocked while state='collecting'.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
do $no_vote_collecting$
declare
  v_book_id uuid;
begin
  select id into v_book_id from public.miauboxd_award_works where year = 2199 and title = 'Livro Bom 1';
  begin
    perform public.miauboxd_award_cast_vote(2199, 'best_book', v_book_id);
    raise exception 'Allowed book vote while collecting' using errcode = 'XX000';
  exception when invalid_parameter_value then null; end;
end $no_vote_collecting$;

-- 6) Approve 2nd book in both categories -> open_books_supplement succeeds!
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
select public.miauboxd_award_moderate_suggestion(2199, 'best_book', 'isbn:9786555657631', 'approved', 'Livro Bom 2', 2026);
select public.miauboxd_award_moderate_suggestion(2199, 'worst_book', 'isbn:9786555657633', 'approved', 'Livro Ruim 2', 2026);
do $open_ok$
declare
  v_res jsonb;
  v_cur jsonb;
  v_v2 jsonb;
begin
  v_res := public.miauboxd_award_open_books_supplement(2199);
  if v_res->>'books_supplement_state' <> 'open'
    or (v_res->>'best_book_approved_count')::integer <> 2
    or (v_res->>'worst_book_approved_count')::integer <> 2 then
    raise exception 'Unexpected open result: %', v_res;
  end if;
  v_cur := public.miauboxd_award_current_v3();
  if (v_cur->>'books_enabled')::boolean <> true
    or (v_cur->>'book_nominations_open')::boolean <> false
    or v_cur->>'books_supplement_state' <> 'open'
    or jsonb_array_length(v_cur->'nominees') <> 5 then
    raise exception 'Unexpected current_v3 after open: %', v_cur;
  end if;
  -- Legacy v2 still hides books so older APKs never break.
  v_v2 := public.miauboxd_award_current_v2();
  if jsonb_array_length(v_v2->'nominees') <> 1 then
    raise exception 'Legacy v2 leaked book nominees: %', v_v2;
  end if;
end $open_ok$;

-- 7) User can now vote in best_book, and original best_film vote is untouched.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
do $vote_after$
declare
  v_book_id uuid;
  v_film_id uuid;
begin
  select id into v_book_id from public.miauboxd_award_works where year = 2199 and title = 'Livro Bom 1';
  select id into v_film_id from public.miauboxd_award_works where year = 2199 and title = 'Filme Ja Aprovado';
  perform public.miauboxd_award_cast_vote(2199, 'best_book', v_book_id);
  if not exists (
    select 1 from public.miauboxd_award_votes
    where year = 2199 and category_key = 'best_film' and work_id = v_film_id
  ) then
    raise exception 'Original non-book vote was lost';
  end if;
end $vote_after$;

-- 8) OAuth pre-request hook accepts POST on new supplement RPCs only for miauboxd.
reset role;
insert into auth.oauth_clients(id) values ('11111111-1111-1111-1111-111111111112') on conflict do nothing;
insert into miau_oauth_private.clients(client_id, app_id, enabled)
values ('11111111-1111-1111-1111-111111111112', 'miauboxd', true) on conflict do nothing;
insert into auth.sessions(id, user_id, oauth_client_id, not_after)
values ('22222222-2222-2222-2222-222222222223', '00000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111112', now() + interval '1 hour')
on conflict do nothing;
insert into auth.oauth_consents(client_id, user_id, revoked_at)
values ('11111111-1111-1111-1111-111111111112', '00000000-0000-0000-0000-000000000001', null)
on conflict do nothing;

set local role authenticated;
do $oauth_sup$
declare
  route text;
  method text;
  allowed boolean;
begin
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001","client_id":"11111111-1111-1111-1111-111111111112","session_id":"22222222-2222-2222-2222-222222222223"}', true);
  foreach route in array array[
    '/rpc/miauboxd_award_start_books_supplement',
    '/rpc/miauboxd_award_open_books_supplement'
  ] loop
    foreach method in array array['POST', 'GET'] loop
      perform set_config('request.path', route, true), set_config('request.method', method, true);
      begin
        perform miau_oauth_private.pre_request();
        allowed := true;
      exception when insufficient_privilege then
        allowed := false;
      end;
      if method = 'POST' and not allowed then
        raise exception 'OAuth blocked POST on %', route;
      end if;
      if method = 'GET' and allowed then
        raise exception 'OAuth allowed GET on %', route;
      end if;
    end loop;
  end loop;
end $oauth_sup$;
reset role;

rollback;
