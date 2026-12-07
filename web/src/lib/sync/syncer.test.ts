import { describe, expect, it, vi } from 'vitest'
import { readFileSync } from 'node:fs'
import { Syncer } from './syncer'
import { emptyData } from './data'
import { Api, ApiError } from '../api/client'
import type { Message, SyncResponse } from '../api/types'

const ME = 'me'
const message = (id: string, seq: number, author = 'tom'): Message => ({
  id, conversation_id: 'g', seq, author_id: author, kind: 'text', body: id, media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-10-06T10:00:00Z', edited_at: null, deleted_at: null,
})
const snapshot = (cursor: number): SyncResponse => ({
  events: [], cursor, has_more: false,
  snapshot: { users: [], conversations: [{ id: 'g', kind: 'group', title: 'G', avatar_media_id: null, last_seq: 1, created_at: '' }], members: [], messages: [message('m1', 1)], reactions: [] },
})
const events = (cursor: number, has_more: boolean, ...messages: Message[]): SyncResponse => ({
  snapshot: null, cursor, has_more,
  events: messages.map((m, i) => ({ id: cursor - messages.length + i + 1, conversation_id: 'g', type: 'message.new', payload: { message: m } })),
})

function fakeApi(answers: (SyncResponse | ApiError)[]) {
  const calls: number[] = []
  return {
    calls,
    api: {
      async sync(since: number) {
        calls.push(since)
        const answer = answers.shift()
        if (!answer) throw new Error('no more answers')
        if (answer instanceof ApiError) throw answer
        return answer
      },
    },
  }
}

describe('Syncer', () => {
  it('starts from a snapshot, then asks for events from the stored cursor', async () => {
    const { api, calls } = fakeApi([snapshot(10), events(11, false, message('m2', 2))])
    const syncer = new Syncer(api, emptyData(), ME)
    expect(await syncer.sync()).toEqual([])
    const incoming = await syncer.sync()
    expect(calls).toEqual([0, 10])
    expect(incoming.map((m) => m.id)).toEqual(['m2'])
    expect(syncer.data.cursor).toBe(11)
  })

  it('follows has_more until the end', async () => {
    const { api, calls } = fakeApi([snapshot(10), events(11, true, message('m2', 2)), events(12, false, message('m3', 3))])
    const syncer = new Syncer(api, emptyData(), ME)
    await syncer.sync()
    expect((await syncer.sync()).map((m) => m.id)).toEqual(['m2', 'm3'])
    expect(calls).toEqual([0, 10, 11])
  })

  it('a sync_reset starts over from a snapshot', async () => {
    const { api, calls } = fakeApi([snapshot(10), new ApiError(409, 'sync_reset', 'reset'), snapshot(50)])
    const syncer = new Syncer(api, emptyData(), ME)
    await syncer.sync()
    await syncer.sync()
    expect(calls).toEqual([0, 10, 0])
    expect(syncer.data.cursor).toBe(50)
  })

  it('a sync asked while one runs is run once more afterwards, never in parallel', async () => {
    const { api, calls } = fakeApi([snapshot(10), events(11, false, message('m2', 2)), events(12, false)])
    const syncer = new Syncer(api, emptyData(), ME)
    await syncer.sync()
    await Promise.all([syncer.sync(), syncer.sync(), syncer.sync()])
    expect(calls).toEqual([0, 10, 11])
  })
})

describe('Syncer resets', () => {
  it('an event on an unknown conversation redoes the sync from a snapshot', async () => {
    const stranger = { ...events(11, false, message('x', 1)), events: [{ id: 11, conversation_id: 'new', type: 'message.new', payload: { message: { ...message('x', 1), conversation_id: 'new' } } }] } as SyncResponse
    const { api, calls } = fakeApi([snapshot(10), stranger, snapshot(30)])
    const syncer = new Syncer(api, emptyData(), ME)
    await syncer.sync()
    await syncer.sync()
    expect(calls).toEqual([0, 10, 0])
  })

  it('a sync_reset answered to a snapshot request is an error, not a loop', async () => {
    const { api, calls } = fakeApi([snapshot(10), new ApiError(409, 'sync_reset', 'reset'), new ApiError(409, 'sync_reset', 'reset')])
    const syncer = new Syncer(api, emptyData(), ME)
    await syncer.sync()
    await expect(syncer.sync()).rejects.toBeInstanceOf(ApiError)
    expect(calls).toEqual([0, 10, 0])
  })
})

describe('Syncer and the contract', () => {
  const fixture = (name: string): SyncResponse =>
    JSON.parse(readFileSync(new URL(`../../../../contract/fixtures/${name}.json`, import.meta.url), 'utf8'))

  it('reports the private events of sync_events (refetched by the session) and moves to its cursor', async () => {
    const { api } = fakeApi([fixture('sync_snapshot'), fixture('sync_events'), { events: [], snapshot: null, cursor: 117, has_more: false }])
    const types: string[] = []
    const syncer = new Syncer(api, emptyData(), '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b', (type) => types.push(type))
    await syncer.sync()
    await syncer.sync()
    expect(types).toContain('quick_reactions.changed')
    expect(types).toContain('settings.changed')
    expect(types).toContain('public_groups.changed')
    expect(syncer.data.cursor).toBe(117)
  })
})

describe('Syncer and a request that never answers (#310)', () => {
  it('a hung sync fails at the deadline, and the next one runs', async () => {
    vi.useFakeTimers()
    try {
      let calls = 0
      // The first /sync is lost (a sleep, a network change): only its deadline ends it.
      const api = new Api((_path, init) => {
        calls++
        if (calls === 1) {
          return new Promise<Response>((_resolve, reject) => init?.signal?.addEventListener('abort', () => reject(init.signal!.reason)))
        }
        return Promise.resolve(new Response(JSON.stringify(snapshot(10)), { status: 200 }))
      })
      const syncer = new Syncer(api, emptyData(), ME)
      const first = syncer.sync().then(() => 'ok', (e: unknown) => e)
      // The first full sync (`since=0`) has 60 s.
      await vi.advanceTimersByTimeAsync(60_000)
      expect(((await first) as ApiError).code).toBe('timeout')
      await syncer.sync()
      expect(calls).toBe(2)
      expect(syncer.data.cursor).toBe(10)
    } finally {
      vi.useRealTimers()
    }
  })
})
