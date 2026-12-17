begin;
-- Use canonical in-app notifications instead of reconstructing follow events.
-- This covers accepted requests and other existing social notices.
create or replace function public.miau_web_push_collect_social()
returns integer language plpgsql security invoker set search_path=''
as $$
declare n integer;
begin
  delete from public.miau_web_push_jobs j
  where j.event_kind='social' and j.state in ('pending','sending')
    and not exists (
      select 1 from public.miauboxd_social_notifications s
      join public.miauboxd_social_profiles p on p.user_id=s.recipient and p.notify_social and not p.moderated
      where j.event_key='notice:'||s.id::text and j.user_id=s.recipient and not s.seen and s.post_id is null
        and not exists(select 1 from public.miauboxd_social_blocks b
          where (b.blocker_id=s.actor and b.blocked_id=s.recipient) or (b.blocker_id=s.recipient and b.blocked_id=s.actor))
    );
  insert into public.miau_web_push_jobs(user_id,app_id,endpoint,event_key,event_kind,due_at,expires_at)
  select d.user_id,d.app_id,d.endpoint,'notice:'||s.id::text,'social',now(),now()+interval '2 hours'
  from public.miauboxd_social_notifications s
  join public.miauboxd_social_profiles p on p.user_id=s.recipient and p.notify_social and not p.moderated
  join public.miau_web_push_devices d on d.user_id=s.recipient and d.app_id='miauboxd'
  where s.created_at>now()-interval '15 minutes' and d.updated_at<=s.created_at and not s.seen and s.post_id is null
    and not exists(select 1 from public.miauboxd_social_blocks b
      where (b.blocker_id=s.actor and b.blocked_id=s.recipient) or (b.blocker_id=s.recipient and b.blocked_id=s.actor))
    and not exists(select 1 from public.miau_web_push_jobs j
      where j.user_id=d.user_id and j.app_id=d.app_id and j.endpoint=d.endpoint and j.event_key='notice:'||s.id::text)
  order by s.created_at asc limit 100
  on conflict(user_id,app_id,endpoint,event_key) do nothing;
  get diagnostics n=row_count;
  return n;
end $$;
revoke all on function public.miau_web_push_collect_social() from public,anon,authenticated;
grant execute on function public.miau_web_push_collect_social() to service_role;
commit;
