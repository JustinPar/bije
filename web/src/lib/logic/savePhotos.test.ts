import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import type { Message } from '../api/types'
import { offersSave } from './savePhotos'

interface Facts { kind: Message['kind']; from_me: boolean; deleted: boolean; media: boolean; animated: boolean }

// Shared with the other clients: contract/cases/save_photos.json.
const cases: { save_offer: { name: string; message: Facts; saved: boolean; expect: { menu: boolean } }[] } =
  JSON.parse(readFileSync(new URL('../../../../contract/cases/save_photos.json', import.meta.url), 'utf8'))

const message = (facts: Facts): Message => ({
  id: 'm', conversation_id: 'c', seq: 1, author_id: facts.from_me ? 'me' : 'tom', kind: facts.kind, body: '',
  media_id: facts.media ? 'p1' : null, reply_to_id: null, client_id: null, created_at: '2026-10-20T10:00:00Z', edited_at: null,
  deleted_at: facts.deleted ? '2026-10-20T10:01:00Z' : null,
  image: facts.kind === 'image' ? { mime: facts.animated ? 'image/webp' : 'image/jpeg', width: 4, height: 3, animated: facts.animated } : null,
})

describe('offersSave', () => {
  it('follows save_offer.menu of the shared cases', () => {
    expect(cases.save_offer.length).toBeGreaterThan(5)
    for (const c of cases.save_offer) expect(offersSave(message(c.message), c.saved), c.name).toBe(c.expect.menu)
  })
})
