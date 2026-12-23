-- Disposable DB test only; rolls back all fixture data.
-- Runs after docs/batch-60/award-books-test.sql and docs/batch-71/award-moderation-candidate.sql.
begin;

insert into public.miauboxd_award_editions(year, rules, opens_at, closes_at, nominees_visible)
values (2198, 'Moderation test', clock_timestamp() + interval '1 hour', clock_timestamp() + interval '2 hours', true);

-- Grant admin exclusively via privileged role.
set local role service_role;
insert into miauboxd_award_private.admins(user_id, note)
values ('00000000-0000-0000-0000-000000000001', 'CI admin fixture');
reset role;

-- Two distinct users suggest the same film, plus a second provider alias, a book, and a rejected film.
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
select public.miauboxd_award_suggest(2198, 'best_film', 'tmdb:movie:77', 'Filme Comunidade');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
select public.miauboxd_award_suggest(2198, 'best_film', 'tmdb:movie:77', 'Filme Comunidade');
select public.miauboxd_award_suggest(2198, 'best_film', 'imdb:tt0000077', 'Filme Comunidade');
select public.miauboxd_award_suggest(2198, 'best_book', 'isbn:9786555657630', 'Livro Comunidade');
select public.miauboxd_award_suggest(2198, 'worst_film', 'tmdb:movie:88', 'Filme Rejeitado');

-- Common user (not admin) must fail closed on all admin RPCs and cannot inspect admin table or other users.
do $common$
begin
  if public.miauboxd_award_is_admin() then
    raise exception 'Common user marked as admin';
  end if;
  begin
    perform public.miauboxd_award_pending_suggestions(2198);
    raise exception 'Common user read pending queue' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.miauboxd_award_moderate_suggestion(2198, 'best_film', 'tmdb:movie:77', 'approved');
    raise exception 'Common user moderated suggestion' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform * from miauboxd_award_private.admins;
    raise exception 'Common user read admins table' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
end $common$;

-- Anonymous JWT must fail closed even with admin sub.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001","is_anonymous":true}', true);
do $anon_jwt$
begin
  if public.miauboxd_award_is_admin() then
    raise exception 'Anonymous account marked as admin';
  end if;
  begin
    perform public.miauboxd_award_pending_suggestions(2198);
    raise exception 'Anonymous account read pending queue' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
end $anon_jwt$;
reset role;

-- Unauthenticated anon role cannot execute moderation RPCs.
set local role anon;
do $anon_role$
begin
  begin
    perform public.miauboxd_award_is_admin();
    raise exception 'Anon executed is_admin' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.miauboxd_award_pending_suggestions(2198);
    raise exception 'Anon executed pending_suggestions' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
  begin
    perform public.miauboxd_award_moderate_suggestion(2198, 'best_film', 'tmdb:movie:77', 'approved');
    raise exception 'Anon executed moderate_suggestion' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
end $anon_role$;
reset role;

-- OAuth pre_request scope check: only POST on the 3 RPCs for an allowed miauboxd client.
insert into auth.oauth_clients(id) values ('11111111-1111-1111-1111-111111111111');
insert into miau_oauth_private.clients(client_id, app_id, enabled)
values ('11111111-1111-1111-1111-111111111111', 'miauboxd', true);
insert into auth.sessions(id, user_id, oauth_client_id, not_after)
values ('22222222-2222-2222-2222-222222222222', '00000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', now() + interval '1 hour');
insert into auth.oauth_consents(client_id, user_id, revoked_at)
values ('11111111-1111-1111-1111-111111111111', '00000000-0000-0000-0000-000000000001', null);

set local role authenticated;
do $oauth_check$
declare
  route text;
  method text;
  allowed boolean;
begin
  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001","client_id":"11111111-1111-1111-1111-111111111111","session_id":"22222222-2222-2222-2222-222222222222"}', true);
  foreach route in array array[
    '/rpc/miauboxd_award_is_admin',
    '/rpc/miauboxd_award_pending_suggestions',
    '/rpc/miauboxd_award_moderate_suggestion'
  ] loop
    foreach method in array array['POST', 'GET'] loop
      perform set_config('request.path', route, true), set_config('request.method', method, true);
      begin
        perform miau_oauth_private.pre_request();
        allowed := true;
      exception when insufficient_privilege then
        allowed := false;
      end;
      if allowed <> (method = 'POST') then
        raise exception 'OAuth route check failed for % %: %', method, route, allowed;
      end if;
    end loop;
  end loop;

  perform set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001","client_id":"99999999-9999-9999-9999-999999999999","session_id":"22222222-2222-2222-2222-222222222222"}', true);
  perform set_config('request.path', '/rpc/miauboxd_award_pending_suggestions', true), set_config('request.method', 'POST', true);
  begin
    perform miau_oauth_private.pre_request();
    raise exception 'Unknown OAuth client allowed' using errcode = 'XX000';
  exception when insufficient_privilege then null; end;
end $oauth_check$;

-- Admin moderation lifecycle: queue aggregation, approval, alias dedupe, book approval, rejection, and open-ballot protection.
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
do $admin$
declare
  queue jsonb;
  res1 jsonb;
  res2 jsonb;
  res_book jsonb;
  res_rej jsonb;
  film_work uuid;
  other_work uuid;
  slate_v3 jsonb;
  slate_v2 jsonb;
