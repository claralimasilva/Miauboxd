-- Schema/authorization tests use a header-shaped sentinel, not a decoded photo.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name,is_private,discoverable)
values('photo_owner','Owner',false,true);
update public.miauboxd_social_profiles
set photo_png=encode(decode('89504e470d0a1a0a0000000d494844520000006000000060','hex'),'base64')
where user_id=auth.uid();
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_profiles where user_id=auth.uid() and photo_png is not null)
 then raise exception 'Owner photo not stored'; end if;
 begin
   update public.miauboxd_social_profiles set photo_png='not-an-image' where user_id=auth.uid();
   raise exception 'Invalid photo accepted';
 exception when check_violation then null; end;
 begin
   update public.miauboxd_social_profiles set photo_png=repeat('A',52004) where user_id=auth.uid();
   raise exception 'Oversized photo accepted';
 exception when check_violation then null; end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name)
values('photo_reader','Reader');
do $t$ declare changed int; begin
 if not exists(select 1 from public.miauboxd_social_profiles where username='photo_owner' and photo_png is not null)
 then raise exception 'Visible profile photo not readable'; end if;
 update public.miauboxd_social_profiles set photo_png=null where username='photo_owner';
 get diagnostics changed=row_count;
 if changed<>0 then raise exception 'Non-owner modified photo'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set is_private=true,discoverable=false where user_id=auth.uid();
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
do $t$ begin
 if exists(select 1 from public.miauboxd_social_profiles where username='photo_owner')
 then raise exception 'Undiscoverable private profile leaked'; end if;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set photo_png=null where user_id=auth.uid();
do $t$ begin
 if not exists(select 1 from public.miauboxd_social_profiles where user_id=auth.uid() and photo_png is null)
 then raise exception 'Owner could not remove photo'; end if;
end $t$;
rollback;
