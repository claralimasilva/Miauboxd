-- Extend only the existing Miauboxd OAuth route allowlist.
do $price_guard$
declare definition text; anchor constant text := '''/miauboxd_social_works'''; extra text;
begin
 select pg_get_functiondef('miau_oauth_private.pre_request()'::regprocedure) into definition;
 if position(anchor in definition)=0 or position('miau_oauth_private.app_allowed(''miauboxd'')' in definition)=0 then
   raise exception 'Unexpected OAuth hook; abort';
 end if;
 select string_agg(quote_literal(r), ', ') into extra
 from unnest(array['/miauboxd_price_watches','/miauboxd_price_notices']) r
 where position(quote_literal(r) in definition)=0;
 if extra is not null then execute replace(definition,anchor,anchor||', '||extra); end if;
end $price_guard$;
notify pgrst, 'reload schema';
