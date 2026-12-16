begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
insert into public.miauboxd_social_profiles(username,display_name) values('alpha','Alpha');
update public.miauboxd_social_profiles set share_library=true,share_progress=true;
do $t$
declare zero uuid:='00000000-0000-0000-0000-000000000000';
 first_id uuid:='10000000-0000-0000-0000-000000000001';
 second_id uuid:='10000000-0000-0000-0000-000000000002';
 payload jsonb:=jsonb_build_array(jsonb_build_object('work_key',repeat('a',64),'kind',0,'status',1,'favorite',false,'title','Series','catalog_id','tmdb:tv:1','platform',0));
 result jsonb;
begin
 if public.miauboxd_social_revision()<>zero then raise exception 'Wrong initial revision'; end if;
 result:=public.miauboxd_social_sync_v3(zero,first_id,payload,'[]');
 if not (result->>'applied')::boolean then raise exception 'Initial sync failed'; end if;
 result:=public.miauboxd_social_sync_v3(zero,first_id,payload,'[]');
 if not (result->>'applied')::boolean then raise exception 'Retry failed'; end if;
 result:=public.miauboxd_social_sync_v3(zero,second_id,'[]','[]');
 if (result->>'applied')::boolean or not exists(select 1 from public.miauboxd_social_works) then raise exception 'Stale device overwrote library'; end if;
 result:=public.miauboxd_social_sync_v3(first_id,second_id,payload,'[]');
 if not (result->>'applied')::boolean then raise exception 'Confirmed sync failed'; end if;
 begin
  perform public.miauboxd_social_sync_v2('[]','[]');
  raise exception 'Legacy write allowed';
 exception when insufficient_privilege then null;
 end;
 begin
  update public.miauboxd_social_works set title='bypass';
  raise exception 'Direct update allowed';
 exception when insufficient_privilege then null;
 end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
insert into public.miauboxd_social_profiles(username,display_name) values('beta','Beta');
do $t$ begin
 if public.miauboxd_social_revision()<>'00000000-0000-0000-0000-000000000000'::uuid then raise exception 'Other revision leaked'; end if;
 begin
  perform 1 from miauboxd_private.library_revision;
  raise exception 'Private revision table exposed';
 exception when insufficient_privilege then null;
 end;
end $t$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
update public.miauboxd_social_profiles set share_progress=false;
do $t$ begin
 if public.miauboxd_social_revision()='10000000-0000-0000-0000-000000000002'::uuid then raise exception 'Privacy change did not invalidate revision'; end if;
end $t$;
rollback;