begin
  if not public.miauboxd_award_is_admin() then
    raise exception 'Authorized admin not recognized';
  end if;

  queue := public.miauboxd_award_pending_suggestions(2198);
  if (queue->>'year')::integer <> 2198 or (queue->>'can_moderate')::boolean is distinct from true then
    raise exception 'Unexpected queue header: %', queue;
  end if;
  if jsonb_array_length(queue->'items') <> 4 then
    raise exception 'Expected 4 grouped pending items, got %', jsonb_array_length(queue->'items');
  end if;
  -- Ensure no submitter UUIDs are leaked in queue payload.
  if queue::text like '%00000000-0000-0000-0000-00000000000%' then
    raise exception 'Submitter user_id leaked in pending queue';
  end if;
  if not (queue->'items' @> '[{"category":"best_film","catalog_id":"tmdb:movie:77","suggestion_count":2}]') then
    raise exception 'Grouped suggestion count missing';
  end if;

  -- Approve primary film suggestion (resolves both users' suggestions for tmdb:movie:77).
  res1 := public.miauboxd_award_moderate_suggestion(
    2198, 'best_film', 'tmdb:movie:77', 'approved',
    'Filme Comunidade', 2025, 'https://example.invalid/poster.jpg'
  );
  film_work := (res1->>'work_id')::uuid;
  if (res1->>'updated_suggestions')::integer <> 2 or (res1->>'deduplicated')::boolean then
    raise exception 'Unexpected first approval: %', res1;
  end if;

  -- Merge second provider alias (imdb:tt0000077) into the same canonical work.
  res2 := public.miauboxd_award_moderate_suggestion(
    2198, 'best_film', 'imdb:tt0000077', 'approved',
    null, null, null, null, film_work
  );
  if (res2->>'work_id')::uuid <> film_work or (res2->>'deduplicated')::boolean is distinct from true then
    raise exception 'Alias deduplication failed: %', res2;
  end if;

  -- Approve book suggestion and confirm v3 includes it while v2 keeps legacy shape.
  res_book := public.miauboxd_award_moderate_suggestion(
    2198, 'best_book', 'isbn:9786555657630', 'approved',
    'Livro Comunidade', 2024, 'https://example.invalid/book.jpg'
  );
  if (res_book->>'work_id') is null then
    raise exception 'Book approval did not create work';
  end if;

  -- Reject unwanted film suggestion.
  res_rej := public.miauboxd_award_moderate_suggestion(
    2198, 'worst_film', 'tmdb:movie:88', 'rejected'
  );
  if (res_rej->>'decision') <> 'rejected' or (res_rej->>'work_id') is not null then
    raise exception 'Unexpected rejection result: %', res_rej;
  end if;

  -- Verify public v3 slate has merged aliases and books_enabled, while v2 excludes books.
  slate_v3 := public.miauboxd_award_current_v3();
  slate_v2 := public.miauboxd_award_current_v2();
  if (slate_v3->>'books_enabled')::boolean is distinct from true then
    raise exception 'v3 books_enabled should be true';
  end if;
  if not (slate_v3->'nominees' @> jsonb_build_array(jsonb_build_object(
    'work_id', film_work,
    'category', 'best_film',
    'catalog_ids', jsonb_build_array('imdb:tt0000077', 'tmdb:movie:77')
  ))) then
    raise exception 'Merged aliases missing from v3 slate: %', slate_v3;
  end if;
  if not (slate_v3->'nominees' @> '[{"category":"best_book","catalog_ids":["isbn:9786555657630"]}]') then
    raise exception 'Approved book missing from v3 slate';
  end if;
  if slate_v2::text like '%best_book%' then
    raise exception 'Legacy v2 slate leaked book category';
  end if;

  -- Conflicting alias merge must fail closed.
  other_work := (res_book->>'work_id')::uuid;
  perform public.miauboxd_award_suggest(2198, 'worst_film', 'tmdb:movie:77', 'Filme Comunidade');
  begin
    perform public.miauboxd_award_moderate_suggestion(
      2198, 'worst_film', 'tmdb:movie:77', 'approved',
      null, null, null, null, other_work
    );
    raise exception 'Conflicting alias merge accepted' using errcode = 'XX000';
  exception when invalid_parameter_value then null; end;
end $admin$;
reset role;

-- Publish the edition (open ballot), cast a vote, and confirm moderation cannot alter an open ballot.
update public.miauboxd_award_editions set published = true where year = 2198;
alter table public.miauboxd_award_editions disable trigger award_freeze_edition;
update public.miauboxd_award_editions
  set opens_at = clock_timestamp() - interval '1 hour',
      closes_at = clock_timestamp() + interval '1 hour'
where year = 2198;
alter table public.miauboxd_award_editions enable trigger award_freeze_edition;

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000002"}', true);
do $vote$
declare book_work uuid;
begin
  select w.id into strict book_work from public.miauboxd_award_works w where w.year = 2198 and w.kind = 'book' limit 1;
  perform public.miauboxd_award_cast_vote(2198, 'best_book', book_work);
end $vote$;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000001"}', true);
do $frozen$
declare queue jsonb;
begin
  queue := public.miauboxd_award_pending_suggestions(2198);
  if (queue->>'published')::boolean is distinct from true
     or (queue->>'can_moderate')::boolean is distinct from false then
    raise exception 'Open ballot should be read-only for moderation: %', queue;
  end if;
  begin
    perform public.miauboxd_award_moderate_suggestion(2198, 'worst_film', 'tmdb:movie:77', 'approved');
    raise exception 'Published ballot was modified by moderation' using errcode = 'XX000';
  exception when invalid_parameter_value then null; end;
end $frozen$;
reset role;

-- Confirm existing vote was preserved intact.
do $votes_preserved$
begin
  if (select count(*) from public.miauboxd_award_votes where year = 2198 and category_key = 'best_book') <> 1 then
    raise exception 'Existing book vote was lost';
  end if;
end $votes_preserved$;

rollback;
