-- Run after welcome-follow-suggestions.sql in the shared project.
-- Review pre_request first: only the exact Miauboxd OAuth allowlist is extended.
begin;
do $welcome_oauth$
declare
  body text;
  routes text;
  anchor constant text := '''/rpc/miauboxd_social_review_summary''';
  added constant text := '''/rpc/miauboxd_welcome_suggestions''';
begin
  select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure)
  into strict body;
  routes := substring(regexp_replace(body, '[[:space:]]+', ' ', 'g') from
    $pattern$if not miau_oauth_private\.app_allowed\('miauboxd'\) or coalesce\(route, ''\) not in \(([^)]*)\) then$pattern$);
  if routes is null or strpos(routes, anchor) = 0
      or length(body) - length(replace(body, anchor, '')) <> length(anchor)
      or (strpos(body, added) > 0 and strpos(routes, added) = 0) then
    raise exception 'Unexpected Miauboxd OAuth route guard; no changes made';
  end if;
  if strpos(routes, added) = 0 then
    execute replace(body, anchor, anchor || ', ' || added);
  end if;
end
$welcome_oauth$;
commit;
