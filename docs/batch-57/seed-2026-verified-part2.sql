-- 2026 draft seed: six highly rated anime and six GOTY nominees.
-- Sources reviewed on 17/12/2026: https://nekomendo.com/en/best-anime/2026/
-- https://www.pushsquare.com/news/2026/11/the-game-awards-2026-nominees-revealed-gta-6-up-for-8-awards
-- Dates for games use store/UTC release where available. Do not publish ballot.
begin;
do $seed$
declare r record; w uuid; frozen boolean;
begin
 select published into frozen from public.miauboxd_award_editions where year=2026 for update;
 if not found or frozen then raise exception 'Expected draft 2026 edition'; end if;
 for r in select * from (values
    ('best_anime','anime','Re:ZERO -Starting Life in Another World- Season 4','2026-04-08','anilist:189046','https://anilist.co/anime/189046/','rating'),
    ('best_anime','anime','BLEACH: Thousand-Year Blood War - The Calamity','2026-07-25','anilist:185874','https://anilist.co/anime/185874/','rating'),
    ('best_anime','anime','Black Clover Season 2','2026-10-03','anilist:195604','https://anilist.co/anime/195604/','rating'),
    ('best_anime','anime','Frieren: Beyond Journey’s End Season 2','2026-01-16','anilist:182255','https://anilist.co/anime/182255/','rating'),
    ('best_anime','anime','OSHI NO KO Season 3','2026-01-14','anilist:182587','https://aniglide.com/anime/182587','rating'),
    ('best_anime','anime','JUJUTSU KAISEN Season 3: The Culling Game Part 1','2026-01-08','anilist:172463','https://anilist.co/anime/172463/','rating'),
    ('best_game','game','007 First Light','2026-05-26','steam:3768760','https://store.steampowered.com/app/3768760/','award'),
    ('best_game','game','CONTROL Resonant','2026-09-24','steam:3669870','https://store.steampowered.com/app/3669870/','award'),
    ('best_game','game','Grand Theft Auto VI','2026-11-19','igdb:52189','https://www.igdb.com/games/grand-theft-auto-vi/','award'),
    ('best_game','game','Phantom Blade Zero','2026-10-29','steam:4115450','https://steamdb.info/app/4115450/','award'),
    ('best_game','game','Resident Evil Requiem','2026-02-26','steam:3764200','https://store.steampowered.com/app/3764200/','award'),
    ('best_game','game','The Legend of Zelda: Ocarina of Time (2026)','2026-11-05','igdb:405460','https://www.igdb.com/games/the-legend-of-zelda-ocarina-of-time--1','award')
 ) as v(category_key,kind,title,release_date,catalog_id,evidence_url,origin)
 loop
  select work_id into w from public.miauboxd_award_work_aliases
   where year=2026 and kind=r.kind and catalog_id=r.catalog_id;
  if not found then
   insert into public.miauboxd_award_works(year,kind,title,release_date,evidence_url)
    values(2026,r.kind,r.title,r.release_date::date,r.evidence_url)
    returning id into w;
   insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
    values(w,2026,r.kind,r.catalog_id);
  end if;
  insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation,origin)
    values(2026,r.category_key,r.kind,w,'approved',r.origin)
    on conflict(year,category_key,work_id) do nothing;
 end loop;
end $seed$;
commit;
