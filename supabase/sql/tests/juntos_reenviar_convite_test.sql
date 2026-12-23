-- Run after batches 61, 62, 65, 69 and batch_71_juntos_reenviar_convite.sql.
begin;
-- Earlier tests may leave accounts behind; this transaction is rolled back.
delete from public.miauboxd_android_push_devices;
delete from public.miauboxd_social_profiles;
set local session_replication_role=replica;
insert into public.miauboxd_social_profiles(user_id,username,display_name,is_private,discoverable,notify_social) values
 ('00000000-0000-0000-0000-000000000001','juntos_1','Owner',false,true,true),
 ('00000000-0000-0000-0000-000000000002','juntos_2','Guest',false,true,true);
insert into public.miauboxd_friendships(member_low,member_high,requested_by,imported,requested_at,accepted_at) values
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000001',true,now()-interval '1 day',now());
insert into public.miauboxd_android_push_devices(user_id,device_id,token,registered_at,refreshed_at)
 values('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002',repeat('b',40),now()-interval '9 days',now());
set local session_replication_role=origin;

create function pg_temp.invite(work text default 'film:tmdb:movie:1') returns uuid language plpgsql as $$
declare g uuid;
begin
  set local role authenticated;
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
  g:=public.miauboxd_friends_work_invite('00000000-0000-0000-0000-000000000002',work,'film','Titulo');
  reset role;
  return g;
end $$;
create function pg_temp.age(how interval) returns void language sql as $$
  update miauboxd_private.friends_work_members set invited_at=clock_timestamp()-how
   where user_id='00000000-0000-0000-0000-000000000002' $$;
create function pg_temp.guest() returns miauboxd_private.friends_work_members language sql as $$
  select m from miauboxd_private.friends_work_members m
   where user_id='00000000-0000-0000-0000-000000000002' $$;

do $t$
declare g uuid; sent timestamptz; i integer;
begin
  g:=pg_temp.invite();
  sent:=(pg_temp.guest()).invited_at;
  -- A retry of the same request is not a second invitation.
  if pg_temp.invite()<>g or (pg_temp.guest()).invited_at<>sent then raise exception 'Repeated at once'; end if;

  -- Lost: the first one is long expired for push, and sending again queues one.
  perform pg_temp.age('3 days');
  if public.miauboxd_android_juntos_invite_collect()<>0 then raise exception 'Old invitation notified'; end if;
  if pg_temp.invite()<>g or (pg_temp.guest()).invited_at<now()-interval '1 minute' then raise exception 'Not renewed'; end if;
  if (pg_temp.guest()).resends<>0 then raise exception 'A new day starts from zero'; end if;
  -- One transaction: the queue compares with now(), so model it as just due.
  update miauboxd_private.friends_work_members set invited_at=now() where state='pending';
  if public.miauboxd_android_juntos_invite_collect()<>1
    or public.miauboxd_android_juntos_invite_collect()<>0 then raise exception 'Expected exactly one push'; end if;

  -- Bounded insistence on the same day.
  for i in 1..3 loop
    perform pg_temp.age('6 minutes');
    perform pg_temp.invite();
    if (pg_temp.guest()).resends<>i then raise exception 'Resend % not counted',i; end if;
  end loop;
  perform pg_temp.age('6 minutes');
  begin
    perform pg_temp.invite();
    raise exception 'Unlimited resends';
  exception when sqlstate '54000' then null; end;
  reset role;

  -- Declined, perhaps by mistake: can be asked again and is pending once more.
  perform pg_temp.age('2 days');
  update miauboxd_private.friends_work_members set state='declined' where user_id='00000000-0000-0000-0000-000000000002';
  perform pg_temp.invite();
  if (pg_temp.guest()).state<>'pending' then raise exception 'Declined invitation not renewed'; end if;

  -- Someone who joined keeps membership and progress.
  perform pg_temp.age('2 days');
  update miauboxd_private.friends_work_members set state='accepted',progress='{"done":true}'
   where user_id='00000000-0000-0000-0000-000000000002';
  sent:=(pg_temp.guest()).invited_at;
  perform pg_temp.invite();
  if (pg_temp.guest()).state<>'accepted' or (pg_temp.guest()).progress is null
    or (pg_temp.guest()).invited_at<>sent then raise exception 'Member was reset'; end if;

  -- The daily limit still holds for an old invitation.
  update miauboxd_private.friends_work_members set state='pending',progress=null
   where user_id='00000000-0000-0000-0000-000000000002';
  for i in 2..21 loop perform pg_temp.invite('film:tmdb:movie:'||i); end loop;
  begin
    perform pg_temp.invite();
    raise exception 'Daily limit bypassed by a resend';
  exception when sqlstate '54000' then null; end;
  reset role;

  -- No friendship, no resend.
  delete from miauboxd_private.friends_work_groups where id<>g;
  perform pg_temp.age('2 days');
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
  insert into public.miauboxd_social_blocks(blocker_id,blocked_id)
   values('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001');
  begin
    perform pg_temp.invite();
    raise exception 'Blocked person invited again';
  exception when insufficient_privilege then null; end;
end $t$;
reset role;
do $t$ begin
  if has_function_privilege('anon','public.miauboxd_friends_work_invite(uuid,text,text,text)','execute')
    or has_table_privilege('authenticated','miauboxd_private.friends_work_members','select') then
    raise exception 'Invitations exposed'; end if;
end $t$;
rollback;
