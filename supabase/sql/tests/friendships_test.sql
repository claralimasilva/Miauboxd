begin;
set local role authenticated;
select set_config('request.headers','{"x-client-info":"miauboxd-books-v1"}',true);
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
update public.miauboxd_social_profiles set share_library=true,share_reviews=true
where user_id=auth.uid();
select public.miauboxd_social_sync_v5(
 '00000000-0000-0000-0000-000000000000',
 '10000000-0000-0000-0000-000000000001',now(),
 jsonb_build_array(jsonb_build_object('work_key',repeat('b',64),'kind',4,'status',1,
 'favorite',false,'title','Livro fictício','catalog_id','isbn:9786555657630','platform',0)),
 '[]',jsonb_build_array(jsonb_build_object('work_key',repeat('b',64),'kind',4,
 'catalog_id','isbn:9786555657630','episode',0,'rating',8,'review','Resenha fictícia')));
do $$ declare a constant uuid:='00000000-0000-0000-0000-000000000001';
  b constant uuid:='00000000-0000-0000-0000-000000000002';
  c constant uuid:='00000000-0000-0000-0000-000000000003';
  old_request uuid;
  current_request uuid;
begin
  if has_function_privilege('anon','public.miauboxd_friend_feed_v1(boolean,integer,integer,uuid,text)','execute') then
    raise exception 'Anonymous friendship feed allowed';
  end if;
  if public.miauboxd_friendship_change(b,'request') <> 'sent' then raise exception 'No request'; end if;
  if exists(select from public.miauboxd_friendships where accepted_at is not null) then raise exception 'Public profile auto-accepted'; end if;
  if exists(select from public.miauboxd_friendship_inbox()) then raise exception 'Sender sees own request in inbox'; end if;
  if (select relationship from public.miauboxd_friendship_status(b)) is distinct from 'sent'
     or exists(select from public.miauboxd_my_friends()) then
    raise exception 'Outgoing request appeared as accepted';
  end if;
  select request_id into old_request from public.miauboxd_friendships;
  begin
    perform public.miauboxd_friendship_change(b,'accept',old_request); raise exception 'Requester accepted own request';
  exception when insufficient_privilege then null; end;
  begin
    update public.miauboxd_friendships set accepted_at=now(); raise exception 'Direct mutation allowed';
  exception when insufficient_privilege then null; end;
  if public.miauboxd_friendship_change(b,'cancel',old_request) <> 'none' then raise exception 'Cannot cancel outgoing request'; end if;
  if public.miauboxd_friendship_change(b,'request') <> 'sent' then raise exception 'Cannot resend cancelled request'; end if;
  select request_id into current_request from public.miauboxd_friendships;
  perform set_config('request.jwt.claim.sub',c::text,true);
  if exists(select from public.miauboxd_friendships) or exists(select from public.miauboxd_friendship_inbox()) then raise exception 'Third party can read request'; end if;
  perform set_config('request.jwt.claim.sub',b::text,true);
  if (select relationship from public.miauboxd_friendship_status(a)) is distinct from 'received'
     or exists(select from public.miauboxd_my_friends()) then
    raise exception 'Incoming request appeared as accepted';
  end if;
  if exists(select from public.miauboxd_friend_feed_v1(false)) then
    raise exception 'Pending friend can see a book review';
  end if;
  if (select display_name from public.miauboxd_friendship_inbox()) is distinct from 'Friend 1' then raise exception 'Inbox missing requester'; end if;
  if public.miauboxd_friendship_change(a,'request') <> 'received' then raise exception 'Reverse request unexpectedly accepted'; end if;
  if public.miauboxd_friendship_change(a,'accept',old_request) <> 'stale' then raise exception 'Stale accept changed new request'; end if;
  if public.miauboxd_friendship_change(a,'accept',current_request) <> 'friends' then raise exception 'Recipient could not accept'; end if;
  if not exists(select from public.miauboxd_friend_feed_v1(false)
     where event_type='review' and (work->>'kind')::integer=4 and body is null) then
    raise exception 'Accepted friend cannot see public book review preview';
  end if;
  if public.miauboxd_friendship_change(a,'decline',current_request) <> 'stale' then raise exception 'Stale decline removed friendship'; end if;
  if exists(select from public.miauboxd_friendship_inbox()) then raise exception 'Accepted request stayed pending'; end if;
  if (select count(*) from public.miauboxd_friendships where accepted_at is not null)<>1 then raise exception 'Missing accepted pair'; end if;
  if (select friend_id from public.miauboxd_my_friends()) is distinct from a
     or (select relationship from public.miauboxd_friendship_status(a)) is distinct from 'friends' then
    raise exception 'Accepted friend missing from the profile roster';
  end if;
  perform set_config('request.jwt.claim.sub',c::text,true);
  if exists(select from public.miauboxd_my_friends()) or exists(select from public.miauboxd_friendship_status(a)) then
    raise exception 'A third party saw someone else''s relationship';
  end if;
  perform set_config('request.jwt.claim.sub',b::text,true);
  insert into public.miauboxd_social_blocks(blocked_id) values(a);
  if exists(select from public.miauboxd_my_friends()) or exists(select from public.miauboxd_friendship_status(a)) then
    raise exception 'Blocked friend still appeared in the roster';
  end if;
  if exists(select from public.miauboxd_friend_feed_v1(false)) then
    raise exception 'Blocked friendship kept showing content';
  end if;
  delete from public.miauboxd_social_blocks where blocked_id=a;
  if exists(select from public.miauboxd_friendships) then raise exception 'Unblock restored friendship'; end if;
  -- Account A has sent two requests. Eight further sends exhaust its budget.
  perform set_config('request.jwt.claim.sub',a::text,true);
  for n in 1..8 loop
    if public.miauboxd_friendship_change(c,'request') <> 'sent' then
      raise exception 'Budget unexpectedly blocked a legitimate request';
    end if;
    select request_id into current_request from public.miauboxd_friendships where member_high=c;
    if public.miauboxd_friendship_change(c,'request') <> 'sent' then
      raise exception 'Pending request was not idempotent';
    end if;
    if public.miauboxd_friendship_change(c,'cancel',current_request) <> 'none' then
      raise exception 'Budget blocked cancellation';
    end if;
  end loop;
  if public.miauboxd_friendship_change(c,'request') <> 'rate_limited' then
    raise exception 'Repeated send after cancellation escaped budget';
  end if;
  perform set_config('request.jwt.claim.sub',c::text,true);
  if exists(select from public.miauboxd_friendship_inbox()) then
    raise exception 'Throttled request created a pending notification';
  end if;
  perform set_config('request.jwt.claim.sub',b::text,true);
  if public.miauboxd_friendship_change(c,'request') <> 'sent' then
    raise exception 'Budget leaked across senders';
  end if;
end $$;
rollback;
