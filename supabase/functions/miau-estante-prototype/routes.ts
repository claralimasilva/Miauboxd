// Disabled prototype: no Deno.serve, production credentials, IAM, or bindings.
type Identity = { owner: string; kind: "account" | "device" };
type Item = { id: string; workId: string; title: string; author: string; bytes: number };
type Pending = Item & { staging: string; readyKey: string };
export const MAX_BYTES = 32 * 1024 * 1024;
const UPLOAD_SECONDS = 300;
const DOWNLOAD_SECONDS = 60;
export interface EstantePorts {
  verify(bearer: string): Promise<Identity | null>;
  // Atomic owner quota (ready and outstanding reservations), capped total and
  // count. Expired reservations are cleaned without exposing staging objects.
  reserve(owner: string, item: Omit<Item, "id">, ttl: number): Promise<Pending | null>;
  pending(owner: string, id: string): Promise<Pending | null>;
  // Final commit must reject deleted/expired reservations and be idempotent
  // for the exact immutable version; failed promotion needs orphan cleanup.
  claimPromotion(owner: string, id: string, version: string): Promise<boolean>;
  ready(owner: string, id: string, version: string, s3Version: string): Promise<boolean>;
  list(owner: string, cursor: string | null): Promise<{ items: Item[]; nextCursor: string | null }>;
  readable(owner: string, id: string): Promise<string | null>;
  // Revoke catalog visibility atomically, then queue idempotent object deletion.
  remove(owner: string, id: string): Promise<boolean>;
  signUpload(key: string, bytes: number, mime: string, ttl: number): Promise<{ method: "PUT"; url: string }>;
  // Must pin an immutable S3 VersionId (or fail), verify exact length and
  // validate EPUB using a bounded ZIP parser with no extraction/network.
  verifyEpub(staging: string, bytes: number): Promise<string | null>;
  promote(staging: string, version: string, readyKey: string): Promise<string>;
  signDownload(key: string, ttl: number): Promise<string>;
  // Mandatory trusted ingress limit; must not trust client-forwarded IP.
  limit(req: Request, action: string): Promise<boolean>;
  // All pairing operations atomic, expiring and rate-limited. Only store
  // digests of high-entropy secrets. Confirm consumes code for one device.
  pairStart(): Promise<{ code: string; pollSecret: string; expiresIn: number }>;
  pairPoll(secret: string): Promise<{ state: "pending" } | { state: "paired"; token: string } | null>;
  pairConfirm(owner: string, code: string): Promise<string | null>;
  pairRevoke(owner: string, device: string): Promise<boolean>;
}
const pattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const text = (value: unknown, max: number): value is string =>
  typeof value === "string" && [...value].length <= max && !/[\p{Cc}\p{Cf}]/u.test(value);
const uuid = (value: unknown): value is string => typeof value === "string" && pattern.test(value);
const reply = (body: object, status = 200) => Response.json(body, {
  status, headers: { "cache-control": "no-store", "x-content-type-options": "nosniff" },
});
const fail = (status: number) => reply({ error: status }, status);
const keys = (body: Record<string, unknown>, allowed: string[]) =>
  Object.keys(body).every((key) => key === "action" || allowed.includes(key));

const accountActions = new Set(["begin", "finalize", "list", "remove"]);
const deviceActions = new Set(["pair_start", "pair_poll", "pair_confirm", "pair_revoke", "download"]);

