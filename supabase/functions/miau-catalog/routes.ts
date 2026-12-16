// Public metadata only. Never accept a URL, headers, credentials or user data.
export type Provider = "tmdb" | "omdb" | "rawg";
const hosts = {tmdb: "api.themoviedb.org", omdb: "www.omdbapi.com", rawg: "api.rawg.io"};
export function catalogRoute(provider: string, path: string, params: Record<string, unknown>): URL {
  if (!Object.hasOwn(hosts, provider)) throw new Error("provider");
  const p = provider as Provider;
  const allowedPath = p === "tmdb"
    ? /^\/3\/(?:trending\/(?:tv|movie)\/week|search\/(?:tv|movie)|(?:tv|movie)\/(?:popular|now_playing|on_the_air|[1-9][0-9]{0,11}(?:\/watch\/providers|\/external_ids|\/season\/[0-9]{1,4}(?:\/episode\/[0-9]{1,4})?)?)|find\/tt[0-9]{1,12})$/.test(path)
    : p === "rawg" ? /^\/api\/games(?:\/[1-9][0-9]{0,11}(?:\/stores)?)?$/.test(path) : path === "/";
  if (!allowedPath) throw new Error("path");
  const validators: Record<string, RegExp> = p === "tmdb" ? {
    language: /^(pt-BR|en-US)$/, page: /^(?:[1-9]|[1-4][0-9]|50)$/,
    query: /^[^\x00-\x1f\x7f]{1,120}$/u, include_adult: /^false$/,
    external_source: /^imdb_id$/, append_to_response: /^external_ids$/,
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
  url.searchParams.sort();
  return url;
}
