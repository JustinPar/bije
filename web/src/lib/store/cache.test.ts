import 'fake-indexeddb/auto'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { Message, User } from '../api/types'
import type { OutboxItem } from '../outbox/outbox'
import { emptyData, type Data } from '../sync/data'
import { ApiError } from '../api/client'
import { IdbCache, KEPT_MESSAGES, keptSessionAfter, trimmed, withDefaults } from './cache'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }

function message(seq: number): Message {
  return { id: `m${seq}`, conversation_id: 'c', seq, author_id: 'tom', kind: 'text', body: `n°${seq}`, media_id: null, reply_to_id: null, client_id: null, created_at: '2026-10-06T10:00:00Z', edited_at: null, deleted_at: null }
}

const item: OutboxItem = {
  client_id: 'x', conversation_id: 'c', kind: 'text', body: 'En attente', reply_to_id: null, status: 'pending', created_at: '2026-10-16T10:00:00Z',
  jpeg: null, audio: null, duration_ms: null, attachment: null, file: null, media_id: null,
}

beforeEach(async () => {
  await new IdbCache().clear()
})

afterEach(() => vi.restoreAllMocks())

describe('trimmed', () => {
  it('keeps the newest messages of each conversation and their reactions only', () => {
    const data = emptyData()
    data.cursor = 7
    data.messages.c = Array.from({ length: KEPT_MESSAGES + 5 }, (_, i) => message(i + 1))
    data.reactions.m1 = [{ message_id: 'm1', user_id: 'tom', emoji: '👍', created_at: '2026-10-06T10:00:00Z' }]
    data.reactions[`m${KEPT_MESSAGES + 5}`] = [{ message_id: `m${KEPT_MESSAGES + 5}`, user_id: 'tom', emoji: '❤️', created_at: '2026-10-06T10:00:00Z' }]
    const kept = trimmed(data)
    expect(kept.cursor).toBe(7)
    expect(kept.messages.c).toHaveLength(KEPT_MESSAGES)
    expect(kept.messages.c[0].seq).toBe(6)
    expect(Object.keys(kept.reactions)).toEqual([`m${KEPT_MESSAGES + 5}`])
    expect(data.messages.c).toHaveLength(KEPT_MESSAGES + 5)
  })
})

describe('trimmed, private translations', () => {
  it('keeps the translations of the messages kept only', () => {
    const data = emptyData()
    data.messages.c = Array.from({ length: KEPT_MESSAGES + 1 }, (_, i) => message(i + 1))
    const translation = { to: 'fr', from: 'en', label: '🌐 Traduit de l\'anglais', text: 'Salut' }
    data.privateTranslations.m1 = translation
    data.privateTranslations[`m${KEPT_MESSAGES + 1}`] = translation
    expect(Object.keys(trimmed(data).privateTranslations)).toEqual([`m${KEPT_MESSAGES + 1}`])
  })

  it('a copy kept by an older version has none', () => {
    const { privateTranslations: _, ...old } = emptyData()
    expect(withDefaults(old as Data).privateTranslations).toEqual({})
  })
})

describe('IdbCache', () => {
  it('keeps the synced copy and the sends of the signed-in user across a reload', async () => {
    const data = emptyData()
    data.cursor = 3
    data.messages.c = [message(1)]
    await new IdbCache().saveSession({ me: ME, deviceId: 'd', data })
    await new IdbCache().saveOutbox('me', [item])
    const reloaded = new IdbCache()
    const session = await reloaded.loadSession()
    expect(session?.me).toEqual(ME)
    expect(session?.deviceId).toBe('d')
    expect(session?.data.cursor).toBe(3)
    expect(session?.data.messages.c[0].body).toBe('n°1')
    expect(await reloaded.loadOutbox('me')).toEqual([item])
  })

  it('loads an old cache without bijoux: they start empty', async () => {
    const data = emptyData() as Partial<ReturnType<typeof emptyData>>
    delete data.bijoux
    delete data.bijouSuggestions
    await new IdbCache().saveSession({ me: ME, deviceId: 'd', data: data as ReturnType<typeof emptyData> })
    const session = await new IdbCache().loadSession()
    expect(session?.data.bijoux).toEqual({})
    expect(session?.data.bijouSuggestions).toEqual([])
  })

  it('gives nothing to another user', async () => {
    await new IdbCache().saveOutbox('me', [item])
    expect(await new IdbCache().loadOutbox('tom')).toEqual([])
  })

  it('forgets everything on clear', async () => {
    const cache = new IdbCache()
    await cache.saveSession({ me: ME, deviceId: 'd', data: emptyData() })
    await cache.saveOutbox('me', [item])
    await cache.clear()
    expect(await cache.loadSession()).toBeNull()
    expect(await cache.loadOutbox('me')).toEqual([])
  })

  it('keeps the sends only once it opened and while its writes go through', async () => {
    const cache = new IdbCache()
    expect(cache.keeps).toBe(false)
    await cache.saveOutbox('me', [item])
    expect(cache.keeps).toBe(true)
    // A value it cannot store, like a full quota: the write fails, what waits would be lost.
    await cache.saveOutbox('me', [{ ...item, body: (() => 'no') as unknown as string }])
    expect(cache.keeps).toBe(false)
    await cache.saveOutbox('me', [item])
    expect(cache.keeps).toBe(true)
  })

  it('keeps nothing when the browser refuses to open the store', async () => {
    vi.spyOn(indexedDB, 'open').mockImplementation(() => {
      throw new DOMException('blocked', 'SecurityError')
    })
    const cache = new IdbCache()
    await cache.saveOutbox('me', [item])
    expect(cache.keeps).toBe(false)
    expect(await cache.loadOutbox('me')).toEqual([])
  })
})

describe('keptSessionAfter', () => {
  async function kept() {
    const cache = new IdbCache()
    await cache.saveSession({ me: ME, deviceId: 'd', data: emptyData() })
    await cache.saveOutbox('me', [item])
    return cache
  }

  it('opens the kept copy when the server cannot be reached', async () => {
    const cache = await kept()
    expect((await keptSessionAfter(new ApiError(0, 'network', 'down'), cache))?.me).toEqual(ME)
  })

  it('opens the kept copy and keeps the sends while the server restarts (5xx)', async () => {
    const cache = await kept()
    for (const status of [500, 502, 503]) {
      expect((await keptSessionAfter(new ApiError(status, 'bad_gateway', 'restarting'), cache))?.me).toEqual(ME)
    }
    expect(await cache.loadOutbox('me')).toEqual([item])
  })

  it('erases the copy when the server says signed out (401)', async () => {
    const cache = await kept()
    expect(await keptSessionAfter(new ApiError(401, 'unauthorized', 'no session'), cache)).toBeNull()
    expect(await cache.loadSession()).toBeNull()
    expect(await cache.loadOutbox('me')).toEqual([])
  })

  it('without a browser store, nothing opens', async () => {
    expect(await keptSessionAfter(new ApiError(0, 'network', 'down'), null)).toBeNull()
  })
})
