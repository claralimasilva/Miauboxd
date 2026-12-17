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
export function notification(kind: string, key: string) {
  const body = kind === "episode" ? "Há um episódio novo disponível." :
    kind === "reminder" ? "Você tem um lembrete de obra." :
    kind === "social" ? "Há uma nova interação na Conta Miau." :
    "Notificações Web do Miauboxd.";
  return {title:"Miauboxd",body,tag:key.slice(0,128),url:"./"};
}
