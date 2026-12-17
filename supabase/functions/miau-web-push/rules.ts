export function allowedEndpoint(raw: string): URL | null {
  if (raw.length > 2048) return null;
  try {
    const url = new URL(raw);
    if (url.protocol !== "https:" || url.port || url.username || url.password || url.hash || url.pathname === "/") return null;
    if (!["fcm.googleapis.com","updates.push.services.mozilla.com","web.push.apple.com"].includes(url.hostname) &&
      !/^[a-z0-9-]+\.notify\.windows\.com$/.test(url.hostname)) return null;
    return url;
  } catch { return null; }
}
// Accept only a relative public catalog link. No user-supplied titles or
// arbitrary external navigation are needed to identify the work.
export function workDestination(raw: unknown): string {
  if (typeof raw !== "string" || raw.length > 256 || !raw.startsWith("./?")) return "./";
  try {
    const url = new URL(raw, "https://claralimasilva.github.io/Miauboxd/");
    if (url.origin !== "https://claralimasilva.github.io" || url.pathname !== "/Miauboxd/" || url.hash || [...url.searchParams.keys()].sort().join(",") !== "k,t,w" || url.searchParams.get("t") !== "Obra") return "./";
    const kind=url.searchParams.get("k")??"", id=url.searchParams.get("w")??"";
    const patterns:Record<string,RegExp>={series:/^(tmdb:tv:[0-9]{1,12}|imdb:tt[0-9]{1,12}|tvmaze:[0-9]{1,12})$/,film:/^(tmdb:movie:[0-9]{1,12}|imdb:tt[0-9]{1,12})$/,anime:/^(mal|anilist):[0-9]{1,12}$/,game:/^rawg:[0-9]{1,12}$/};
    return Object.hasOwn(patterns,kind)&&patterns[kind].test(id)?"./?"+new URLSearchParams({w:id,k:kind,t:"Obra"}):"./";
  } catch { return "./"; }
}
export function notification(kind: string, key: string, destination: unknown = "./") {
  const body = kind === "episode" ? "Há um episódio novo disponível." :
    kind === "reminder" ? "Você tem um lembrete de obra." :
    kind === "social" ? "Há uma nova interação na Conta Miau." :
    "Notificações Web do Miauboxd.";
  return {title:"Miauboxd",body,tag:key.slice(0,128),url:workDestination(destination)};
}
