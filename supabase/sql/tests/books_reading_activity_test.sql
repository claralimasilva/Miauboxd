-- Run in local development only after all normal schema and auth fixtures.
begin;
set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set is_private=false,share_library=true,share_progress=true,share_activity=true;
do $t$
declare
  k text := repeat('a',64);
  p jsonb := jsonb_build_array(jsonb_build_object('work_key',k,'kind',4,'status',1,'favorite',false,'title','Synthetic book','catalog_id','isbn:9780140449136','platform',0));
  r1 uuid := '10000000-0000-0000-0000-000000000001';
  r2 uuid := '10000000-0000-0000-0000-000000000002';
  r3 uuid := '10000000-0000-0000-0000-000000000003';
  old_event jsonb := jsonb_build_array(jsonb_build_object('work_key',k,'book_update',true,'event_at',now()-interval '3 hours'));
  explicit_event jsonb := jsonb_build_array(jsonb_build_object('work_key',k,'book_update',true,'event_at',now()-interval '90 minutes'));
begin
  perform public.miauboxd_social_sync_v5('00000000-0000-0000-0000-000000000000',r1,now()-interval '2 hours',p,old_event,'[]');
  if exists(select from public.miauboxd_social_activity) then raise exception 'Initial history replayed'; end if;
  perform public.miauboxd_social_sync_v5(r1,r2,now()-interval '1 hour',p,explicit_event,'[]');
  if (select episode from public.miauboxd_social_activity) is distinct from 100000 then raise exception 'Explicit book marker missing'; end if;
  if exists(select from public.miauboxd_social_progress) then raise exception 'Book progress count was stored'; end if;
  perform public.miauboxd_social_sync_v5(r2,r3,now()-interval '30 minutes',p,explicit_event,'[]');
  if (select happened_at from public.miauboxd_social_activity) is distinct from now()-interval '90 minutes' then
    raise exception 'Old marker resent or replaced';
  end if;
end $t$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
do $t$ begin
  if exists(select from public.miauboxd_social_activity) then raise exception 'Book activity leaked to a non-follower'; end if;
end $t$;
insert into public.miauboxd_social_follows(followed_id) values('00000000-0000-0000-0000-000000000001');
do $t$ begin
  if (select count(*) from public.miauboxd_social_activity)<>1 then raise exception 'Accepted follower cannot see coalesced activity'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_progress=false;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
  if exists(select from public.miauboxd_social_activity) then raise exception 'Book activity leaked after progress withdrawal'; end if;
end $t$;
rollback;
