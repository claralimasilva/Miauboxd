-- Run only in a disposable database after both SQL scripts.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username, display_name, avatar)
  values ('alpha','Alpha',2);
update public.miauboxd_social_profiles set discoverable = true where username='alpha';

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username, display_name)
  values ('beta','Beta');
do $$
begin
  if (select count(*) from public.miauboxd_social_profiles) <> 2 then
    raise exception 'Discovery failed';
  end if;
  if (select is_private from public.miauboxd_social_profiles where username='alpha') is not true then
    raise exception 'Profile must start private';
  end if;
  if (select share_library from public.miauboxd_social_profiles where username='alpha') is not false then
    raise exception 'Sharing must start disabled';
  end if;
end $$;
insert into public.miauboxd_social_follows(followed_id)
  values ('00000000-0000-0000-0000-000000000001');
do $$
begin
  if (select accepted from public.miauboxd_social_follows) is not false then
    raise exception 'Private follow must be pending';
  end if;
  begin
    update public.miauboxd_social_follows set accepted=true;
    if (select accepted from public.miauboxd_social_follows) is true then
      raise exception 'Follower cannot self-approve';
    end if;
  exception when insufficient_privilege then null;
  end;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_library=true where username='alpha';
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$
begin
  if miauboxd_private.can_share_work(
    '00000000-0000-0000-0000-000000000001', repeat('b',64), 'library'
  ) then raise exception 'Pending request grants private library access'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_follows set accepted=true;
do $$
begin
  if (select accepted from public.miauboxd_social_follows) is not true then
    raise exception 'Target cannot approve';
  end if;
  if (select count(*) from public.miauboxd_social_follows) <> 1
     or exists(select 1 from public.miauboxd_social_follows where follower_id=auth.uid()) then
    raise exception 'Approval created a reciprocal follow';
  end if;
end $$;
insert into public.miauboxd_social_blocks(blocked_id)
  values ('00000000-0000-0000-0000-000000000002');
do $$
begin
  if exists (select 1 from public.miauboxd_social_follows) then
    raise exception 'Block did not revoke follows';
  end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$
begin
  if exists (select 1 from public.miauboxd_social_profiles where username='alpha') then
    raise exception 'Blocked viewer can see profile';
  end if;
  if miauboxd_private.can_share_work(
    '00000000-0000-0000-0000-000000000001', repeat('b',64), 'library'
  ) then raise exception 'Blocked user can read library'; end if;
  if exists (select 1 from public.miauboxd_social_blocks) then
    raise exception 'Blocked viewer can read another block list';
  end if;
  begin
    insert into public.miauboxd_social_follows(followed_id)
      values ('00000000-0000-0000-0000-000000000001');
    raise exception 'Blocked viewer could follow';
  exception when insufficient_privilege then null;
  end;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_social_blocks;
update public.miauboxd_social_profiles set is_private=false where username='alpha';

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$
begin
  if exists (select 1 from public.miauboxd_social_follows) then
    raise exception 'Unblock restored follows';
  end if;
end $$;
insert into public.miauboxd_social_follows(followed_id)
  values ('00000000-0000-0000-0000-000000000001');
do $$
begin
  if (select accepted from public.miauboxd_social_follows) is not true then
    raise exception 'Public follow not accepted automatically';
  end if;
  if (select count(*) from public.miauboxd_social_follows) <> 1
     or exists(select 1 from public.miauboxd_social_follows where followed_id=auth.uid()) then
    raise exception 'Public follow created a reciprocal follow';
  end if;
end $$;

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
do $$
begin
  if exists (select 1 from public.miauboxd_social_follows) then
    raise exception 'Unrelated account can see follows';
  end if;
  if exists (select 1 from public.miauboxd_social_profiles where username='beta') then
    raise exception 'Non-discoverable private profile leaked';
  end if;
end $$;
-- Privacy defaults, granular settings, and per-instance exclusions.
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles
  set is_private=true, share_library=true, share_reviews=true
  where username='alpha';
insert into public.miauboxd_social_hidden_works(work_key) values (repeat('a',64));
do $$
begin
  if miauboxd_private.can_share_work(auth.uid(), repeat('a',64), 'library') then
    raise exception 'Hidden work visible in owner preview';
  end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$
declare owner uuid := '00000000-0000-0000-0000-000000000001';
begin
  if exists(select 1 from public.miauboxd_social_hidden_works) then
    raise exception 'Hidden work identifiers leaked';
  end if;
  if not miauboxd_private.can_share_work(owner, repeat('b',64), 'library')
     or not miauboxd_private.can_share_work(owner, repeat('b',64), 'reviews')
     or miauboxd_private.can_share_work(owner, repeat('b',64), 'progress')
     or miauboxd_private.can_share_work(owner, repeat('b',64), 'activity')
     or miauboxd_private.can_share_work(owner, repeat('a',64), 'library')
     or miauboxd_private.can_share_work(owner, repeat('a',64), 'reviews') then
    raise exception 'Granular privacy failed';
  end if;
  begin
    insert into public.miauboxd_social_hidden_works(user_id, work_key)
      values (owner, repeat('c',64));
    raise exception 'Could hide another users work';
  exception when insufficient_privilege then null;
  end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
do $$
begin
  if miauboxd_private.can_share_work(
    '00000000-0000-0000-0000-000000000001', repeat('b',64), 'library'
  ) then raise exception 'Private library visible to stranger'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_library=false where username='alpha';
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $$
begin
  if miauboxd_private.can_share_work(
    '00000000-0000-0000-0000-000000000001', repeat('b',64), 'reviews'
  ) then raise exception 'Revoked sharing still visible'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
delete from public.miauboxd_social_profiles where username='alpha';
do $$
begin
  if exists(select 1 from public.miauboxd_social_hidden_works)
     or exists(select 1 from public.miauboxd_social_follows) then
    raise exception 'Profile deletion did not cascade';
  end if;
end $$;

reset role;
set local role anon;
do $$
begin
  begin
    perform 1 from public.miauboxd_social_profiles;
    raise exception 'Anonymous can read profiles';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
