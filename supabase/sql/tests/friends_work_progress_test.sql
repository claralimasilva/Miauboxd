-- Run after friends_work_progress_fixture.sql and batch_62_friends_work_progress.sql.
do $$
begin
  if has_function_privilege('anon','public.miauboxd_friends_work_list(text)','EXECUTE')
    or has_function_privilege('anon','public.miauboxd_friends_work_auto_progress(uuid,uuid,jsonb)','EXECUTE')
    or has_table_privilege('authenticated','miauboxd_private.friends_work_members','SELECT')
    or has_table_privilege('authenticated','miauboxd_private.friends_work_members','UPDATE') then
    raise exception 'client access to private data';
  end if;
  if not miauboxd_private.friends_work_valid_progress('anime','{"season":0,"episode":12}')
    or not miauboxd_private.friends_work_valid_progress('anime','{"absolute_episode":99999}')
    or miauboxd_private.friends_work_valid_progress('series','{"absolute_episode":100000}') is true
    or miauboxd_private.friends_work_valid_progress('anime','{"absolute_episode":2,"season":1,"episode":2}') is true
    or not miauboxd_private.friends_work_valid_progress('series','{"season":2,"episode":3}')
    or not miauboxd_private.friends_work_valid_progress('film','{"done":false}')
    or not miauboxd_private.friends_work_valid_progress('game','{"done":true}')
    or miauboxd_private.friends_work_valid_progress('book','{"percent":101}') is true
    or miauboxd_private.friends_work_valid_progress('book','{"percent":1,"notes":"private"}') is true
    or miauboxd_private.friends_work_valid_progress('game','{"percent":30}') is true then
    raise exception 'unexpected progress schema';
  end if;
end;
$$;

set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
declare group_id uuid;
begin
  group_id := public.miauboxd_friends_work_invite('00000000-0000-0000-0000-000000000002','book:isbn:9780123456789','book','Livro fictício');
  if group_id is distinct from public.miauboxd_friends_work_invite('00000000-0000-0000-0000-000000000003','book:isbn:9780123456789','book','Livro fictício') then
    raise exception 'not the same group';
  end if;
  perform pg_catalog.set_config('test.friends_group',group_id::text,false);
  if ((public.miauboxd_friends_work_list()->0->>'membership_generation')::uuid) is distinct from group_id
     or public.miauboxd_friends_work_auto_progress(group_id,null,'{"percent":42}')
     or not public.miauboxd_friends_work_auto_progress(group_id,group_id,'{"percent":42}') then
    raise exception 'owner update failed';
  end if;
  begin
    perform public.miauboxd_friends_work_invite('00000000-0000-0000-0000-000000000004','book:isbn:9780123456789','book','Livro fictício');
    raise exception 'unaccepted friendship invited';
  exception when insufficient_privilege then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
do $$
begin
  if public.miauboxd_friends_work_list()<>'[]'::jsonb
    or public.miauboxd_friends_work_respond(current_setting('test.friends_group')::uuid,true)
    or public.miauboxd_friends_work_progress(current_setting('test.friends_group')::uuid,'{"percent":99}') then
    raise exception 'outsider accessed group';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare group_id uuid := current_setting('test.friends_group')::uuid;
        row jsonb;
begin
  row := public.miauboxd_friends_work_list()->0;
  if row->>'membership_generation' is not null
    or (row->>'state') is distinct from 'pending' or (row->'participants') is distinct from '[]'::jsonb
    or public.miauboxd_friends_work_progress(group_id,'{"percent":70}') then
    raise exception 'pending member saw or wrote progress';
  end if;
  if not public.miauboxd_friends_work_respond(group_id,true) then
    raise exception 'accept failed';
  end if;
  row := public.miauboxd_friends_work_list('book:isbn:9780123456789')->0;
  if (row->'participants'->0->'progress'->>'percent') is distinct from '42'
    or (row->'participants'->1->'progress') is distinct from 'null'::jsonb then
    raise exception 'accept did not preserve per-person opt-in';
  end if;
  if not public.miauboxd_friends_work_progress(group_id,'{"percent":73}')
    or not public.miauboxd_friends_work_progress(group_id,null)
    or public.miauboxd_friends_work_progress(group_id,'{"percent":73,"review":"private"}') then
    raise exception 'own sharing, withdrawal, or schema failed';
  end if;
  perform set_config('test.old_generation',row->>'membership_generation',false);
  if not public.miauboxd_friends_work_auto_progress(group_id,current_setting('test.old_generation')::uuid,'{"percent":73}') then
    raise exception 'own sharing failed';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
do $$
declare group_id uuid := current_setting('test.friends_group')::uuid;
begin
  if not public.miauboxd_friends_work_respond(group_id,true) then
    raise exception 'second friend accept failed';
  end if;
  if not public.miauboxd_friends_work_progress(group_id,'{"percent":88}') then
    raise exception 'second friend publish failed';
  end if;
  if jsonb_array_length(public.miauboxd_friends_work_list()->0->'participants')<>2 then
    raise exception 'non-friend participant visible';
  end if;
  if not public.miauboxd_friends_work_respond(group_id,false) then
    raise exception 'decline failed';
  end if;
  if public.miauboxd_friends_work_list()<>'[]'::jsonb
    or public.miauboxd_friends_work_respond(group_id,true) then
    raise exception 'declined invitation still visible/reactivatable';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$
begin
  if (public.miauboxd_friends_work_list()->0->'participants'->1->'progress'->>'percent') is distinct from '73'
    then raise exception 'owner cannot read accepted consent'; end if;
end;
$$;
reset role;

-- A block hides the invitation and progress even before a friendship trigger.
insert into public.miauboxd_social_blocks values
 ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001');
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
begin
  if public.miauboxd_friends_work_list()<>'[]'::jsonb
    or public.miauboxd_friends_work_progress(current_setting('test.friends_group')::uuid,'{"percent":99}') then
    raise exception 'blocked friendship accessed group';
  end if;
end;
$$;
reset role;
delete from public.miauboxd_social_blocks;

-- A restarted friendship is not consent for an existing work.
update public.miauboxd_friendships set request_id=gen_random_uuid()
  where member_high='00000000-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
begin
  if public.miauboxd_friends_work_list()<>'[]'::jsonb then
    raise exception 'stale consent survived a new friendship';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select public.miauboxd_friends_work_invite('00000000-0000-0000-0000-000000000002','book:isbn:9780123456789','book','Livro fictício');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$
declare g uuid := current_setting('test.friends_group')::uuid;
        generation uuid;
begin
  if public.miauboxd_friends_work_auto_progress(g,current_setting('test.old_generation')::uuid,'{"percent":99}')
    or not public.miauboxd_friends_work_respond(g,true) then raise exception 'invalid reinvite lifecycle'; end if;
  generation := (public.miauboxd_friends_work_list()->0->>'membership_generation')::uuid;
  if generation is null or generation=current_setting('test.old_generation')::uuid
    or public.miauboxd_friends_work_auto_progress(g,current_setting('test.old_generation')::uuid,'{"percent":99}')
    or not public.miauboxd_friends_work_auto_progress(g,generation,'{"percent":12}') then
    raise exception 'stale generation not fenced';
  end if;
end;
$$;
select set_config('request.jwt.claims','{"is_anonymous":true}',false);
do $$
begin
  begin
    perform public.miauboxd_friends_work_list();
    raise exception 'anonymous-auth user invoked RPC';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
