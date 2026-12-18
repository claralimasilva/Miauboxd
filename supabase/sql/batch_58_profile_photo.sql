-- Bounded inline avatar thumbnail, covered by existing profile RLS and OAuth guard.
-- No original photograph, public bucket, external URL or separate per-card request.
begin;
alter table public.miauboxd_social_profiles
  add column if not exists photo_png text;
alter table public.miauboxd_social_profiles
  drop constraint if exists miauboxd_profile_photo_png_check;
alter table public.miauboxd_social_profiles
  add constraint miauboxd_profile_photo_png_check check (
    photo_png is null or
    case when length(photo_png) between 32 and 52000
      and length(photo_png) % 4 = 0
      and photo_png ~ '^[A-Za-z0-9+/]+={0,2}$'
    then substring(decode(photo_png,'base64') from 1 for 24) =
         decode('89504e470d0a1a0a0000000d494844520000006000000060','hex')
    else false end
  );
grant insert(photo_png), update(photo_png) on public.miauboxd_social_profiles to authenticated;
notify pgrst,'reload schema';
commit;
