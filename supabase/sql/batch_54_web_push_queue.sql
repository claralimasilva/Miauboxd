begin;
create table if not exists public.miau_web_push_jobs (
  job_id bigint generated always as identity primary key,
  user_id uuid not null,
  app_id text not null default 'miauboxd',
  endpoint text not null,
  event_key text not null check(length(event_key) between 1 and 160),
  event_kind text not null check(event_kind in ('episode','reminder','social','test')),
  due_at timestamptz not null,
  expires_at timestamptz not null check(expires_at > due_at),
  state text not null default 'pending' check(state in ('pending','sending','sent','failed')),
  attempts integer not null default 0 check(attempts between 0 and 3),
  lease_until timestamptz,
  claim_id uuid,
  unique(user_id,app_id,endpoint,event_key),
  foreign key(user_id,app_id,endpoint) references public.miau_web_push_devices(user_id,app_id,endpoint) on delete cascade
);
create index if not exists miau_web_push_due_idx on public.miau_web_push_jobs(due_at) where state in ('pending','sending');
alter table public.miau_web_push_jobs enable row level security;
revoke all on public.miau_web_push_jobs from public, anon, authenticated;
grant all on public.miau_web_push_jobs to service_role;
grant usage,select on sequence public.miau_web_push_jobs_job_id_seq to service_role;

create or replace function public.miau_web_push_claim(p_limit integer default 10)
returns table(job_id bigint, user_id uuid, endpoint text, p256dh text, auth_key text, event_kind text, event_key text, claim_id uuid, expires_at timestamptz)
language sql security invoker set search_path = ''
as $$
  with chosen as (
    select j.job_id from public.miau_web_push_jobs j
    where j.due_at <= now() and j.expires_at > now() and j.attempts < 3
      and (j.state = 'pending' or (j.state='sending' and j.lease_until < now()))
    order by j.due_at,j.job_id
    limit greatest(0,least(coalesce(p_limit,10),10))
    for update skip locked
  ), claimed as (
    update public.miau_web_push_jobs j set state='sending', attempts=j.attempts+1,
      lease_until=now()+interval '3 minutes',claim_id=gen_random_uuid()
    from chosen c where j.job_id=c.job_id returning j.*
  )
  select c.job_id,c.user_id,c.endpoint,d.p256dh,d.auth_key,c.event_kind,c.event_key,c.claim_id,c.expires_at
    from claimed c join public.miau_web_push_devices d using(user_id,app_id,endpoint)
$$;
revoke all on function public.miau_web_push_claim(integer) from public,anon,authenticated;
grant execute on function public.miau_web_push_claim(integer) to service_role;

create or replace function public.miau_web_push_finish(p_job bigint,p_claim uuid,p_result text)
returns boolean language plpgsql security invoker set search_path=''
as $$
begin
  if p_result not in ('sent','retry','failed') then return false; end if;
  update public.miau_web_push_jobs
  set state=case when p_result='sent' then 'sent' when p_result='retry' and attempts<3 and expires_at>now()+interval '5 minutes' then 'pending' else 'failed' end,
    due_at=case when p_result='retry' and attempts<3 and expires_at>now()+interval '5 minutes' then now()+interval '5 minutes' else due_at end,
    lease_until=null,claim_id=null
  where job_id=p_job and claim_id=p_claim and state='sending';
  return found;
end $$;
revoke all on function public.miau_web_push_finish(bigint,uuid,text) from public,anon,authenticated;
grant execute on function public.miau_web_push_finish(bigint,uuid,text) to service_role;
commit;
