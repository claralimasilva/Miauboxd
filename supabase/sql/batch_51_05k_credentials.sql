begin;
create table public.miauboxd_credential_backups (
 user_id uuid primary key default auth.uid(),
 app_id text not null default 'miauboxd' check(app_id='miauboxd'),
 revision integer not null default 1 check(revision>0),
 payload jsonb not null check(jsonb_typeof(payload)='object' and octet_length(payload::text)<=160000),
 foreign key(user_id,app_id) references public.miau_backups(user_id,app_id) on delete cascade
);
alter table public.miauboxd_credential_backups enable row level security;
revoke all on public.miauboxd_credential_backups from public,anon,authenticated;
grant select,insert(payload),update(payload) on public.miauboxd_credential_backups to authenticated;
create policy credential_owner_read on public.miauboxd_credential_backups for select to authenticated using(user_id=(select auth.uid()));
create policy credential_owner_insert on public.miauboxd_credential_backups for insert to authenticated with check(user_id=(select auth.uid()));
create policy credential_owner_update on public.miauboxd_credential_backups for update to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create function miauboxd_private.validate_credential_backup() returns trigger language plpgsql security invoker set search_path=''
as $fn$
begin
 if exists(select 1 from jsonb_each(new.payload) as item(k,v)
   where k not in ('omdb','rawg','tmdb','steam_api_key','steam_id','psn_access_token','psn_authorization_v1','igdb_client_id','igdb_client_secret')
   or jsonb_typeof(v)<>'string' or char_length(v#>>'{}') not between 1 and 16384)
 then raise exception 'Invalid credential backup' using errcode='22023'; end if;
 if tg_op='UPDATE' then new.revision=old.revision+1; end if;
 return new;
end;
$fn$;
revoke all on function miauboxd_private.validate_credential_backup() from public,anon,authenticated;
create trigger miauboxd_validate_credential_backup before insert or update on public.miauboxd_credential_backups
 for each row execute function miauboxd_private.validate_credential_backup();
commit;
