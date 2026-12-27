// Public metadata only. Never accept a URL, headers, credentials or user data.
export type Provider = "tmdb" | "omdb" | "rawg" | "igdb" | "opencritic" | "ggdeals" | "itad";
const hosts = {tmdb: "api.themoviedb.org", omdb: "www.omdbapi.com", rawg: "api.rawg.io"};
export function catalogRoute(provider: string, path: string, params: Record<string, unknown>): URL {
  if (provider === "itad") return itadRoute(path, params);
  if (provider === "ggdeals") return ggDealsRoute(path, params);
  if (provider === "opencritic") return openCriticRoute(path, params);
  if (provider === "igdb") return igdbRoute(path, params);
  if (!Object.hasOwn(hosts, provider)) throw new Error("provider");
  const p = provider as Exclude<Provider, "igdb" | "opencritic" | "ggdeals" | "itad">;
  const allowedPath = p === "tmdb"
    ? /^\/3\/(?:trending\/(?:tv|movie)\/week|search\/(?:tv|movie|person)|discover\/tv|(?:tv|movie)\/(?:popular|now_playing|on_the_air|[1-9][0-9]{0,11}(?:\/watch\/providers|\/credits|\/external_ids|\/reviews|\/similar|\/season\/[0-9]{1,4}(?:\/episode\/[0-9]{1,4})?)?)|person\/[1-9][0-9]{0,11}(?:\/combined_credits)?|find\/tt[0-9]{1,12})$/.test(path)
    : p === "rawg" ? /^\/api\/games(?:\/[1-9][0-9]{0,11}(?:\/stores)?)?$/.test(path) : path === "/";
  if (!allowedPath) throw new Error("path");
  // Similarity is one explicit first-page lookup from a verified work.
  if (p === "tmdb" && path.endsWith("/similar") &&
      (Object.keys(params).length !== 2 ||
       params.language !== "pt-BR" || params.page !== "1")) {
    throw new Error("similar parameters");
  }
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

export function openCriticRoute(path: string, params: Record<string, unknown>): URL {
  const url = new URL("https://opencritic-api.p.rapidapi.com");
  if (path === "/game/search" && Object.keys(params).length === 1 &&
      typeof params.criteria === "string" && /^[^\x00-\x1f\x7f]{2,120}$/u.test(params.criteria.trim())) {
    url.pathname = path;
    url.searchParams.set("criteria", params.criteria.trim().replace(/\s+/g, " ").toLowerCase());
    return url;
  }
  if (/^\/(?:game|review\/game)\/[1-9][0-9]{0,10}$/.test(path) &&
      Object.keys(params).length === 0) {
    url.pathname = path;
    return url;
  }
  throw new Error("opencritic parameters");
}

// Drop snippets, raw URLs with credentials and unneeded upstream fields.
function publicLink(value: unknown): string | undefined {
  if (typeof value !== "string" || value.length > 1000) return;
  try {
    const url = new URL(value);
    if (url.protocol === "https:" && !url.username && !url.password &&
        !url.port && /^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(url.hostname) &&
        !/^[0-9.]+$/.test(url.hostname) && !/\.(local|internal|test|localhost)$/i.test(url.hostname)) return url.href;
  } catch { /* invalid */ }
}
export function openCriticPublicData(path: string, data: unknown): unknown {
  const string = (v: unknown) => typeof v === "string" ? v.slice(0, 200) : undefined;
  const number = (v: unknown) => typeof v === "number" && Number.isFinite(v) ? v : undefined;
  const game = (r: Record<string, unknown>) => ({
    id: number(r.id), name: string(r.name), firstReleaseDate: string(r.firstReleaseDate),
    topCriticScore: number(r.topCriticScore), numReviews: number(r.numReviews),
    platforms: (Array.isArray(r.Platforms) ? r.Platforms : Array.isArray(r.platforms) ? r.platforms : [])
      .slice(0,20).map((p) => typeof p === "string" ? string(p) : string(p?.name ?? p?.shortName)).filter(Boolean),
  });
  if (path === "/game/search") {
    if (!Array.isArray(data)) throw new Error("provider_invalid");
    return data.filter(r=>r && typeof r === "object").slice(0,20).map(game);
  }
  if (path.startsWith("/review/game/")) {
    if (!Array.isArray(data)) throw new Error("provider_invalid");
    return data.filter(r=>r && typeof r === "object").slice(0,20).map(r => ({
      outlet: string(r.Outlet?.name ?? r.outlet?.name ?? r.outlet),
      authors: (Array.isArray(r.Authors) ? r.Authors : Array.isArray(r.authors) ? r.authors : [])
        .slice(0,5).map((a: unknown) => typeof a === "string" ? string(a) : string((a as Record<string,unknown>)?.name)).filter(Boolean),
      publishedDate: string(r.publishedDate), language: string(r.language),
      score: number(r.score), url: publicLink(r.externalUrl),
    })).filter(r=>r.outlet && r.url);
  }
  if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("provider_invalid");
  return game(data as Record<string, unknown>);
}

// Start with exact Steam app IDs only; never guess editions from a title.
export function ggDealsRoute(path: string, params: Record<string, unknown>): URL {
  if (path !== "/v1/prices/by-steam-app-id/" || Object.keys(params).length !== 2 ||
      params.region !== "br" || typeof params.ids !== "string" ||
      !/^[1-9][0-9]{0,9}$/.test(params.ids) || Number(params.ids) > 4294967295) {
    throw new Error("ggdeals parameters");
  }
  const url = new URL("https://api.gg.deals" + path);
  url.searchParams.set("ids", params.ids);
  url.searchParams.set("region", "br");
  return url;
}

// The API publishes only the four lowest prices, not a discount or store.
export function ggDealsPublicData(id: string, input: unknown, now = new Date()): unknown {
  if (!input || typeof input !== "object") throw new Error("provider_invalid");
  const envelope = input as Record<string, unknown>;
  if (envelope.success !== true || !envelope.data || typeof envelope.data !== "object" ||
      !Object.hasOwn(envelope.data, id)) throw new Error("provider_invalid");
  const raw = (envelope.data as Record<string, unknown>)[id];
  if (raw === null) return {appId:id, region:"br", checkedAt:now.toISOString(), offer:null};
  if (!raw || typeof raw !== "object") throw new Error("provider_invalid");
  const row = raw as Record<string, unknown>;
  if (typeof row.title !== "string" || !row.title.trim() ||
      typeof row.url !== "string" || row.url.length > 500) throw new Error("provider_invalid");
  const link = new URL(row.url);
  if (link.origin !== "https://gg.deals" || link.username || link.password ||
      link.search || link.hash || !/^\/game\/[a-z0-9-]+\/$/i.test(link.pathname)) throw new Error("provider_invalid");
  const p = row.prices as Record<string, unknown> | null;
  if (!p || p.currency !== "BRL") throw new Error("provider_invalid");
  const cents = (value: unknown) => {
    if (value === null) return null;
    if (typeof value !== "string" || !/^\d{1,7}(?:\.\d{1,2})?$/.test(value)) throw new Error("provider_invalid");
    const [whole, fraction = ""] = value.split(".");
    return Number(whole) * 100 + Number(fraction.padEnd(2,"0"));
  };
  return {appId:id,region:"br",checkedAt:now.toISOString(),offer:{
    title:row.title.slice(0,200),url:link.href,currency:"BRL",
    currentRetail:cents(p.currentRetail),currentKeyshops:cents(p.currentKeyshops),
    historicalRetail:cents(p.historicalRetail),historicalKeyshops:cents(p.historicalKeyshops),
  }};
}

// ITAD is a separate, explicitly authorized provider. No data is shared with
// other price services. Only a confirmed Steam App ID may select a game.
const itadUuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function itadRoute(path: string, params: Record<string, unknown>): URL {
  if (path !== "/games/lookup/v1" || Object.keys(params).length !== 2 ||
      params.country !== "BR" || typeof params.appid !== "string" ||
      !/^[1-9][0-9]{0,9}$/.test(params.appid) || Number(params.appid) > 4294967295)
    throw new Error("itad parameters");
  const url = new URL("https://api.isthereanydeal.com" + path);
  url.searchParams.set("appid", params.appid);
  return url;
}

export function itadLookupId(input: unknown): string | null {
  if (!input || typeof input !== "object") throw new Error("provider_invalid");
  const row = input as {found?:unknown;game?:{id?:unknown;type?:unknown}};
  if (row.found === false) return null;
  if (row.found !== true || typeof row.game?.id !== "string" || !itadUuid.test(row.game.id))
    throw new Error("provider_invalid");
  return row.game.type === "game" ? row.game.id : null;
}

export function itadPublicData(appId: string, id: string, input: unknown, now = new Date()) {
  if (!itadUuid.test(id) || !input || typeof input !== "object") throw new Error("provider_invalid");
  const rows = (input as {prices?:unknown}).prices;
  if (!Array.isArray(rows)) throw new Error("provider_invalid");
  const matches = rows.filter(r => r && r.id === id);
  if (matches.length !== 1) throw new Error("provider_invalid");
  const row = matches[0];
  const safeUrl = (value: unknown): string => {
    if (typeof value !== "string" || value.length > 1500) throw new Error("provider_invalid");
    const url = new URL(value);
    if (url.protocol !== "https:" || url.username || url.password || url.port ||
        !["isthereanydeal.com","www.isthereanydeal.com","next.isthereanydeal.com","itad.link"].includes(url.hostname))
      throw new Error("provider_invalid");
    // Preserve provider tracking/affiliate parameters, not a rewritten URL.
    return value;
  };
  const amount = (value: unknown): number => {
    const p = value as {currency?:unknown;amountInt?:unknown}|null;
    if (!p || p.currency !== "BRL" || typeof p.amountInt !== "number" ||
        !Number.isSafeInteger(p.amountInt) || p.amountInt < 0 || p.amountInt > 999999999)
      throw new Error("provider_invalid");
    return p.amountInt;
  };
  const current = row.current;
  if (current != null && current.shop?.id !== 61) throw new Error("provider_invalid");
  const date = current?.expiry == null ? null : Date.parse(current.expiry);
  const valid = current != null && (date === null || (Number.isFinite(date) && date > now.getTime()));
  const shop = (name: unknown) => {
    if (typeof name !== "string" || !name.trim() || name.length > 200) throw new Error("provider_invalid");
    return name;
  };
  const cut = current?.cut;
  if (valid && (!Number.isInteger(cut) || cut < 0 || cut > 100)) throw new Error("provider_invalid");
  return {source:"itad",appId,region:"br",checkedAt:now.toISOString(),offer:{
    currency:"BRL",url:safeUrl(row.urls?.game),
    currentRetail:valid ? amount(current.price) : null,
    regularRetail:valid ? amount(current.regular) : null,
    discount:valid ? cut : null,
    shop:valid ? shop(current.shop?.name) : null,
    dealUrl:valid ? safeUrl(current.url) : null,
    expiry:valid ? current.expiry : null,
  }};
}

// Never extend a promotional price beyond the provider's reported expiry.
export function itadCacheExpires(quote: {checkedAt:string;offer?:{discount?:number|null;expiry?:string|null}|null}): string {
  const checked = Date.parse(quote.checkedAt);
  const expiry = Date.parse(quote.offer?.expiry ?? "");
  const hasExpiry = (quote.offer?.discount ?? 0) > 0 && Number.isFinite(expiry) && expiry > checked;
  return new Date(hasExpiry ? Math.min(checked+7*86400000,expiry) : checked+86400000).toISOString();
}
