/** Account-only social media backend slice. Storage must be private and versioned.
 * Do not grant a direct client write or read of keys. */
export const MAX_BYTES = 5 * 1024 * 1024
const TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'] as const
export type MediaType = typeof TYPES[number]
export type Target = { kind: 'publication'; id: string } |
  { kind: 'review'; owner: string; mediaKind: number; catalogId: string; episode: number }
type Reservation = { id: string; key: string }
type Ready = Reservation & { type: MediaType; version: string }
export interface MediaDependencies {
  // Atomically check ownership, target, and owner/post quotas; reserve an immutable random
  // social-media/ key. Failed/expired reservations are reclaimed by a separate worker.
  reserve(actor: string, target: Target, type: MediaType): Promise<Reservation | null>
  // Atomically recheck ownership/status; attach only when still permitted.
  finalize(actor: string, target: Target, item: Ready): Promise<boolean>
  // Mark terminal and queue exact-version cleanup (never delete a finalized item).
  // If version is unknown, queue eventual recovery of this reservation's unique key.
  abort(actor: string, item: Reservation, version?: string): Promise<void>
  // Must enforce the same visibility rules as the parent post on every request,
  // including author-only drafts, blocks and deleted parents. Never just check attachment ID.
  authorizedMedia(actor: string | null, target: Target, id: string): Promise<Ready | null>
  // Trusted bounded decoder+encoder: reject malformed and oversized dimensions before full
  // decode, bound total decoded pixels/frames, strip metadata, preserve valid GIF motion.
  sanitize(bytes: Uint8Array, media: MediaType): Promise<Uint8Array>
  // Write once (If-None-Match:*). Return actual non-null immutable S3 version.
  putPrivate(key: string, bytes: Uint8Array, media: MediaType): Promise<string>
  // Read exact version and return bytes via app endpoint, never return a bucket URL to clients.
  getPrivate(key: string, version: string): Promise<ReadableStream<Uint8Array>>
}
function mediaType(bytes: Uint8Array): MediaType | null {
  const prefix = (...expected: number[]) =>
    expected.length <= bytes.length && expected.every((c, i) => bytes[i] === c)
  if (prefix(255, 216, 255)) return TYPES[0]
  if (prefix(137, 80, 78, 71, 13, 10, 26, 10)) return TYPES[1]
  if (prefix(82, 73, 70, 70) && bytes.length >= 12 &&
      [87, 69, 66, 80].every((x, i) => bytes[i + 8] === x)) return TYPES[2]
  if (prefix(71, 73, 70, 56, 55, 97) || prefix(71, 73, 70, 56, 57, 97)) return TYPES[3]
  return null
}
function socialKey(key: string): boolean {
  return /^social-media\/[0-9a-f]{32}$/.test(key)
}
const response = (status: number) => new Response(null, { status })
export function socialMedia(deps: MediaDependencies, enabled = false) {
  return {
    async upload(actor: string | null, target: Target, bytes: Uint8Array, claimedType: string) {
      if (!enabled) return response(404)
      if (!actor) return response(401)
      if (!bytes.length || bytes.length > MAX_BYTES) return response(413)
      const type = mediaType(bytes)
      if (!type || type !== claimedType) return response(415)
      const item = await deps.reserve(actor, target, type)
      if (!item) return response(404)
      let version: string | undefined
      let finalized = false
      try {
        if (!socialKey(item.key)) return response(503)
        let safe: Uint8Array
        try { safe = await deps.sanitize(bytes, type) } catch { return response(422) }
        if (!safe.length || safe.length > MAX_BYTES || mediaType(safe) !== type) return response(422)
        version = await deps.putPrivate(item.key, safe, type)
        if (!version || version === 'null') return response(503)
        finalized = await deps.finalize(actor, target, { ...item, type, version })
        if (!finalized) return response(409)
        return Response.json({ id: item.id, type }, { status: 201 })
      } finally {
        if (!finalized) await deps.abort(actor, item, version)
      }
    },
    async read(actor: string | null, target: Target, id: string) {
      if (!enabled) return response(404)
      const item = await deps.authorizedMedia(actor, target, id)
      if (!item || !socialKey(item.key) || !item.version || item.version === 'null' ||
          !TYPES.includes(item.type)) return response(404)
      return new Response(await deps.getPrivate(item.key, item.version), { headers: {
        'Content-Type': item.type,
        'Cache-Control': 'private, no-store',
        'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': "default-src 'none'; sandbox",
      } })
    },
  }
}
