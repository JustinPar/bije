// @vitest-environment jsdom
// The copy kept in the browser (#70, « Hors ligne »), and the AI and stats calls of the session.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { Session } from './session.svelte'
import { Api, ApiError } from './api/client'
import type { SocketLike } from './live/socket'
import type { Message, SyncResponse, User } from './api/types'
import { DEFAULT_SETTINGS } from './logic/settings'
import type { CachedSession, LocalCache } from './store/cache'
import type { OutboxItem } from './outbox/outbox'
import { emptyData } from './sync/data'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }

class FakeSocket implements SocketLike {
  onopen: (() => void) | null = null
  onmessage: ((event: { data: unknown }) => void) | null = null
  onclose: (() => void) | null = null
  send() {}
  close() { setTimeout(() => this.onclose?.(), 0) }
}

class MemoryCache implements LocalCache {
  session: CachedSession | null = null
  outbox: { userId: string; items: OutboxItem[] } | null = null
  cleared = 0
  keeps = true
  async loadSession() { return this.session && structuredClone(this.session) }
  async saveSession(session: CachedSession) { this.session = structuredClone(session) }
  async loadOutbox(userId: string) { return this.outbox?.userId === userId ? structuredClone(this.outbox.items) : [] }
  async saveOutbox(userId: string, items: OutboxItem[]) { this.outbox = { userId, items: structuredClone(items) } }
  async clear() { this.session = null; this.outbox = null; this.cleared++ }
}

const snapshot: SyncResponse = {
  events: [], cursor: 1, has_more: false,
  snapshot: { users: [ME], conversations: [{ id: 'g', kind: 'direct', title: null, avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }], members: [], messages: [], reactions: [] },
}
const message: Message = { id: 'm', conversation_id: 'g', seq: 1, author_id: 'tom', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null, client_id: null, created_at: '2026-10-06T10:00:00Z', edited_at: null, deleted_at: null }
const pending: OutboxItem = {
  client_id: 'waiting', conversation_id: 'g', kind: 'text', body: 'Pas encore parti', reply_to_id: null, status: 'pending', created_at: '2026-10-16T10:00:00Z',
  jpeg: null, audio: null, duration_ms: null, attachment: null, file: null, media_id: null,
}

function fakeApi(answer: (since: number) => Promise<SyncResponse>) {
  const api = new Api(async () => new Response(null, { status: 500 }))
  api.sync = (since: number) => answer(since)
  api.quickReactions = async () => ({ global: null, conversations: [] })
  api.settings = async () => ({ ...DEFAULT_SETTINGS })
  return api
}

function cachedData() {
  const data = emptyData()
  data.cursor = 5
  data.conversations.g = { ...snapshot.snapshot!.conversations[0], last_seq: 1 }
  data.messages.g = [message]
  return data
}

function deferred<T>() {
  let resolve!: (value: T) => void
  const promise = new Promise<T>((res) => { resolve = res })
  return { promise, resolve }
}

beforeEach(() => vi.useFakeTimers())
afterEach(() => vi.useRealTimers())

