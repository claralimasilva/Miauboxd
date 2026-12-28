# External reviews — batch 58.5.4

External reviews now have their own work-level route, Avaliações da crítica, in the three-dot menu. The former Críticos community tab and its automatic availability probe have been removed; opening community reviews does not query these providers. The external route opens without a Miau account and queries only when entered, never while opening an ordinary detail card or expanding its menu. Source-attributed professional scores and external community scores are displayed separately; an identified source is not an independently verified individual critic. Links that are not individual reviews are labelled as source links and do not imply content exists. Public results are kept in a bounded 15-minute memory cache, concurrent reads are coalesced, partial failures use a shorter cache, and no result is written to the personal library or included in its rating average.

## Sources and limits

- OMDb: use the existing authorized integration and attribute scores as supplied via OMDb. OMDb publishes a CC BY-NC 4.0 notice. Do not assume this conveys additional rights to third-party review text or trademarks. Metascore and Rotten Tomatoes positive percentage remain different measurements.
- RAWG: game Metacritic scores, platform-specific where provided; distinguish from RAWG audience rating. Keep attribution and source link.
- IGDB: known exact ID, aggregated_rating/count for external critics, rating/count for IGDB users; use existing credentials/shared route.
- TMDB: noncommercial attribution required; first Portuguese-locale page only, up to five user-review author/rating/link entries. No review text redistributed. Direct community link remains when the API is unavailable.
- AniList: known exact anime ID and public audience average. MyAnimeList and Steam: link to review pages by known IDs, no scraping. Do not assume Steam's old public review endpoint is still supported.
- Professional review excerpts and individually attributed critic reviews require a licensed provider or explicit permission; not enabled in this revision. OpenCritic/Rotten Tomatoes direct API access has not been granted. No invented critic quotes, no title-based auto-match, no per-episode use of whole-work reviews.

References:
https://www.omdbapi.com/apikey.aspx
https://developer.themoviedb.org/docs/faq
https://api-docs.igdb.com/
https://rawg.io/apidocs
https://partner.steamgames.com/doc/webapi/IUserReviewsService

Before release, verify the provider terms applicable to this app, attribution (including About/Credits), shared catalog route deployment, real payloads for each category, locale and platform handling, offline/cache behavior and UI on Android/Web. No new API key is required for existing authorized sources. Individual professional texts, MAL/Steam review ingestion and exact ID mapping for games without known RAWG/IGDB identifiers remain optional subsequent integrations, subject to access and matching validation.

The separate route reuses the existing authorized providers and the same bounded in-memory cache. It does not add providers or credentials. Steam community links are available for an exact existing Steam app ID; user reviews are not professional criticism. In a future separately scoped change, Steam's documented store review endpoint (https://partner.steamgames.com/doc/store/getreviews) may provide language-specific reviews with bounded pagination, rate limits and cache after authorization/terms review. The initial route does not call that endpoint, scrape Steam, or process review text or personal details.

Letterboxd, Goodreads, Google Books and Open Library ratings remain unintegrated in this phase. No new source IDs or scores are inferred from a title; Google Books volume-scoped and Open Library work-scoped ratings require confirmed identity and a narrow approved provider integration. Do not label audience scores as critic scores. Goodreads new API key access is not presumed; link only to a confirmed record. Existing Miau community ratings, posts, episode comments and spoiler warning remain unchanged in purpose and do not include external data.
