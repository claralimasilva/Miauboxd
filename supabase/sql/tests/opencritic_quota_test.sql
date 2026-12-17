-- Exercise actual rolling quota without leaving production-like test rows.
begin;
truncate public.miau_opencritic_usage;
set local role service_role;
do $$
begin
  if not public.miau_opencritic_reserve(true) then raise exception 'first reservation denied'; end if;
  if not public.miau_opencritic_reserve(false) then raise exception 'second reservation denied'; end if;
  if public.miau_opencritic_reserve(false) then raise exception 'burst exceeded'; end if;
  delete from public.miau_opencritic_usage;
  insert into public.miau_opencritic_usage(attempted_at,is_search)
    select now()-interval '2 hours',true from generate_series(1,20);
  if public.miau_opencritic_reserve(true) then raise exception 'daily search limit exceeded'; end if;
  if not public.miau_opencritic_reserve(false) then raise exception 'search cap blocked detail'; end if;
  delete from public.miau_opencritic_usage;
  insert into public.miau_opencritic_usage(attempted_at,is_search)
    select now()-interval '2 hours',false from generate_series(1,180);
  if public.miau_opencritic_reserve(false) then raise exception 'daily request limit exceeded'; end if;
  delete from public.miau_opencritic_usage;
  insert into public.miau_opencritic_usage(attempted_at,is_search)
    select now()-interval '2 days',false from generate_series(1,4096);
  if public.miau_opencritic_reserve(false) then raise exception 'rolling bandwidth budget exceeded'; end if;
end $$;
reset role;
do $$
begin
  if has_function_privilege('authenticated','public.miau_opencritic_reserve(boolean)','execute') or
     has_function_privilege('anon','public.miau_opencritic_reserve(boolean)','execute') then
    raise exception 'quota callable by client';
  end if;
end $$;
rollback;