describe('Session offline copy (#70)', () => {
  it('shows the kept copy before the first sync answers, then sends what was waiting', async () => {
    const cache = new MemoryCache()
    cache.session = { me: ME, deviceId: 'device', data: cachedData() }
    cache.outbox = { userId: 'me', items: [pending] }
    const syncing = deferred<SyncResponse>()
    const sinces: number[] = []
    const api = fakeApi((since) => { sinces.push(since); return syncing.promise })
    const sent: string[] = []
    api.sendMessage = async (_id, send) => { sent.push(send.client_id); return { ...message, id: 'sent', seq: 2, author_id: 'me', body: send.body ?? '', client_id: send.client_id } }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.ready).toBe(true)
    expect(session.data.messages.g.map((m) => m.body)).toEqual(['Salut'])
    expect(session.outbox.map((i) => i.client_id)).toEqual(['waiting'])
    expect(sinces).toEqual([5])
    syncing.resolve({ snapshot: null, events: [], cursor: 5, has_more: false })
    await vi.advanceTimersByTimeAsync(0)
    expect(sent).toEqual(['waiting'])
    expect(session.outbox).toEqual([])
    expect(cache.outbox?.items).toEqual([])
    expect(session.data.messages.g.map((m) => m.body)).toEqual(['Salut', 'Pas encore parti'])
  })

  it('keeps the synced copy a moment after each sync, and the sends at once', async () => {
    const cache = new MemoryCache()
    const api = fakeApi(async () => snapshot)
    api.sendMessage = async () => { throw new ApiError(0, 'network', 'down') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(cache.session).toBeNull()
    await vi.advanceTimersByTimeAsync(1_000)
    expect(cache.session?.data.cursor).toBe(1)
    expect(cache.session?.me).toEqual(ME)
    expect(cache.session?.deviceId).toBe('device')
    session.sendText('g', 'Bonjour', null)
    await vi.advanceTimersByTimeAsync(0)
    expect(cache.outbox?.items.map((i) => [i.body, i.status])).toEqual([['Bonjour', 'pending']])
    expect(session.keepsSends).toBe(true)
  })

  it('ignores the copy of another account and erases it', async () => {
    const cache = new MemoryCache()
    cache.session = { me: { ...ME, id: 'tom' }, deviceId: 'other', data: cachedData() }
    cache.outbox = { userId: 'tom', items: [pending] }
    const api = fakeApi(() => new Promise(() => {}))
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.data.messages).toEqual({})
    expect(session.outbox).toEqual([])
    expect(session.ready).toBe(false)
    expect(cache.cleared).toBe(1)
  })

  it('erases the copy on sign-out, and saves nothing after', async () => {
    const cache = new MemoryCache()
    const api = fakeApi(async () => snapshot)
    api.logout = async () => {}
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    await session.signOut()
    await vi.advanceTimersByTimeAsync(1_000)
    expect(cache.cleared).toBe(1)
    expect(cache.session).toBeNull()
  })

  it('erases the copy when the session dies elsewhere', async () => {
    const cache = new MemoryCache()
    cache.session = { me: ME, deviceId: 'device', data: cachedData() }
    const api = fakeApi(async () => {
      api.onUnauthorized()
      throw new ApiError(401, 'invalid_credentials', 'gone')
    })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache })
    session.start()
    await vi.advanceTimersByTimeAsync(1_000)
    expect(cache.session).toBeNull()
  })

  it('without a cache, nothing is kept and the page warns before leaving with sends', () => {
    const session = new Session(fakeApi(async () => snapshot), ME, 'device', { createSocket: () => new FakeSocket() })
    expect(session.keepsSends).toBe(false)
  })

  it('a browser store that cannot keep the sends warns before leaving too', () => {
    const cache = new MemoryCache()
    cache.keeps = false
    const session = new Session(fakeApi(async () => snapshot), ME, 'device', { createSocket: () => new FakeSocket(), cache })
    expect(session.keepsSends).toBe(false)
  })
})

describe('Session summary and stats', () => {
  it('asks the summary, the leaderboard and the stats; an older server has no stats', async () => {
    const api = fakeApi(async () => snapshot)
    api.summary = async () => ({ summary: 'Tout va bien', from_seq: 1, to_seq: 3, model: 'm', unread_count: 3 })
    api.leaderboard = async () => ({ since: '2026-10-09T10:00:00Z', entries: [{ user_id: 'tom', score: 2 }], king_user_id: 'tom' })
    const periods: string[] = []
    api.myStats = async (period) => {
      periods.push(period)
      throw new ApiError(404, 'not_found', 'no route')
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    expect((await session.summarize('g')).summary).toBe('Tout va bien')
    expect((await session.leaderboard('g'))?.king_user_id).toBe('tom')
    expect(await session.myStats('month')).toBeNull()
    expect(periods).toEqual(['month'])
    api.leaderboard = async () => { throw new ApiError(404, 'not_found', 'no route') }
    expect(await session.leaderboard('g')).toBeNull()
    api.myStats = async () => { throw new ApiError(0, 'network', 'down') }
    await expect(session.myStats('week')).rejects.toBeInstanceOf(ApiError)
  })
})
