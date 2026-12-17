begin;
-- Authenticated fixtures, then service-role collection with a local daytime offset.
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('weeklyalpha','Alpha');
select public.miauboxd_weekly_digest_preference(true,0);
update public.miauboxd_social_profiles set notify_social=true;
insert into public.miauboxd_android_push_devices(user_id,device_id,token)
values(auth.uid(),'10000000-0000-0000-0000-000000000002',repeat('w',40));
do $$ begin
 if (public.miauboxd_inbox_status(0)->>'weekly_enabled')::boolean is not true then raise exception 'Opt-in missing'; end if;
 if has_function_privilege('authenticated','public.miauboxd_weekly_digest_collect()','execute') then raise exception 'Public collector'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('weeklybeta','Beta');
do $$ begin
 if exists(select 1 from public.miauboxd_weekly_digest) then raise exception 'Cross-account settings'; end if;
end $$;
reset role;
update public.miauboxd_social_profiles set share_library=true,share_activity=true,share_reviews=true,is_private=false
where user_id='00000000-0000-0000-0000-000000000002';
update public.miauboxd_weekly_digest set enabled_at=now()-interval '8 days',
 offset_minutes=((11-extract(hour from now() at time zone 'UTC')::integer+12)%24-12)*60;
do $$ begin
 if public.miauboxd_weekly_digest_collect()<>0 then raise exception 'Empty digest'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_follows(follower_id,followed_id,accepted)
values('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',true);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_works(user_id,work_key,kind,status,favorite,title,catalog_id,platform)
values('00000000-0000-0000-0000-000000000002',repeat('a',64),1,2,false,'Film','tmdb:movie:1',0);
insert into public.miauboxd_social_activity(user_id,work_key,happened_at)
values('00000000-0000-0000-0000-000000000002',repeat('a',64),now()-interval '1 hour')
on conflict do nothing;
update public.miauboxd_weekly_digest set last_feed_at=now()-interval '1 hour';
do $$ begin
 if public.miauboxd_weekly_digest_collect()<>0 then raise exception 'Recent feed not suppressed'; end if;
end $$;
update public.miauboxd_weekly_digest set last_feed_at=now()-interval '3 days';
do $$ begin
 if public.miauboxd_weekly_digest_collect()<>1 then raise exception 'Eligible digest missing'; end if;
 if public.miauboxd_weekly_digest_collect()<>0 then raise exception 'Duplicate digest'; end if;
end $$;
do $$ declare j record; begin
 if public.miauboxd_android_push_collect()<>1 then raise exception 'Weekly push not queued'; end if;
 if public.miauboxd_android_push_collect()<>0 then raise exception 'Weekly push duplicated'; end if;
 select * into j from public.miauboxd_android_push_claim(10);
 if j.job_id is null or not exists(select 1 from public.miauboxd_android_push_target(j.job_id,j.claim_id) where kind=6)
 then raise exception 'Weekly push not authorized'; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $$ declare d jsonb; begin
 d:=public.miauboxd_inbox_status((select offset_minutes from public.miauboxd_weekly_digest));
 if d->'digest' is null or d->'digest'='null'::jsonb or (d->>'unread')::boolean is not true then raise exception 'Unread digest missing'; end if;
end $$;
select * from public.miauboxd_social_feed_v2(false,0,20,null,null);
do $$ begin
 if exists(select 1 from public.miauboxd_weekly_digest where not seen) then raise exception 'Feed visit did not mark read'; end if;
end $$;
reset role;
do $$ declare j record; begin
 select job_id,claim_id into j from public.miauboxd_android_push_jobs where kind=6;
 if exists(select 1 from public.miauboxd_android_push_target(j.job_id,j.claim_id)) then raise exception 'Read digest still deliverable'; end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_hidden_works(work_key) values(repeat('a',64));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
do $$ begin
 if public.miauboxd_inbox_status((select offset_minutes from public.miauboxd_weekly_digest))->'digest'<>'null'::jsonb then
 raise exception 'Hidden activity still visible in digest'; end if;
end $$;
select public.miauboxd_weekly_digest_preference(false,0);
do $$ begin
 if public.miauboxd_inbox_status(0)->'digest'<>'null'::jsonb then raise exception 'Disabled digest shown'; end if;
end $$;
rollback;
