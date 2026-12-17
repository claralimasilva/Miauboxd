-- Verified image assets, exact catalog alias; only fill missing covers before freeze.
begin;
update public.miauboxd_award_works w set poster_url=v.url from (values
('imdb:tt37287335','https://goldenglobes.com/wp-content/uploads/2026/12/MotionPicture_34949_Obsession_PosterArt.jpg?w=600'),
('imdb:tt12042730','https://goldenglobes.com/wp-content/uploads/2026/12/MotionPicture_47389_ProjectHailMary_PosterArt.jpg?w=600'),
('imdb:tt1756855','https://goldenglobes.com/wp-content/uploads/2026/12/CoyoteVsAcme_PosterArt_2000x3000_300dpi.jpg?w=600'),
('imdb:tt29355505','https://goldenglobes.com/wp-content/uploads/2026/12/MotionPicture_46467_ToyStory5_PosterArt.jpg?w=600'),
('imdb:tt27497448','https://goldenglobes.com/wp-content/uploads/2026/12/Television_46389_KnightoftheSevenKingdomsA_PosterArt.jpg?w=600'),
('imdb:tt31137273','https://goldenglobes.com/wp-content/uploads/2026/12/Television_48191_MargosGotMoneyTroubles_PosterArt.png?w=600'),
('imdb:tt30460310','https://goldenglobes.com/wp-content/uploads/2026/12/Television_47728_SpiderNoir_PosterArt.jpg?w=600'),
('imdb:tt33332385','https://goldenglobes.com/wp-content/uploads/2026/12/Television_48188_WidowsBay_PosterArt.png?w=600'),
('imdb:tt15232564','https://goldenglobes.com/wp-content/uploads/2026/12/Television_45883_LoveStoryJohnFKennedyJrCarolynBessette_PosterArt.jpg?w=600'),
('steam:3768760','https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/3768760/02b4d5a10e71ab41ed0258064800f9414852e90d/header_alt_assets_6.jpg?t=1796919836'),
('steam:3669870','https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/3669870/dea88cff595dbbf2bf6eb2a306dca9b80c6871ee/header_alt_assets_0.jpg?t=1796909401'),
('steam:4115450','https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/4115450/7f882f889630270d3d3fb93825ac6f55b55e7a6c/header.jpg?t=1793261976'),
('steam:1895900','https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/1895900/e2406ff9c7687c9a2a4775092208d8691b04738b/header.jpg?t=1773351034'),
('steam:4128260','https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/4128260/1b3860b26aa2a3d18aa1d80db4d39277295b3308/header.jpg?t=1773274959'),
('steam:3562580','https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/3562580/a8e9cf70e0a843030ada838228d7414b90bdcdd3/header.jpg?t=1787405221')
) v(catalog_id,url) join public.miauboxd_award_work_aliases a on a.catalog_id=v.catalog_id and a.year=2026 where w.id=a.work_id and w.year=2026 and coalesce(w.poster_url,'')='' and exists(select 1 from public.miauboxd_award_editions e where e.year=2026 and not e.published);
commit;
