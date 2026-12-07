// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { BijouxUnsupported, Session } from './session.svelte'
import { Api, ApiError } from './api/client'
import type { SocketLike } from './live/socket'
import type { Bijou, CalendarFeed, Message, NewBijou, SyncResponse, User } from './api/types'
import { DEFAULT_SETTINGS } from './logic/settings'

// The Bijou actions of the session (docs/superpowers/specs/2026-10-20-bijoux-design.md), against a fake server.
const fixtures = join(dirname(fileURLToPath(import.meta.url)), '../../../contract/fixtures')
const fixture = (name: string) => JSON.parse(readFileSync(join(fixtures, `${name}.json`), 'utf8'))
const ME: User = { id: '9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const GROUP = 'c0000000-0000-4000-8000-00000000000a'
const BIJOU = 'b0000000-0000-4000-8000-000000000001'
const HIDDEN = 'b0000000-0000-4000-8000-000000000002'

class FakeSocket implements SocketLike {
  onopen: (() => void) | null = null
  onmessage: ((event: { data: unknown }) => void) | null = null
  onclose: (() => void) | null = null
  send() {}
  close() {}
}

const bijou = (changes: Partial<Bijou> = {}): Bijou => ({ ...fixture('bijou'), my_status: 'invited', ...changes })
const feed = (offered = false): CalendarFeed => ({ ...fixture('calendar_feed'), offered })

function session(events: SyncResponse['events'] = []) {
  let synced = false
  const api = new Api(async () => new Response(null, { status: 500 }))
  api.sync = async () => {
    if (!synced) {
      synced = true
      return {
        events: [], cursor: 1, has_more: false,
        snapshot: {
          users: [ME], members: [], reactions: [],
          conversations: [{ id: GROUP, kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 11, created_at: '2026-10-20T09:00:00Z' }],
          messages: [fixture('bijou_message'), fixture('bijou_message_hidden')],
        },
      }
    }
    return { events, cursor: 2, has_more: false, snapshot: null }
  }
  api.quickReactions = async () => ({ global: null, conversations: [] })
  api.settings = async () => ({ ...DEFAULT_SETTINGS })
  const s = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache: null })
  return { api, session: s }
}

const card = (s: Session, id: string) => s.data.messages[GROUP].find((m: Message) => m.bijou?.id === id)!.bijou!

// A fixed day before the fixture's Bijou (2026-11-14): with the real date it became « over » and fell out of
// the upcoming list.
beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date('2026-10-20T12:00:00Z'))
})
afterEach(() => vi.useRealTimers())

