// Public metadata only. Never accept a URL, headers, credentials or user data.
export type Provider = "tmdb" | "omdb" | "rawg" | "igdb";
const hosts = {tmdb: "api.themoviedb.org", omdb: "www.omdbapi.com", rawg: "api.rawg.io"};
export function catalogRoute(provider: string, path: string, params: Record<string, unknown>): URL {
  if (provider === "igdb") return igdbRoute(path, params);
  if (!Object.hasOwn(hosts, provider)) throw new Error("provider");
  const p = provider as Exclude<Provider, "igdb">;
  const allowedPath = p === "tmdb"
    ? /^\/3\/(?:trending\/(?:tv|movie)\/week|search\/(?:tv|movie|person)|discover\/tv|(?:tv|movie)\/(?:popular|now_playing|on_the_air|[1-9][0-9]{0,11}(?:\/watch\/providers|\/credits|\/external_ids|\/reviews|\/season\/[0-9]{1,4}(?:\/episode\/[0-9]{1,4})?)?)|person\/[1-9][0-9]{0,11}(?:\/combined_credits)?|find\/tt[0-9]{1,12})$/.test(path)
    : p === "rawg" ? /^\/api\/games(?:\/[1-9][0-9]{0,11}(?:\/stores)?)?$/.test(path) : path === "/";
  if (!allowedPath) throw new Error("path");
  const validators: Record<string, RegExp> = p === "tmdb" ? {
    language: /^(pt-BR|en-US)$/, page: /^(?:[1-9]|[1-4][0-9]|50)$/,
    query: /^[^\x00-\x1f\x7f]{1,120}$/u, include_adult: /^false$/,
    external_source: /^imdb_id$/, append_to_response: /^external_ids$/,
    ...(path === "/3/discover/tv" ? {
      "first_air_date.gte": /^\d{4}-\d{2}-\d{2}$/,
      "first_air_date.lte": /^\d{4}-\d{2}-\d{2}$/,
      "air_date.gte": /^\d{4}-\d{2}-\d{2}$/,
      "air_date.lte": /^\d{4}-\d{2}-\d{2}$/,
      sort_by: /^popularity\.desc$/,
    } : {}),
  } : p === "rawg" ? {
    page: /^(?:[1-9]|[1-4][0-9]|50)$/, page_size: /^(?:[1-9]|1[0-9]|20)$/,
    search: /^[^\x00-\x1f\x7f]{1,120}$/u, ordering: /^-(added|released)$/,
    dates: /^[0-9]{4}-[0-9]{2}-[0-9]{2},[0-9]{4}-[0-9]{2}-[0-9]{2}$/,
  } : {
    s: /^[^\x00-\x1f\x7f]{1,120}$/u, i: /^tt[0-9]{1,12}$/,
    type: /^movie$/, page: /^(?:[1-9]|[1-4][0-9]|50)$/, plot: /^(short|full)$/,
  };
  const url = new URL("https://" + hosts[p] + path);
  for (const name of Object.keys(params).sort()) {
    const value = params[name];
    if (!Object.hasOwn(validators, name) || typeof value !== "string" || !validators[name].test(value)) {
      throw new Error("parameter");
    }
    url.searchParams.set(name, value);
  }
  if (p === "omdb" && Number(url.searchParams.has("s")) + Number(url.searchParams.has("i")) !== 1) throw new Error("identifier");
  if (p === "tmdb" && path.startsWith("/3/search/")) {
    if (!url.searchParams.has("query")) throw new Error("query");
    url.searchParams.set("include_adult", "false");
  }
  if (p === "tmdb" && path === "/3/discover/tv") {
    const first = url.searchParams.get("first_air_date.gte");
    const last = url.searchParams.get("first_air_date.lte");
    const airStart = url.searchParams.get("air_date.gte");
    const airEnd = url.searchParams.get("air_date.lte");
    const validRange = (start: string | null, end: string | null) => {
      if (!start || !end) return false;
      const a = Date.parse(start), b = Date.parse(end);
      return Number.isFinite(a) && Number.isFinite(b) && b >= a &&
        b - a <= 91 * 86400000;
    };
    if (!last || !((!airStart && !airEnd && validRange(first, last)) ||
        (!first && validRange(airStart, airEnd) && last < airStart!))) {
      throw new Error("date range");
    }
    url.searchParams.set("include_adult", "false");
    url.searchParams.set("sort_by", "popularity.desc");
  }
  url.searchParams.sort();
  return url;
}

// Only structured public searches and IDs; no client-provided APICalypse.
function igdbRoute(path: string, params: Record<string, unknown>): URL {
  const url = new URL("https://api.igdb.com" + (path === "/v4/games" ? "/v4/games" : "/v4/game_time_to_beats"));
  if (path === "/v4/games" && Object.keys(params).length === 1 &&
      typeof params.title === "string" && /^[^\x00-\x1f\x7f]{1,120}$/u.test(params.title)) {
    url.searchParams.set("title", params.title);
    return url;
  }
  if (path === "/v4/games" && Object.keys(params).length === 2 &&
      params.metadata === "1" && typeof params.title === "string" &&
      /^[^\x00-\x1f\x7f]{1,120}$/u.test(params.title)) {
    url.searchParams.set("title", params.title);
    url.searchParams.set("metadata", "1");
    return url;
  }
  if (path === "/v4/games" && Object.keys(params).length === 1 &&
      typeof params.id === "string" && /^[1-9][0-9]{0,11}$/.test(params.id)) {
    url.searchParams.set("id", params.id);
    return url;
  }
  if (path === "/v4/game_time_to_beats" && Object.keys(params).length === 1 &&
      typeof params.id === "string" && /^[1-9][0-9]{0,11}$/.test(params.id)) {
    url.searchParams.set("id", params.id);
    return url;
  }
  throw new Error("igdb parameters");
}
export function igdbQuery(url: URL): string {
  if (url.pathname === "/v4/games") {
    const fields = "id,name,first_release_date,cover.image_id,summary,platforms.name,genres.name,url,aggregated_rating,aggregated_rating_count,rating,rating_count";
    const id = url.searchParams.get("id");
    if (id) return "fields " + fields + "; where id = " + id + "; limit 1;";
    const title = url.searchParams.get("title")!;
    const escaped = title.replaceAll("\\", "\\\\").replaceAll('"', '\\"');
    if (url.searchParams.get("metadata") === "1")
      return 'search "' + escaped + '"; fields ' + fields + '; limit 15;';
    return 'search "' + escaped + '"; fields id,name,first_release_date; limit 50;';
  }
  return "fields game_id,hastily,normally,completely,count; where game_id = " +
    url.searchParams.get("id") + "; limit 1;";
}
