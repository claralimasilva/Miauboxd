import type { Provider } from "./routes.ts";

// These call one fixed endpoint, so a 404 means the service changed or is
// down. Their "no such work" answer is an empty 200 response.
const fixedEndpoint: ReadonlySet<Provider> = new Set<Provider>(["igdb", "ggdeals"]);

/** Reply for an unsuccessful provider status. A missing work is an answer, not an outage. */
export function providerFailure(provider: Provider, status: number): {status: number, code: string} {
  if (status === 429) return {status: 429, code: "provider_unavailable"};
  if (status === 404 && !fixedEndpoint.has(provider)) return {status: 404, code: "not_found"};
  return {status: 502, code: "provider_unavailable"};
}

/**
 * OMDb reports everything with status 200. Only its explicit messages mean
 * "no such work". Because catalogRoute validates `i` as `^tt[0-9]{1,12}$`
 * before contacting OMDb, "Incorrect IMDb ID." means the ID does not exist
 * in OMDb rather than an upstream outage.
 */
export function omdbNotFound(error: unknown): boolean {
  return typeof error === "string" &&
    /^(?:(?:movie|series|season|episode|game)(?: or (?:season|episode))? not found|incorrect imdb id)[!.]?$/i.test(error.trim());
}