describe('Bijoux in the session', () => {
  it('the list replaces what was kept of it, and counts the badge', async () => {
    // Before the example Bijou (14 November 2026): it is coming, the « À venir » list replaces it.
    vi.setSystemTime(new Date('2026-11-01T12:00:00Z'))
    const { api, session: s } = session()
    s.data.bijoux.stale = bijou({ id: 'stale' })
    api.bijoux = vi.fn(async () => ({ bijoux: [bijou()], next: 'n1' }))
    expect(await s.loadBijoux('upcoming')).toBe(true)
    expect(Object.keys(s.data.bijoux)).toEqual([BIJOU])
    expect(s.bijouBadge).toBe(1)
    expect(s.bijouHasMore.upcoming).toBe(true)
    api.bijoux = vi.fn(async () => ({ bijoux: [bijou({ id: 'b2', my_status: 'going' })], next: null }))
    expect(await s.loadBijoux('upcoming', true)).toBe(false)
    expect(api.bijoux).toHaveBeenCalledWith('upcoming', 'n1')
    expect(Object.keys(s.data.bijoux).sort()).toEqual([BIJOU, 'b2'])
    expect(await s.loadBijoux('upcoming', true)).toBe(false)
    expect(api.bijoux).toHaveBeenCalledTimes(1)
  })

  it('a server older than the Bijoux says so', async () => {
    const { api, session: s } = session()
    api.bijoux = async () => { throw new ApiError(404, 'not_found', 'no route') }
    await expect(s.loadBijoux('upcoming')).rejects.toBeInstanceOf(BijouxUnsupported)
    await expect(s.loadBijoux('upcoming')).rejects.toThrow('Le serveur ne gère pas encore les Bijoux.')
  })

  it('a 404 forgets the Bijou, reduces its cards and marks it unavailable', async () => {
    const { api, session: s } = session()
    await s.syncNow()
    s.data.bijoux[BIJOU] = bijou()
    api.bijou = async () => { throw new ApiError(404, 'not_found', 'gone') }
    expect(await s.refreshBijou(BIJOU)).toBeNull()
    expect(s.data.bijoux[BIJOU]).toBeUndefined()
    expect(s.bijouUnavailable.has(BIJOU)).toBe(true)
    expect(card(s, BIJOU)).toMatchObject({ visible: false, location: null, counts: null })
    api.respondBijou = async () => { throw new ApiError(404, 'not_found', 'gone') }
    await expect(s.respondBijou(bijou(), 'going')).rejects.toMatchObject({ status: 404 })
  })

  it('ensureBijou asks once, but asks again after a failed request (offline)', async () => {
    const { api, session: s } = session()
    await s.syncNow()
    let calls = 0
    api.bijou = async () => {
      calls++
      if (calls === 1) throw new ApiError(0, 'network', 'offline')
      return bijou()
    }
    await s.ensureBijou(BIJOU)
    expect(calls).toBe(1)
    expect(s.data.bijoux[BIJOU]).toBeUndefined()
    await s.ensureBijou(BIJOU)
    expect(calls).toBe(2)
    expect(s.data.bijoux[BIJOU]).toBeTruthy()
    // Loaded: no more request.
    await s.ensureBijou(BIJOU)
    expect(calls).toBe(2)
  })

  it('a closed Bijou answers 409 bijou_closed, nothing changes', async () => {
    const { api, session: s } = session()
    s.data.bijoux[BIJOU] = bijou()
    api.respondBijou = async () => { throw new ApiError(409, 'bijou_closed', 'closed') }
    await expect(s.respondBijou(bijou(), 'going')).rejects.toMatchObject({ status: 409, code: 'bijou_closed' })
    expect(s.data.bijoux[BIJOU].my_status).toBe('invited')
    expect(s.bijouUnavailable.has(BIJOU)).toBe(false)
  })

  it('my answer reaches every card; no Agenda Bije offer follows « going » (#253)', async () => {
    const { api, session: s } = session()
    await s.syncNow()
    api.respondBijou = async (_id, status) => bijou({ my_status: status })
    api.calendarFeed = vi.fn(async () => feed(false))
    await s.respondBijou(bijou(), 'maybe')
    expect(card(s, BIJOU).my_status).toBe('maybe')
    await s.respondBijou(bijou(), 'going')
    expect(card(s, BIJOU).my_status).toBe('going')
    expect(api.calendarFeed).not.toHaveBeenCalled()
  })

  it('the banner goes up before the Bijou, once per form; the client_id stays', async () => {
    const { api, session: s } = session()
    const order: string[] = []
    let fail = true
    api.upload = vi.fn(async (_blob: Blob, purpose?: string) => {
      order.push(`upload ${purpose}`)
      return { id: 'm1', width: 1, height: 1, size: 1, mime: 'image/jpeg' }
    })
    const sent: NewBijou[] = []
    api.createBijou = vi.fn(async (form: NewBijou) => {
      order.push('create')
      sent.push(form)
      if (fail) {
        fail = false
        throw new ApiError(0, 'network', 'down')
      }
      return bijou({ my_status: 'going' })
    })
    const form: NewBijou = { client_id: 'k1', title: 'Les 30 ans de Rob', starts_at: '2026-11-14T18:00:00Z', invite_user_ids: [], invite_origin_members: false }
    const banner = new Blob(['jpeg'], { type: 'image/jpeg' })
    await expect(s.createBijou(form, banner)).rejects.toMatchObject({ status: 0 })
    await s.createBijou(form, banner)
    expect(order).toEqual(['upload banner', 'create', 'create'])
    expect(sent.map((f) => [f.client_id, f.banner_media_id])).toEqual([['k1', 'm1'], ['k1', 'm1']])
    expect(s.data.bijoux[BIJOU].my_status).toBe('going')
  })

  it('creating from a suggestion uses it up here at once', async () => {
    const { api, session: s } = session()
    s.data.bijouSuggestions = fixture('bijou_suggestion').suggestions
    api.createBijou = async () => bijou()
    await s.createBijou({ client_id: 'k', title: 'Bière', starts_at: '2026-10-21T18:00:00Z', invite_user_ids: [], invite_origin_members: false, suggestion_id: 'f0000000-0000-4000-8000-000000000001' })
    expect(s.data.bijouSuggestions).toEqual([])
  })

  it('an edit sends null to remove the banner, or the new one uploaded first', async () => {
    const { api, session: s } = session()
    api.updateBijou = vi.fn(async () => bijou())
    api.upload = vi.fn(async () => ({ id: 'm2', width: 1, height: 1, size: 1, mime: 'image/jpeg' }))
    await s.updateBijou(BIJOU, { title: 'A' }, 'remove')
    await s.updateBijou(BIJOU, { title: 'B' }, new Blob(['x']))
    await s.updateBijou(BIJOU, { title: 'C' })
    expect(vi.mocked(api.updateBijou).mock.calls.map((c) => c[1])).toEqual([
      { title: 'A', banner_media_id: null }, { title: 'B', banner_media_id: 'm2' }, { title: 'C' },
    ])
  })

  it('invitations go by 200', async () => {
    const { api, session: s } = session()
    api.inviteToBijou = vi.fn(async () => bijou())
    await s.inviteToBijou(BIJOU, Array.from({ length: 450 }, (_, i) => `u${i}`))
    expect(vi.mocked(api.inviteToBijou).mock.calls.map((c) => c[1].length)).toEqual([200, 200, 50])
  })

  it('uninviting keeps the Bijou returned; a 404 reads it again and keeps it', async () => {
    const { api, session: s } = session()
    s.data.bijoux[BIJOU] = bijou()
    api.uninviteFromBijou = vi.fn(async () => bijou({ title: 'After' }))
    await s.uninviteFromBijou(BIJOU, 'u1')
    expect(api.uninviteFromBijou).toHaveBeenCalledWith(BIJOU, 'u1')
    expect(s.data.bijoux[BIJOU].title).toBe('After')
    api.uninviteFromBijou = async () => { throw new ApiError(404, 'not_found', 'no answer') }
    api.bijou = async () => bijou({ title: 'Again' })
    await s.uninviteFromBijou(BIJOU, 'u1')
    expect(s.data.bijoux[BIJOU].title).toBe('Again')
    expect(s.bijouUnavailable.has(BIJOU)).toBe(false)
  })

  it('a share shows its card at once and keeps the client id given', async () => {
    const { api, session: s } = session()
    await s.syncNow()
    const shared: Message = { ...fixture('bijou_message'), id: 'a0000000-0000-4000-8000-0000000000aa', seq: 12, client_id: 'share-1' }
    api.shareBijou = vi.fn(async () => shared)
    await s.shareBijou(BIJOU, GROUP, true, 'share-1')
    expect(api.shareBijou).toHaveBeenCalledWith(BIJOU, GROUP, 'share-1', true)
    expect(s.data.messages[GROUP].map((m) => m.id)).toContain(shared.id)
  })

  it('bijou.changed and a reduced card in an event ask for the Bijou; bijou_suggestion.changed reloads', async () => {
    const reduced: Message = fixture('bijou_message_hidden')
    const { api, session: s } = session([
      { id: 2, conversation_id: null, type: 'bijou.changed', payload: { bijou_id: BIJOU } },
      { id: 3, conversation_id: GROUP, type: 'message.updated', payload: { message: reduced } },
      { id: 4, conversation_id: null, type: 'bijou_suggestion.changed', payload: { conversation_id: GROUP } },
    ])
    await s.syncNow()
    const asked: string[] = []
    api.bijou = async (id) => {
      asked.push(id)
      return bijou({ id, title: id === HIDDEN ? 'Surprise pour Rob' : 'Les 30 ans de Rob', visibility: 'private' })
    }
    api.bijouSuggestions = async () => fixture('bijou_suggestion')
    await s.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(asked.sort()).toEqual([BIJOU, HIDDEN])
    // Only bijou.changed counts, for the infos of a conversation showing it (spec 2026-11-20).
    expect(s.bijouRevision).toEqual({ [BIJOU]: 1 })
    expect(card(s, HIDDEN)).toMatchObject({ visible: true, my_status: 'invited', location: 'Le Perchoir' })
    expect(s.data.bijouSuggestions).toHaveLength(1)
  })

  it('a dismissed suggestion goes at once, and comes back when the server cannot be reached', async () => {
    const { api, session: s } = session()
    const [suggestion] = fixture('bijou_suggestion').suggestions
    s.data.bijouSuggestions = [suggestion]
    api.dismissBijouSuggestion = async () => { throw new ApiError(0, 'network', 'down') }
    await expect(s.dismissSuggestion(suggestion)).rejects.toMatchObject({ status: 0 })
    expect(s.data.bijouSuggestions).toHaveLength(1)
    api.dismissBijouSuggestion = async () => { throw new ApiError(404, 'not_found', 'gone') }
    await s.dismissSuggestion(suggestion)
    expect(s.data.bijouSuggestions).toEqual([])
  })

  it('the Agenda Bije: read, changed', async () => {
    const { api, session: s } = session()
    api.calendarFeed = async () => feed()
    api.resetCalendarFeed = async () => ({ ...feed(), url: 'webcal://x/agenda/new.ics' })
    expect((await s.loadCalendarFeed()).offered).toBe(false)
    expect((await s.resetCalendarFeed()).url).toBe('webcal://x/agenda/new.ics')
    expect(s.calendarFeed?.url).toBe('webcal://x/agenda/new.ics')
  })
})

