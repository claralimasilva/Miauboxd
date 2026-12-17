begin;
alter table public.miau_web_push_jobs add column if not exists destination text not null default './' check(length(destination)<=256);
create or replace function public.miau_web_push_replace_schedule(
  p_user uuid,p_endpoint text,p_kind text,p_events jsonb
) returns integer language plpgsql security invoker set search_path=''
as $$
declare n integer;
begin
  if p_kind not in ('episode','reminder') or jsonb_typeof(p_events) <> 'array'
      or jsonb_array_length(p_events)>100 then raise exception 'invalid schedule'; end if;
  perform 1 from public.miau_web_push_devices
    where user_id=p_user and app_id='miauboxd' and endpoint=p_endpoint for update;
  if not found then raise exception 'device not registered'; end if;
  if exists(select 1 from jsonb_to_recordset(p_events) as x(event_key text,due_at timestamptz,destination text)
    where event_key is null or event_key !~ '^[a-f0-9]{64}$' or due_at is null
      or length(coalesce(destination,'./'))>256
      or due_at<now()-interval '5 minutes' or due_at>now()+interval '30 days') then
    raise exception 'invalid event';
  end if;
  delete from public.miau_web_push_jobs j where j.user_id=p_user and j.app_id='miauboxd'
    and j.endpoint=p_endpoint and j.event_kind=p_kind and j.state in ('pending','sending')
    and j.due_at>now() and not exists(
      select 1 from jsonb_to_recordset(p_events) as x(event_key text,due_at timestamptz,destination text)
        where x.event_key=j.event_key);
  insert into public.miau_web_push_jobs(user_id,app_id,endpoint,event_key,event_kind,due_at,expires_at,destination)
    select p_user,'miauboxd',p_endpoint,x.event_key,p_kind,x.due_at,x.due_at+interval '6 hours',coalesce(x.destination,'./')
    from jsonb_to_recordset(p_events) as x(event_key text,due_at timestamptz,destination text)
    on conflict(user_id,app_id,endpoint,event_key) do update
      set due_at=excluded.due_at,expires_at=excluded.expires_at,destination=excluded.destination
      where miau_web_push_jobs.state='pending' and miau_web_push_jobs.attempts=0;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miau_web_push_replace_schedule(uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.miau_web_push_replace_schedule(uuid,text,text,jsonb) to service_role;

commit;
