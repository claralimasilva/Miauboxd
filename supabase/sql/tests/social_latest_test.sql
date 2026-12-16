begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set share_library=true;
do $t$
declare zero uuid:='00000000-0000-0000-0000-000000000000';
 a uuid:='10000000-0000-0000-0000-000000000001';
 b uuid:='10000000-0000-0000-0000-000000000002';
 c uuid:='10000000-0000-0000-0000-000000000003';
 d uuid:='10000000-0000-0000-0000-000000000004';
 payload jsonb:=jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0));
 result jsonb;
begin
 result:=public.miauboxd_social_sync_v4(zero,a,now()-interval '2 hours',payload,'[]');
 if not (result->>'applied')::boolean then raise exception 'First publication failed'; end if;
 result:=public.miauboxd_social_sync_v4(zero,b,now()-interval '3 hours','[]','[]');
 if (result->>'applied')::boolean or not exists(select 1 from public.miauboxd_social_works) then raise exception 'Old offline device overwrote newer library'; end if;
 result:=public.miauboxd_social_sync_v4(zero,b,now()-interval '1 hour','[]','[]');
 if not (result->>'applied')::boolean or exists(select 1 from public.miauboxd_social_works) then raise exception 'Newer offline deletion not applied'; end if;
 result:=public.miauboxd_social_sync_v4(zero,b,now()-interval '1 hour','[]','[]');
 if not (result->>'applied')::boolean then raise exception 'Retry failed'; end if;
 result:=public.miauboxd_social_sync_v4(zero,c,now()-interval '1 hour',payload,'[]');
 if (result->>'applied')::boolean then raise exception 'Tie overwrote published winner'; end if;
 update public.miauboxd_social_profiles set share_progress=true;
 result:=public.miauboxd_social_sync_v4(b,d,now()-interval '1 hour','[]','[]');
 if not (result->>'applied')::boolean then raise exception 'Privacy refresh rejected'; end if;
 begin
  perform public.miauboxd_social_sync_v4(d,c,now()+interval '1 day',payload,'[]');
  raise exception 'Future clock accepted';
 exception when invalid_parameter_value then null;
 end;
 begin
  perform public.miauboxd_social_sync_v3(d,c,payload,'[]');
  raise exception 'Legacy bypass allowed';
 exception when insufficient_privilege then null;
 end;
end $t$;
rollback;
