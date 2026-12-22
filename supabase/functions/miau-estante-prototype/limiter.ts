// The caller supplies only the gateway's pseudonym, never a raw client address.
export const isEstanteRateKey = (key: unknown): key is string =>
  typeof key === "string" && key.length === 68 && /^net:[0-9a-f]{64}$/.test(key);

export function createEstanteLimiter(config: {
  origin: string; serviceKey: string; fetcher?: typeof fetch;
}): (rateKey: string, route: string) => Promise<boolean> {
  const origin = new URL(config.origin);
  if (origin.protocol !== "https:" || origin.origin !== config.origin || !config.serviceKey) {
    throw Error("Invalid limiter configuration");
  }
  const request = config.fetcher ?? fetch;
  const endpoint = new URL("/rest/v1/rpc/miauboxd_estante_consume", origin);
  return async (rateKey, route) => {
    if (!isEstanteRateKey(rateKey)) throw Error("Unverified rate key");
    const response = await request(endpoint, {
      method: "POST",
      redirect: "error",
      headers: {
        apikey: config.serviceKey,
        authorization: "Bearer " + config.serviceKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({p_rate_key: rateKey, p_route: route}),
      signal: AbortSignal.timeout(3000),
    });
    if (!response.ok) throw Error("Limiter unavailable");
    const decision: unknown = await response.json();
    if (typeof decision !== "boolean") throw Error("Invalid limiter decision");
    return decision;
  };
}
