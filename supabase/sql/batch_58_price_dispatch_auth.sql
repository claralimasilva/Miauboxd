-- Dedicated price worker credential. Do not reuse the service-role key or
-- the social dispatcher token in pg_cron. No automatic schedule here.
begin;
create table public.miauboxd_price_dispatch_config (
  singleton boolean primary key default true check (singleton),
  token_hash bytea not null,
  enabled boolean not null default false,
  probe_used boolean not null default false
);
alter table public.miauboxd_price_dispatch_config enable row level security;
revoke all on public.miauboxd_price_dispatch_config from public,anon,authenticated;
grant all on public.miauboxd_price_dispatch_config to service_role;

do $init$
declare token text;
begin
  token := encode(extensions.gen_random_bytes(32),'hex');
  perform vault.create_secret(token,'miauboxd_price_dispatch_token','Private Miauboxd price worker credential');
  insert into public.miauboxd_price_dispatch_config(singleton,token_hash)
  values(true,extensions.digest(token,'sha256'));
end $init$;

create or replace function public.miauboxd_price_job_authorize(p_token text,p_probe boolean)
returns boolean language plpgsql security invoker set search_path='' as $$
begin
  if p_token is null or p_token !~ '^[a-f0-9]{64}$' or p_probe is null then return false; end if;
  if p_probe then
    update public.miauboxd_price_dispatch_config
       set probe_used=true
     where singleton and not probe_used
       and token_hash=extensions.digest(p_token,'sha256');
    return found;
  end if;
  return exists (select 1 from public.miauboxd_price_dispatch_config
    where singleton and enabled and token_hash=extensions.digest(p_token,'sha256'));
end
$$;
revoke all on function public.miauboxd_price_job_authorize(text,boolean) from public,anon,authenticated;
grant execute on function public.miauboxd_price_job_authorize(text,boolean) to service_role;
notify pgrst,'reload schema';
commit;