export function createEstanteHandler(
  ports: EstantePorts,
  origins: readonly string[] = [],
  { deviceAccess = false }: { deviceAccess?: boolean } = {},
) {
  async function handle(req: Request): Promise<Response> {
    if (req.method !== "POST") return fail(405);
    if (req.headers.get("content-type")?.split(";")[0] !== "application/json") return fail(415);
    const reader = req.body?.getReader();
    if (!reader) return fail(400);
    const buffer = new Uint8Array(4096);
    let used = 0;
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      if (chunk.value.length + used > buffer.length) {
        await reader.cancel();
        return fail(413);
      }
      buffer.set(chunk.value, used);
      used += chunk.value.length;
    }
    let b: Record<string, unknown>;
    try {
      b = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(buffer.subarray(0, used)));
    } catch { return fail(400); }
    if (!b || Array.isArray(b) || typeof b !== "object" || typeof b.action !== "string") return fail(400);
    const a = b.action;
    if (!accountActions.has(a) && !deviceActions.has(a)) return fail(400);
    if (deviceActions.has(a) && deviceAccess !== true) return fail(404);
    const bearer = /^Bearer ([^\s]{1,4096})$/.exec(req.headers.get("authorization") ?? "");
    // The owner-only endpoint never resolves an e-reader token in the ledger.
    if (deviceAccess !== true && bearer?.[1].startsWith("miau_device_")) return fail(403);
    if (!await ports.limit(req, a)) return fail(429);
    if (a === "pair_start") return keys(b, []) ? reply(await ports.pairStart()) : fail(400);
    if (a === "pair_poll") {
      if (!keys(b, ["pollSecret"]) || typeof b.pollSecret !== "string" ||
          !/^[A-Za-z0-9_-]{43,128}$/.test(b.pollSecret)) return fail(400);
      const result = await ports.pairPoll(b.pollSecret);
      return result ? reply(result) : fail(404);
    }
    const identity = bearer ? await ports.verify(bearer[1]) : null;
    if (!identity) return fail(401);
    const {owner,kind} = identity;
    if (deviceAccess !== true && kind !== "account") return fail(403);
    if (a === "list") {
      if (!keys(b, ["cursor"]) || (b.cursor != null && !uuid(b.cursor))) return fail(400);
      const page = await ports.list(owner, b.cursor as string | null ?? null);
      return reply({ items: page.items.map(({id, workId, title, author, bytes}) =>
        ({id, workId, title, author, bytes})), nextCursor: page.nextCursor });
    }
    if (a === "download") {
      if (!keys(b, ["id"]) || !uuid(b.id)) return fail(400);
      const key = await ports.readable(owner, b.id);
      if (!key?.startsWith("ready/")) return fail(404);
      return reply({ url: await ports.signDownload(key, DOWNLOAD_SECONDS), expiresIn: DOWNLOAD_SECONDS });
    }
    if (kind !== "account") return fail(403);
    if (a === "pair_confirm") {
      if (!keys(b, ["code"]) || typeof b.code !== "string" || !/^[A-Z0-9]{6,12}$/.test(b.code)) return fail(400);
      const deviceId = await ports.pairConfirm(owner, b.code);
      return deviceId ? reply({deviceId}) : fail(404);
    }
    if (a === "pair_revoke") {
      if (!keys(b, ["deviceId"]) || !uuid(b.deviceId)) return fail(400);
      return await ports.pairRevoke(owner, b.deviceId) ? reply({revoked: true}) : fail(404);
    }
    if (a === "begin") {
      const { bytes, workId, title, author } = b;
      if (!keys(b, ["bytes", "workId", "title", "author"]) || typeof bytes !== "number" ||
          !Number.isInteger(bytes) || bytes < 1 || bytes > MAX_BYTES ||
          !text(workId, 240) || !workId.trim() || !text(title, 240) || !title.trim() ||
          !text(author, 240)) return fail(400);
      const p = await ports.reserve(owner, { bytes, workId, title: title.trim(), author: author.trim() }, UPLOAD_SECONDS);
      if (!p) return fail(409);
      if (!p.staging.startsWith("staging/")) return fail(500);
      const upload = await ports.signUpload(p.staging, bytes, "application/epub+zip", UPLOAD_SECONDS);
      return reply({id: p.id, upload, expiresIn: UPLOAD_SECONDS}, 201);
    }
    if (!keys(b, ["id"]) || !uuid(b.id)) return fail(400);
    if (a === "remove") return await ports.remove(owner, b.id) ? reply({removed: true}) : fail(404);
    const p = await ports.pending(owner, b.id);
    if (!p) return fail(404);
    if (!p.staging.startsWith("staging/") || !p.readyKey.startsWith("ready/")) return fail(500);
    const version = await ports.verifyEpub(p.staging, p.bytes);
    if (!version) return fail(422);
    if (!await ports.claimPromotion(owner, p.id, version)) return fail(409);
    const s3Version = await ports.promote(p.staging, version, p.readyKey);
    if (!await ports.ready(owner, p.id, version, s3Version)) return fail(409);
    return reply({id: p.id, bytes: p.bytes});
  }
  return async (req: Request) => {
    const origin = req.headers.get("origin");
    if (origin && !origins.includes(origin)) return fail(403);
    let response: Response;
    try {
      response = req.method === "OPTIONS" && origin
        ? new Response(null, {status: 204})
        : await handle(req);
    } catch { response = fail(503); }
    if (origin) {
      response.headers.set("access-control-allow-origin", origin);
      response.headers.set("access-control-allow-methods", "POST, OPTIONS");
      response.headers.set("access-control-allow-headers", "Authorization, Content-Type");
      response.headers.set("vary", "Origin");
    }
    return response;
  };
}
