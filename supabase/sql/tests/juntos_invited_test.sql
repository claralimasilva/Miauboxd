-- Run on disposable schema after friends_work_progress_fixture and batches 62/65.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select public.miauboxd_friends_work_invite(
 '00000000-0000-0000-0000-000000000002','series:tmdb:tv:1','series','Série fictícia'
);
do $$begin
 if public.miauboxd_friends_work_invited('series:tmdb:tv:1')
   <> '[{"user_id":"00000000-0000-0000-0000-000000000002","accepted":false}]'::jsonb
 then raise exception 'owner does not see pending invite'; end if;
 if public.miauboxd_friends_work_invited('series:tmdb:tv:2') <> '[]'::jsonb
 then raise exception 'invite leaked to another work'; end if;
end$$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
do $$begin
 if public.miauboxd_friends_work_invited('series:tmdb:tv:1') <> '[]'::jsonb
 then raise exception 'recipient saw outgoing invites'; end if;
end$$;
reset role;
update public.miauboxd_friendships set request_id=gen_random_uuid()
 where member_high='00000000-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
do $$begin
 if public.miauboxd_friends_work_invited('series:tmdb:tv:1') <> '[]'::jsonb
 then raise exception 'stale invitation generation leaked'; end if;
 if has_function_privilege('anon','public.miauboxd_friends_work_invited(text)','EXECUTE')
 then raise exception 'anon may call invite inventory'; end if;
end$$;