describe('Bijoux in the session, limits', () => {
  it('past 200 guests, the creation sends 200 and invites the others right after', async () => {
    const { api, session: s } = session()
    const created: NewBijou[] = []
    api.createBijou = async (form: NewBijou) => { created.push(form); return bijou({ my_status: 'going' }) }
    api.inviteToBijou = vi.fn(async () => bijou({ my_status: 'going' }))
    const ids = Array.from({ length: 230 }, (_, i) => `u${i}`)
    await s.createBijou({ client_id: 'k', title: 'A', starts_at: '2026-11-14T18:00:00Z', invite_user_ids: ids, invite_origin_members: false })
    expect(created[0].invite_user_ids).toHaveLength(200)
    expect(vi.mocked(api.inviteToBijou).mock.calls.map((c) => c[1])).toEqual([ids.slice(200)])
  })

  it('a 409 bijou_closed on a share or an invitation reloads the Bijou; a 404 on a share forgets nothing', async () => {
    const { api, session: s } = session()
    s.data.bijoux[BIJOU] = bijou()
    const asked: string[] = []
    api.bijou = async (id) => { asked.push(id); return bijou({ cancelled_at: '2026-10-20T09:00:00Z' }) }
    api.shareBijou = async () => { throw new ApiError(409, 'bijou_closed', 'closed') }
    await expect(s.shareBijou(BIJOU, GROUP, false, 'x')).rejects.toMatchObject({ status: 409 })
    await vi.advanceTimersByTimeAsync(0)
    expect(asked).toEqual([BIJOU])
    expect(s.data.bijoux[BIJOU].cancelled_at).not.toBeNull()
    api.shareBijou = async () => { throw new ApiError(404, 'not_found', 'conversation') }
    await expect(s.shareBijou(BIJOU, GROUP, false, 'y')).rejects.toMatchObject({ status: 404 })
    expect(s.data.bijoux[BIJOU]).toBeDefined()
  })
})
