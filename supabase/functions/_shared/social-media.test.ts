import { test } from 'node:test'
import assert from 'node:assert/strict'
import { socialMedia, MAX_BYTES } from './social-media.ts'
import type { MediaDependencies } from './social-media.ts'

const target = { kind: 'publication', id: 'fixture' } as const
const gif = new TextEncoder().encode('GIF89a')
const key = 'social-media/' + 'a'.repeat(32)
function fixture() {
  const called: string[] = []
  const d: MediaDependencies = {
    reserve: async actor => actor === 'owner' ? { id: 'a', key } : null,
    sanitize: async bytes => { called.push('sanitize'); return bytes },
    putPrivate: async () => { called.push('put'); return 'v1' },
    finalize: async () => { called.push('finalize'); return true },
    abort: async (_actor, _item, version) => { called.push('abort:' + version) },
    authorizedMedia: async actor => actor === 'owner'
      ? { id: 'a', key, type: 'image/gif', version: 'v1' } : null,
    getPrivate: async (_key, version) => {
      called.push('get:' + version)
      return new Response(gif).body!
    },
  }
  return { d, called }
}
test('off by default; untrusted formats, oversized and non-owner denied', async () => {
  const { d, called } = fixture()
  assert.equal((await socialMedia(d).upload('owner', target, gif, 'image/gif')).status, 404)
  const on = socialMedia(d, true)
  assert.equal((await on.upload('owner', target, gif, 'image/svg+xml')).status, 415)
  assert.equal((await on.upload('owner', target, new Uint8Array(MAX_BYTES + 1), 'image/gif')).status, 413)
  assert.equal((await on.upload('other', target, gif, 'image/gif')).status, 404)
  assert.deepEqual(called, [])
})
test('private exact version; public response shares no locator', async () => {
  const { d, called } = fixture()
  const on = socialMedia(d, true)
  const saved = await on.upload('owner', target, gif, 'image/gif')
  assert.equal(saved.status, 201)
  assert.deepEqual(await saved.json(), { id: 'a', type: 'image/gif' })
  assert.equal((await on.read('other', target, 'a')).status, 404)
  const read = await on.read('owner', target, 'a')
  assert.equal(read.headers.get('Cache-Control'), 'private, no-store')
  assert.equal(await read.text(), 'GIF89a')
  assert.deepEqual(called, ['sanitize', 'put', 'finalize', 'get:v1'])
})
test('ownership loss after PUT cleans exact version; decoder rejection never writes', async () => {
  const { d, called } = fixture()
  d.finalize = async () => false
  const on = socialMedia(d, true)
  assert.equal((await on.upload('owner', target, gif, 'image/gif')).status, 409)
  d.sanitize = async () => { throw new Error('bad') }
  assert.equal((await on.upload('owner', target, gif, 'image/gif')).status, 422)
  assert.deepEqual(called, ['sanitize', 'put', 'abort:v1', 'abort:undefined'])
})
test('thumbnail upload stores separate private thumb key, serves thumb on request and falls back to full', async () => {
  const webp = new Uint8Array([82, 73, 70, 70, 4, 0, 0, 0, 87, 69, 66, 80])
  const puts: Array<[string, string]> = []
  const reads: Array<[string, string]> = []
  const d: MediaDependencies = {
    reserve: async actor => actor === 'owner' ? { id: 'a', key } : null,
    sanitize: async bytes => bytes,
    makeThumbnail: async () => ({ bytes: webp, type: 'image/webp', width: 800, height: 600 }),
    putPrivate: async (k, _b, mime) => { puts.push([k, mime]); return k.endsWith('-thumb') ? 'tv1' : 'v1' },
    finalize: async (_a, _t, item) => item.thumbVersion === 'tv1' && item.width === 800,
    abort: async () => {},
    authorizedMedia: async actor => actor === 'owner'
      ? { id: 'a', key, type: 'image/gif', version: 'v1', thumbVersion: 'tv1', thumbType: 'image/webp', width: 800, height: 600 }
      : null,
    getPrivate: async (k, v) => {
      reads.push([k, v])
      return new Response(k.endsWith('-thumb') ? webp : gif).body!
    },
  }
  const on = socialMedia(d, true)
  assert.equal((await on.upload('owner', target, gif, 'image/gif')).status, 201)
  assert.deepEqual(puts, [[key, 'image/gif'], [key + '-thumb', 'image/webp']])
  const thumb = await on.read('owner', target, 'a', 'thumb')
  assert.equal(thumb.status, 200)
  assert.equal(thumb.headers.get('Content-Type'), 'image/webp')
  assert.equal(thumb.headers.get('X-Miau-Media-Variant'), 'thumb')
  const full = await on.read('owner', target, 'a', 'full')
  assert.equal(full.status, 200)
  assert.equal(full.headers.get('Content-Type'), 'image/gif')
  assert.equal(full.headers.get('X-Miau-Media-Variant'), 'full')
  assert.deepEqual(reads, [[key + '-thumb', 'tv1'], [key, 'v1']])
})
