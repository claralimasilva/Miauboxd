import { MAX_BYTES, socialMedia } from './social-media.ts'
import type { MediaDependencies, MediaType, MediaVariant, Target } from './social-media.ts'

interface HttpDependencies extends MediaDependencies {
  // Use signature-validated auth.getUser/token verification, not decoded JWT claims.
  authenticate(token: string): Promise<string | null>
  // Enforce source body/attempt rate limit before reading upload bytes.
  permit(actor: string, operation: 'presence' | 'upload' | 'read' | 'delete'): Promise<boolean>
  // Must select only metadata via user's caller-JWT RLS; service-role bypass is forbidden.
  presence(token: string, targets: Target[]): Promise<Array<{ id: string; type: MediaType; giphyId?: string } | null>>
  // Must resolve exact parent and owner before retiring the requested attachment.
  retire(actor: string, target: Target, attachment: string): Promise<boolean>
  // Store only the chosen GIF ID, never call GIPHY or write it into S3.
  linkGif?(actor: string, target: Target, giphyId: string): Promise<string | null>
  allowBinary?: boolean
}
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
const GIF_ID = /^[a-zA-Z0-9]{1,64}$/
const isUuid = (x: unknown): x is string => typeof x === 'string' && UUID.test(x)
function int(x: unknown, max: number): number | null {
  if (typeof x === 'string' && /^(0|[1-9][0-9]{0,5})$/.test(x)) x = Number(x)
  return typeof x === 'number' && Number.isInteger(x) && x >= 0 && x <= max ? x : null
}
function target(x: Record<string, unknown>): Target | null {
  if (x.kind === 'publication' && isUuid(x.id)) return { kind: 'publication', id: x.id.toLowerCase() }
  const mediaKind = int(x.mediaKind, 4), episode = int(x.episode, 100000)
  if (x.kind !== 'review' || !isUuid(x.owner) || mediaKind === null || episode === null ||
      typeof x.catalogId !== 'string' || !x.catalogId.length || x.catalogId.length > 80 ||
      /[\u0000-\u001f\u007f]/.test(x.catalogId)) return null
  return { kind: 'review', owner: x.owner.toLowerCase(), mediaKind, catalogId: x.catalogId, episode }
}
async function bounded(req: Request, max: number): Promise<Uint8Array | null> {
  if (req.body === null) return null
  const length = req.headers.get('content-length')
  if (length !== null && (!/^\d{1,12}$/.test(length) || Number(length) > max)) {
    await req.body.cancel()
    return null
  }
  const reader = req.body.getReader()
  const chunks: Uint8Array[] = []
  let size = 0
  try {
    while (true) {
      const { done, value } = await reader.read()
      if (done) break
      size += value.byteLength
      if (size > max) { await reader.cancel(); return null }
      chunks.push(value)
    }
  } finally { reader.releaseLock() }
  if (!size || (length !== null && Number(length) !== size)) return null
  const bytes = new Uint8Array(size)
  let cursor = 0
  for (const chunk of chunks) { bytes.set(chunk, cursor); cursor += chunk.byteLength }
  return bytes
}
function wrap(status: number, body?: unknown): Response {
  const headers = { 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' }
  return body === undefined ? new Response(null, { status, headers }) : Response.json(body, { status, headers })
}
export function socialMediaHttp(deps: HttpDependencies, enabled = false) {
  const api = socialMedia(deps, enabled)
  return async (req: Request): Promise<Response> => {
    if (!enabled) return wrap(404)
    try {
      const url = new URL(req.url)
      const presence = url.pathname.endsWith('/miauboxd-social-media/presence')
      if (!presence && !url.pathname.endsWith('/miauboxd-social-media')) return wrap(404)
      if (presence ? req.method !== 'POST' : !['GET','POST','DELETE'].includes(req.method)) return wrap(405)
      const auth = req.headers.get('authorization')?.match(/^Bearer ([A-Za-z0-9._-]{1,8192})$/)
      if (!auth) return wrap(401)
      const actor = await deps.authenticate(auth[1])
      if (!isUuid(actor)) return wrap(401)
      const operation = presence ? 'presence' : req.method==='POST' ? 'upload' : req.method==='GET' ? 'read' : 'delete'
      if (!await deps.permit(actor, operation)) return wrap(429)
      if (presence) {
        if (req.headers.get('content-type') !== 'application/json') return wrap(415)
        const bytes = await bounded(req, 16 * 1024)
        if (!bytes) return wrap(413)
        let data
        try { data = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes)) } catch { return wrap(400) }
        if (!Array.isArray(data?.targets) || data.targets.length > 50) return wrap(400)
        const targets = data.targets.map((v: unknown) => v && typeof v === 'object' && !Array.isArray(v)
          ? target(v as Record<string, unknown>) : null)
        if (targets.some((v: Target | null) => !v)) return wrap(400)
        const items = await deps.presence(auth[1], targets)
        if (items.length !== targets.length) return wrap(503)
        return wrap(200, {items: items.map(item => item && ({
          id:item.id,type:item.type,
          ...(item.type === 'image/gif' && item.giphyId && GIF_ID.test(item.giphyId) ? { giphyId:item.giphyId } : {}),
        }))})
      }
      const params = Object.fromEntries(url.searchParams)
      if (Object.keys(params).length !== Array.from(url.searchParams).length) return wrap(400)
      const parsed = target(params)
      if (!parsed) return wrap(400)
      if (operation === 'upload') {
        if (parsed.kind === 'review' && parsed.owner !== actor.toLowerCase()) return wrap(404)
        const mime = req.headers.get('content-type') ?? ''
        if (mime === 'application/vnd.miauboxd.giphy+json') {
          if (!deps.linkGif) return wrap(404)
          const bytes = await bounded(req, 256)
          if (!bytes) return wrap(413)
          let body
          try { body = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes)) } catch { return wrap(400) }
          const giphyId = body?.giphyId
          if (!body || Object.keys(body).length !== 1 || typeof giphyId !== 'string' || !GIF_ID.test(giphyId)) return wrap(400)
          const id = await deps.linkGif(actor, parsed, giphyId)
          return isUuid(id) ? wrap(201, {id,type:'image/gif',giphyId}) : wrap(409)
        }
        if (deps.allowBinary === false) return wrap(404)
        if (!['image/jpeg','image/png','image/gif','image/webp'].includes(mime)) return wrap(415)
        const bytes = await bounded(req, MAX_BYTES)
        if (!bytes) return wrap(413)
        const res = await api.upload(actor, parsed, bytes, mime)
        return res.ok ? wrap(201, await res.json()) : wrap(res.status)
      }
      if (!isUuid(params.attachmentId)) return wrap(400)
      if (operation === 'delete') return wrap(await deps.retire(actor,parsed,params.attachmentId) ? 204 : 404)
      if (deps.allowBinary === false) return wrap(404)
      const rawVariant = params.variant
      if (rawVariant !== undefined && rawVariant !== 'full' && rawVariant !== 'thumb') return wrap(400)
      const variant: MediaVariant = rawVariant === 'thumb' ? 'thumb' : 'full'
      // RLS gate receives verified caller token, even though the storage adapter is privileged.
      const visible = await deps.presence(auth[1], [parsed])
      if (visible.length !== 1 || visible[0]?.id !== params.attachmentId || visible[0]?.giphyId) return wrap(404)
      const res = await api.read(actor, parsed, params.attachmentId, variant)
      return res.ok ? res : wrap(res.status)
    } catch { return wrap(503) }
  }
}
