begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('friends_1','Friend 1',false,true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('friends_2','Friend 2',false,true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('friends_3','Friend 3',false,true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $$ declare a constant uuid:='00000000-0000-0000-0000-000000000001';
  b constant uuid:='00000000-0000-0000-0000-000000000002';
  c constant uuid:='00000000-0000-0000-0000-000000000003';
begin
  if public.miauboxd_friendship_change(b,'request') <> 'sent' then raise exception 'No request'; end if;
  if exists(select from public.miauboxd_friendships where accepted_at is not null) then raise exception 'Public profile auto-accepted'; end if;
  if exists(select from public.miauboxd_friendship_inbox()) then raise exception 'Sender sees own request in inbox'; end if;
  begin
    perform public.miauboxd_friendship_change(b,'accept'); raise exception 'Requester accepted own request';
  exception when insufficient_privilege then null; end;
  begin
    update public.miauboxd_friendships set accepted_at=now(); raise exception 'Direct mutation allowed';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',c::text,true);
  if exists(select from public.miauboxd_friendships) or exists(select from public.miauboxd_friendship_inbox()) then raise exception 'Third party can read request'; end if;
  perform set_config('request.jwt.claim.sub',b::text,true);
  if (select display_name from public.miauboxd_friendship_inbox()) is distinct from 'Friend 1' then raise exception 'Inbox missing requester'; end if;
  if public.miauboxd_friendship_change(a,'request') <> 'received' then raise exception 'Reverse request unexpectedly accepted'; end if;
  if public.miauboxd_friendship_change(a,'accept') <> 'friends' then raise exception 'Recipient could not accept'; end if;
  if exists(select from public.miauboxd_friendship_inbox()) then raise exception 'Accepted request stayed pending'; end if;
  if (select count(*) from public.miauboxd_friendships where accepted_at is not null)<>1 then raise exception 'Missing accepted pair'; end if;
  insert into public.miauboxd_social_blocks(blocked_id) values(a);
  delete from public.miauboxd_social_blocks where blocked_id=a;
  if exists(select from public.miauboxd_friendships) then raise exception 'Unblock restored friendship'; end if;
end $$;
rollback;
