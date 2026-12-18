begin;
set local role service_role;
do $t$
begin
 if public.miau_ggdeals_reserve(null) then raise exception 'Null accepted'; end if;
 for i in 1..80 loop
  if not public.miau_ggdeals_reserve(true) then raise exception 'Premature minute limit'; end if;
 end loop;
 if public.miau_ggdeals_reserve(false) then raise exception 'Minute limit exceeded'; end if;
end $t$;
reset role;
-- Age records within the current hour; guests still have their own hourly cap.
update public.miau_ggdeals_usage set attempted_at=now()-interval '2 minutes';
set local role service_role;
do $t$
begin
 if public.miau_ggdeals_reserve(true) then raise exception 'Guest limit exceeded'; end if;
 if not public.miau_ggdeals_reserve(false) then raise exception 'Guest quota blocked account'; end if;
end $t$;
reset role;
do $t$ begin
 if has_function_privilege('authenticated','public.miau_ggdeals_reserve(boolean)','execute') or
 has_function_privilege('anon','public.miau_ggdeals_reserve(boolean)','execute') then raise exception 'Public quota mutation'; end if;
end $t$;
rollback;
