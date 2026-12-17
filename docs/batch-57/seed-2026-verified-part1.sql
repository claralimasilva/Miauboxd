-- Partial, verified seed of Golden Globes 2027 nominees (2026 public releases).
-- Official nomination source: https://goldenglobes.com/nominations/2027
-- IMDb title identities and documented release dates checked on 17/12/2026.
-- Obsession premiered at a festival in 2025 and reached US theaters in 2026.
-- Bait date refers to its Sundance public premiere; others use US release/episode dates.
-- Do not publish the ballot; remaining categories and other nominees need verification.
begin;
do $seed$
declare r record; w uuid; frozen boolean;
begin
 select published into frozen from public.miauboxd_award_editions where year=2026 for update;
 if not found or frozen then raise exception 'Expected draft 2026 edition'; end if;
 for r in select * from (values
  ('best_film','film','Project Hail Mary','2026-03-20','tt12042730'),
  ('best_film','film','The Odyssey','2026-07-17','tt33764258'),
  ('best_film','film','Obsession','2026-05-15','tt37287335'),
  ('best_film','film','Toy Story 5','2026-06-19','tt29355505'),
  ('best_film','film','Wildwood','2026-10-23','tt2056785'),
  ('best_film','film','Coyote vs. Acme','2026-08-28','tt1756855'),
  ('best_series','series','A Knight of the Seven Kingdoms','2026-01-18','tt27497448'),
  ('best_series','series','Margo''s Got Money Troubles','2026-04-15','tt31137273'),
  ('best_series','series','Widow''s Bay','2026-04-29','tt33332385'),
  ('best_series','series','Bait','2026-01-22','tt32252887'),
  ('best_series','series','Spider-Noir','2026-05-25','tt30460310'),
  ('best_series','series','Love Story: John F. Kennedy Jr. & Carolyn Bessette','2026-02-12','tt15232564')
 ) as v(category_key,kind,title,release_date,imdb_id)
 loop
  select work_id into w from public.miauboxd_award_work_aliases
   where year=2026 and kind=r.kind and catalog_id='imdb:'||r.imdb_id;
  if not found then
   insert into public.miauboxd_award_works(year,kind,title,release_date,evidence_url)
    values(2026,r.kind,r.title,r.release_date::date,'https://www.imdb.com/title/'||r.imdb_id||'/releaseinfo/')
    returning id into w;
   insert into public.miauboxd_award_work_aliases(work_id,year,kind,catalog_id)
    values(w,2026,r.kind,'imdb:'||r.imdb_id);
  end if;
  insert into public.miauboxd_award_nominees(year,category_key,kind,work_id,moderation,origin)
    values(2026,r.category_key,r.kind,w,'approved','award')
    on conflict(year,category_key,work_id) do nothing;
 end loop;
end $seed$;
commit;
