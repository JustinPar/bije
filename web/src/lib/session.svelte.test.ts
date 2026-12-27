// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { flushSync } from 'svelte'
import { Session } from './session.svelte'
import { Api, ApiError } from './api/client'
import type { SocketLike } from './live/socket'
import type { Conversation, ConversationWithMembers, Message, PublicConversation, Settings, SettingsChanges, SettingsResp, SyncResponse, User } from './api/types'
import { DEFAULT_SETTINGS, LEGACY_SHOW_OTHERS_KEY } from './logic/settings'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }

class FakeSocket implements SocketLike {
  static all: FakeSocket[] = []
  onopen: (() => void) | null = null
  onmessage: ((event: { data: unknown }) => void) | null = null
  onclose: (() => void) | null = null
  constructor() { FakeSocket.all.push(this) }
  send() {}
  close() { setTimeout(() => this.onclose?.(), 0) }
}

const snapshot: SyncResponse = {
  events: [], cursor: 1, has_more: false,
  snapshot: { users: [ME], conversations: [{ id: 'g', kind: 'direct', title: null, avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }], members: [], messages: [], reactions: [] },
}
const message: Message = { id: 'm', conversation_id: 'g', seq: 1, author_id: 'tom', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null, client_id: null, created_at: '2026-10-06T10:00:00Z', edited_at: null, deleted_at: null }

function fakeApi(answer: (since: number) => Promise<SyncResponse>) {
  const api = new Api(async () => new Response(null, { status: 500 }))
  api.sync = (since: number) => answer(since)
  api.quickReactions = async () => ({ global: null, conversations: [] })
  api.settings = async () => ({ ...DEFAULT_SETTINGS })
  return api
}

/** A request that answers when the test says so. */
function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (error: unknown) => void
  const promise = new Promise<T>((res, rej) => { resolve = res; reject = rej })
  return { promise, resolve, reject }
}

beforeEach(() => { vi.useFakeTimers(); FakeSocket.all = []; localStorage.clear() })
afterEach(() => vi.useRealTimers())

describe('Session', () => {
  it('a session ended elsewhere goes back to the sign-in even when only the socket notices', async () => {
    let dead = false
    const api = fakeApi(async () => {
      if (!dead) return snapshot
      api.onUnauthorized()
      throw new ApiError(401, 'invalid_credentials', 'gone')
    })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    let signedOut = false
    session.onSignedOut = () => (signedOut = true)
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    FakeSocket.all[0].onopen?.()
    await vi.advanceTimersByTimeAsync(0)
    dead = true
    FakeSocket.all[0].onclose?.()
    await vi.advanceTimersByTimeAsync(0)
    expect(signedOut).toBe(true)
  })

  it('a message is notified once, even when two syncs bring it', async () => {
    let calls = 0
    const api = fakeApi(async () => {
      calls++
      if (calls === 1) return snapshot
      return { snapshot: null, has_more: false, cursor: 2, events: [{ id: 2, conversation_id: 'g', type: 'message.new', payload: { message } }] }
    })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    const notified: string[] = []
    session.onIncoming = (messages) => notified.push(...messages.map((m) => m.id))
    await session.syncNow()
    await Promise.all([session.syncNow(), session.syncNow()])
    expect(notified).toEqual(['m'])
  })

  it('deleting the account stops the session; a wrong password leaves it running', async () => {
    const api = fakeApi(async () => snapshot)
    let wrong = true
    api.deleteAccount = async () => {
      if (wrong) throw new ApiError(401, 'invalid_credentials', 'invalid password')
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    FakeSocket.all[0].onopen?.()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.connected).toBe(true)
    await expect(session.deleteAccount('nope')).rejects.toMatchObject({ code: 'invalid_credentials' })
    expect(session.connected).toBe(true)
    wrong = false
    await session.deleteAccount('correct horse')
    expect(session.connected).toBe(false)
  })

  it('signing out forgets the photos this browser saved for the account', async () => {
    const session = new Session(fakeApi(async () => snapshot), ME, 'device', { createSocket: () => new FakeSocket() })
    session.savedMedia.mark('p1')
    expect(new Session(fakeApi(async () => snapshot), ME, 'device').savedMedia.has('p1')).toBe(true)
    await session.signOut()
    expect(session.savedMedia.has('p1')).toBe(false)
    expect(new Session(fakeApi(async () => snapshot), ME, 'device').savedMedia.has('p1')).toBe(false)
  })

  it('joining a public group saves the answer, syncs, and gives the id to open (#15)', async () => {
    const id = 'voisins'
    const member = (user_id: string, role: 'admin' | 'member') => ({ conversation_id: id, user_id, role, joined_at: '2026-10-06T10:00:00Z', last_read_seq: 3, muted_until: null })
    const joined: ConversationWithMembers = {
      conversation: { id, kind: 'group', title: 'Voisins', avatar_media_id: null, last_seq: 3, created_at: '2026-10-06T10:00:00Z', visibility: 'public' },
      members: [member('tom', 'admin'), member('me', 'member')],
    }
    const seen: boolean[] = []
    const api = fakeApi(async () => {
      // The sync runs once the conversation is known: its events are not « unknown conversation ».
      seen.push(!!session.data.conversations[id])
      return snapshot.snapshot && seen.length === 1 ? snapshot : { snapshot: null, events: [], cursor: 1, has_more: false }
    })
    api.joinConversation = async () => joined
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    expect(await session.joinPublicGroup(id)).toBe(id)
    expect(session.data.conversations[id].visibility).toBe('public')
    expect(Object.keys(session.data.members[id])).toEqual(joined.members.map((m) => m.user_id))
    expect(seen).toEqual([false, true])
  })

  it('a visibility an older server ignores is an error, and nothing changes (#15)', async () => {
    const group: Conversation = { id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }
    const api = fakeApi(async () => ({ ...snapshot, snapshot: { ...snapshot.snapshot!, conversations: [group] } }))
    let answer: Conversation = group
    api.updateConversation = async () => answer
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    await expect(session.setVisibility('g', 'public')).rejects.toThrow('Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.')
    expect(session.data.conversations.g.visibility).toBeUndefined()
    answer = { ...group, visibility: 'private' }
    await expect(session.setVisibility('g', 'public')).rejects.toThrow('Le serveur ne gère pas encore ce réglage.')
    answer = { ...group, visibility: 'public' }
    await session.setVisibility('g', 'public')
    expect(session.data.conversations.g.visibility).toBe('public')
  })

  it('the public groups are asked each time, not kept (#15)', async () => {
    const api = fakeApi(async () => snapshot)
    let calls = 0
    api.publicConversations = async () => {
      calls++
      return { conversations: [{ id: 'p', title: 'Voisins', avatar_media_id: null, description: null, member_count: 0, is_member: false }] }
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    expect((await session.publicGroups()).conversations.map((g) => g.title)).toEqual(['Voisins'])
    await session.publicGroups()
    expect(calls).toBe(2)
    expect(session.data.conversations.p).toBeUndefined()
  })

  it('the dot of new public groups: read at start, again on public_groups.changed; a failure keeps it', async () => {
    const changed: SyncResponse = { snapshot: null, has_more: false, cursor: 2, events: [{ id: 2, conversation_id: null, type: 'public_groups.changed', payload: {} }] }
    const api = fakeApi(async (since) => (since === 0 ? snapshot : changed))
    const group: PublicConversation = { id: 'p', title: 'Voisins', avatar_media_id: null, description: null, member_count: 2, is_member: false }
    let answer: () => PublicConversation[] = () => [{ ...group, is_new: false }, { ...group, id: 'q', is_new: true }]
    let calls = 0
    api.publicConversations = async () => {
      calls++
      return { conversations: answer() }
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    expect(session.hasNewPublicGroups).toBe(false)
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(1)
    expect(session.hasNewPublicGroups).toBe(true)
    // Seen from another device: the event comes, the list says nothing is new.
    answer = () => [{ ...group, is_new: false }]
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(2)
    expect(session.hasNewPublicGroups).toBe(false)
    answer = () => [{ ...group, is_new: true }]
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.hasNewPublicGroups).toBe(true)
    // Offline: the dot stays as it was.
    answer = () => { throw new ApiError(0, 'network', 'offline') }
    await session.refreshPublicGroups()
    expect(session.hasNewPublicGroups).toBe(true)
    // An older server sends no `is_new`: never a dot.
    answer = () => [group]
    await session.refreshPublicGroups()
    expect(session.hasNewPublicGroups).toBe(false)
  })

  it('a snapshot skips the events: the dot is read again after it, like Android', async () => {
    const api = fakeApi(async () => snapshot)
    let calls = 0
    let isNew = false
    api.publicConversations = async () => {
      calls++
      return { conversations: [{ id: 'p', title: 'Voisins', avatar_media_id: null, description: null, member_count: 2, is_member: false, is_new: isNew }] }
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(1)
    expect(session.hasNewPublicGroups).toBe(false)
    // The server answers a snapshot again (a reset): a `public_groups.changed` may be in what it skipped.
    isNew = true
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(2)
    expect(session.hasNewPublicGroups).toBe(true)
  })

  it('the visit is recorded as of the list seen', async () => {
    const api = fakeApi(async () => snapshot)
    const seen = vi.fn(async (_listedAt?: string) => {})
    api.markPublicGroupsSeen = seen
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    session.publicGroupsSeen('2026-10-20T09:15:02.123456Z')
    expect(seen).toHaveBeenCalledWith('2026-10-20T09:15:02.123456Z')
  })

  it('the loaded list records the visit and puts the dot out at once; a refused record says nothing', async () => {
    const api = fakeApi(async () => snapshot)
    const group: PublicConversation = { id: 'p', title: 'Voisins', avatar_media_id: null, description: null, member_count: 2, is_member: false, is_new: true }
    api.publicConversations = async () => ({ conversations: [group] })
    const seen = vi.fn(async () => { throw new ApiError(405, 'bad_request', 'method not allowed') })
    api.markPublicGroupsSeen = seen
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.refreshPublicGroups()
    expect(session.hasNewPublicGroups).toBe(true)
    session.publicGroupsSeen()
    expect(session.hasNewPublicGroups).toBe(false)
    expect(seen).toHaveBeenCalledTimes(1)
    await vi.advanceTimersByTimeAsync(0)
    expect(session.hasNewPublicGroups).toBe(false)
  })

  it('a read of the dot that started before the visit does not light it again', async () => {
    const api = fakeApi(async () => snapshot)
    const answer = deferred<{ conversations: PublicConversation[] }>()
    api.publicConversations = () => answer.promise
    api.markPublicGroupsSeen = async () => {}
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    const refresh = session.refreshPublicGroups()
    session.publicGroupsSeen()
    answer.resolve({ conversations: [{ id: 'p', title: 'Voisins', avatar_media_id: null, description: null, member_count: 2, is_member: false, is_new: true }] })
    await refresh
    expect(session.hasNewPublicGroups).toBe(false)
  })

  it('the owner hands the group over before leaving; an older server is reported, never left', async () => {
    const owned: SyncResponse = { ...snapshot, snapshot: { ...snapshot.snapshot!, conversations: [{ ...snapshot.snapshot!.conversations[0], kind: 'group', owner_user_id: 'me' }] } }
    const api = fakeApi(async () => owned)
    const calls: string[] = []
    api.transferOwner = async (_, userId) => { calls.push(`owner:${userId}`) }
    api.removeMember = async (_, userId) => { calls.push(`remove:${userId}`) }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    await session.leaveGroup('g', 'bob')
    expect(calls).toEqual(['owner:bob', 'remove:me'])

    calls.length = 0
    api.setMemberRole = async () => { throw new ApiError(405, 'bad_request', '') }
    await expect(session.setMemberRole('g', 'bob', 'admin')).rejects.toThrow('Le serveur ne gère pas encore')
    // A 404 while the owner is known: the person left, not an older server.
    api.transferOwner = async () => { throw new ApiError(404, 'not_found', 'not a member') }
    await expect(session.leaveGroup('g', 'bob')).rejects.toMatchObject({ code: 'not_found' })
    expect(calls).toEqual([])
  })

  it('the role of new members comes back in the answer, or the server is too old', async () => {
    const api = fakeApi(async () => snapshot)
    const conversation = snapshot.snapshot!.conversations[0]
    api.updateConversation = async (_, body) => ({ ...conversation, kind: 'group', new_member_role: body.new_member_role })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.setNewMemberRole('g', 'member')
    expect(session.data.conversations.g.new_member_role).toBe('member')
    api.updateConversation = async () => ({ ...conversation, kind: 'group' })
    await expect(session.setNewMemberRole('g', 'admin')).rejects.toThrow('Le serveur ne gère pas encore')
  })
})

describe('Session catch-up actions (#70)', () => {
  const group: Conversation = { id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }
  const mine = { conversation_id: 'g', user_id: 'me', role: 'admin' as const, joined_at: '2026-10-06T10:00:00Z', last_read_seq: 0, muted_until: null }
  const withGroup: SyncResponse = { ...snapshot, snapshot: { ...snapshot.snapshot!, conversations: [group], members: [mine] } }
  const started = async (api: Api) => {
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    return session
  }

  it('my name and photo: the answer becomes me, and my user', async () => {
    const api = fakeApi(async () => withGroup)
    const bodies: unknown[] = []
    api.updateProfile = async (changes) => {
      bodies.push(changes)
      return { ...ME, display_name: changes.display_name ?? ME.display_name, avatar_media_id: changes.avatar_media_id === undefined ? 'old' : changes.avatar_media_id }
    }
    api.upload = async (_, purpose) => ({ id: `up-${purpose}`, width: 200, height: 200, size: 1, mime: 'image/jpeg' })
    const session = await started(api)
    await session.updateDisplayName('Léa M.')
    expect(session.me.display_name).toBe('Léa M.')
    expect(session.data.users.me.display_name).toBe('Léa M.')
    await session.setAvatar(new Blob(['x']))
    expect(bodies.at(-1)).toEqual({ avatar_media_id: 'up-avatar' })
    expect(session.me.avatar_media_id).toBe('up-avatar')
    await session.removeAvatar()
    expect(session.me.avatar_media_id).toBeNull()
  })

  it('revoking this browser ends the session; another device does not', async () => {
    const api = fakeApi(async () => withGroup)
    const revoked: string[] = []
    api.revokeDevice = async (id) => { revoked.push(id) }
    const session = await started(api)
    let signedOut = false
    session.onSignedOut = () => (signedOut = true)
    const device = { id: 'other', name: null, has_push: false, created_at: '', last_seen_at: '', current: false }
    await session.revokeDevice(device)
    expect(signedOut).toBe(false)
    await session.revokeDevice({ ...device, id: 'this', current: true })
    expect(revoked).toEqual(['other', 'this'])
    expect(signedOut).toBe(true)
  })

  it('a new group is saved like a creation, synced, and its id given to open', async () => {
    let syncs = 0
    const api = fakeApi(async () => (syncs++ === 0 ? snapshot : { snapshot: null, events: [], cursor: 1, has_more: false }))
    const created: ConversationWithMembers = { conversation: { ...group, id: 'new', visibility: 'public' }, members: [{ ...mine, conversation_id: 'new' }] }
    let sent: unknown[] = []
    api.createGroup = async (...args) => { sent = args; return created }
    const session = await started(api)
    expect(await session.createGroup('  Famille ', ['tom'], true)).toBe('new')
    expect(sent).toEqual(['Famille', ['tom'], 'public'])
    expect(session.data.conversations.new.title).toBe('Famille')
  })

  it('rename, group photo and emoji store the conversation the server answers', async () => {
    const api = fakeApi(async () => withGroup)
    const bodies: unknown[] = []
    // As the server: a photo and an emoji exclude each other.
    api.updateConversation = async (_, body) => {
      bodies.push(body)
      return { ...group, title: body.title ?? group.title, avatar_media_id: body.avatar_media_id ?? null, avatar_emoji: body.avatar_emoji ?? null }
    }
    api.upload = async () => ({ id: 'photo', width: 200, height: 200, size: 1, mime: 'image/jpeg' })
    const session = await started(api)
    await session.renameGroup('g', ' Cousins ')
    expect(session.data.conversations.g.title).toBe('Cousins')
    await session.setGroupPhoto('g', new Blob(['x']))
    expect(session.data.conversations.g.avatar_media_id).toBe('photo')
    await session.setGroupEmoji('g', '🏡')
    expect(session.data.conversations.g).toMatchObject({ avatar_media_id: null, avatar_emoji: '🏡' })
    await session.removeGroupPicture('g')
    expect(bodies).toEqual([
      { title: 'Cousins' }, { avatar_media_id: 'photo' }, { avatar_emoji: '🏡' }, { avatar_media_id: null, avatar_emoji: null },
    ])
    expect(session.data.conversations.g).toMatchObject({ avatar_media_id: null, avatar_emoji: null })
  })

  it('a server older than the group emoji answers without it: the emoji says so', async () => {
    const api = fakeApi(async () => withGroup)
    api.updateConversation = async () => group
    const session = await started(api)
    await expect(session.setGroupEmoji('g', '🏡')).rejects.toThrow('Le serveur ne gère pas encore')
  })

  it('mute shows at once, and goes back when refused', async () => {
    const api = fakeApi(async () => withGroup)
    let fail = false
    api.mute = async () => { if (fail) throw new ApiError(500, 'internal', '') }
    const session = await started(api)
    await session.mute('g', '4001-01-01T00:00:00.000Z')
    expect(session.data.members.g.me.muted_until).toBe('4001-01-01T00:00:00.000Z')
    fail = true
    await expect(session.mute('g', null)).rejects.toBeInstanceOf(ApiError)
    expect(session.data.members.g.me.muted_until).toBe('4001-01-01T00:00:00.000Z')
  })

  it('my list for a conversation and the group’s list', async () => {
    const api = fakeApi(async () => withGroup)
    const calls: unknown[] = []
    api.setConversationQuickReactions = async (id, emojis) => { calls.push(['mineIn', id, emojis]) }
    api.updateConversation = async (_, body) => { calls.push(['group', body]); return { ...group, quick_reactions: body.quick_reactions } }
    const session = await started(api)
    await session.loadQuickReactions()
    await session.saveQuickReactionsFor('mineIn', 'g', ['🔥', 'x', '🔥'])
    expect(session.quick?.conversations).toEqual([{ conversation_id: 'g', emojis: ['🔥'] }])
    await session.saveQuickReactionsFor('mineIn', 'g', null)
    expect(session.quick?.conversations).toEqual([])
    await session.saveQuickReactionsFor('group', 'g', ['👏'])
    expect(session.data.conversations.g.quick_reactions).toEqual(['👏'])
    expect(calls).toEqual([['mineIn', 'g', ['🔥']], ['mineIn', 'g', null], ['group', { quick_reactions: ['👏'] }]])
  })

  it('a refused list of mine for a conversation goes back to the server’s', async () => {
    const api = fakeApi(async () => withGroup)
    api.quickReactions = async () => ({ global: null, conversations: [{ conversation_id: 'g', emojis: ['😍'] }] })
    api.setConversationQuickReactions = async () => { throw new ApiError(500, 'internal', '') }
    const session = await started(api)
    await session.loadQuickReactions()
    await expect(session.saveQuickReactionsFor('mineIn', 'g', ['🔥'])).rejects.toBeInstanceOf(ApiError)
    expect(session.quick?.conversations).toEqual([{ conversation_id: 'g', emojis: ['😍'] }])
  })

  it('the group’s list shows at once, and goes back when refused', async () => {
    const api = fakeApi(async () => withGroup)
    const answer = deferred<Conversation>()
    api.updateConversation = () => answer.promise
    const session = await started(api)
    const saving = session.saveQuickReactionsFor('group', 'g', ['👏'])
    expect(session.data.conversations.g.quick_reactions).toEqual(['👏'])
    answer.reject(new ApiError(403, 'not_admin', ''))
    await expect(saving).rejects.toBeInstanceOf(ApiError)
    expect(session.data.conversations.g.quick_reactions).toBeNull()
  })
})

describe('Session « Marquer comme non lu »', () => {
  const read: SyncResponse = {
    events: [], cursor: 1, has_more: false,
    snapshot: {
      users: [ME],
      conversations: [{ id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 3, created_at: '2026-10-06T10:00:00Z' }],
      members: [{ conversation_id: 'g', user_id: 'me', role: 'member', joined_at: '2026-10-06T10:00:00Z', last_read_seq: 3, muted_until: null, marked_unread: false }],
      messages: [], reactions: [],
    },
  }

  async function started() {
    const api = fakeApi(async () => read)
    const reads: [string, number][] = []
    const unreads: string[] = []
    api.markRead = async (id, seq) => { reads.push([id, seq]); return { seq: Math.max(seq, 3) } }
    api.markUnread = async (id) => { unreads.push(id) }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    return { api, session, reads, unreads, mine: () => session.data.members.g.me }
  }

  it('« non lu » sends PUT …/unread and shows the mark at once; my position does not move', async () => {
    const { session, unreads, reads, mine } = await started()
    await session.markUnread('g')
    expect(unreads).toEqual(['g'])
    expect(reads).toEqual([])
    expect(mine().marked_unread).toBe(true)
    expect(mine().last_read_seq).toBe(3)
  })

  it('a refused « non lu » throws and leaves nothing marked', async () => {
    const { api, session, mine } = await started()
    api.markUnread = async () => { throw new ApiError(0, 'network', 'network unreachable') }
    await expect(session.markUnread('g')).rejects.toBeInstanceOf(ApiError)
    expect(mine().marked_unread).toBe(false)
  })

  it('« lu » sends PUT …/read up to the last message, even with nothing new, and clears the mark', async () => {
    const { session, reads, mine } = await started()
    await session.markUnread('g')
    await session.markConversationRead('g')
    expect(reads).toEqual([['g', 3]])
    expect(mine().marked_unread).toBe(false)
  })

  it('« lu » with messages to read moves my position to the answer', async () => {
    const { session, reads, mine } = await started()
    session.data.conversations.g.last_seq = 7
    await session.markConversationRead('g')
    expect(reads).toEqual([['g', 7]])
    expect(mine().last_read_seq).toBe(7)
  })

  it('a refused « lu » throws and the mark stays', async () => {
    const { api, session, mine } = await started()
    await session.markUnread('g')
    api.markRead = async () => { throw new ApiError(500, 'internal', 'boom') }
    await expect(session.markConversationRead('g')).rejects.toBeInstanceOf(ApiError)
    expect(mine().marked_unread).toBe(true)
  })

  it('the screen reads a conversation marked when it opened, with nothing new; a mark set during the visit stays', async () => {
    const { session, reads, mine } = await started()
    // Nothing to read, no mark: nothing sent.
    await session.markRead('g')
    expect(reads).toEqual([])
    // Marked during the visit: the screen's reads leave it.
    await session.markUnread('g')
    await session.markRead('g', false)
    expect(reads).toEqual([])
    expect(mine().marked_unread).toBe(true)
    // Marked when the screen opened: read, and the mark goes.
    await session.markRead('g', true)
    expect(reads).toEqual([['g', 3]])
    expect(mine().marked_unread).toBe(false)
    // Already cleared: nothing more.
    await session.markRead('g', true)
    expect(reads).toHaveLength(1)
  })

  it('leaving a held conversation reads up to the newest message shown, not one that came after (F3)', async () => {
    const { session, reads, mine } = await started()
    session.data.conversations.g.last_seq = 9
    await session.markRead('g', false, 6)
    expect(reads).toEqual([['g', 6]])
    expect(mine().last_read_seq).toBe(6)
    // Never past the last message, and nothing when already read that far.
    await session.markRead('g', false, 20)
    expect(reads).toEqual([['g', 6], ['g', 9]])
    await session.markRead('g', false, 4)
    expect(reads).toHaveLength(2)
  })

  it('a new message read on screen clears a mark set during the visit (the server does too)', async () => {
    const { session, reads, mine } = await started()
    await session.markUnread('g')
    session.data.conversations.g.last_seq = 4
    await session.markRead('g')
    expect(reads).toEqual([['g', 4]])
    expect(mine()).toMatchObject({ last_read_seq: 4, marked_unread: false })
  })

  it('a failed read on screen is dropped: the position stays moved, the mark stays', async () => {
    const { api, session, mine } = await started()
    await session.markUnread('g')
    session.data.conversations.g.last_seq = 5
    api.markRead = async () => { throw new ApiError(0, 'network', 'network unreachable') }
    await session.markRead('g', true)
    expect(mine()).toMatchObject({ last_read_seq: 5, marked_unread: true })
  })
})

describe('Session settings', () => {
  const OFF: Settings = { show_others_styles: false, conversations: [] }
  const ON: Settings = { show_others_styles: true, conversations: [] }
  const event = (id: number, type: string): SyncResponse => ({ snapshot: null, has_more: false, cursor: id, events: [{ id, conversation_id: null, type, payload: {} }] })

  it('loads them at start, and again after settings.changed', async () => {
    let calls = 0
    const api = fakeApi(async (since) => (since === 0 ? snapshot : event(2, 'settings.changed')))
    api.settings = async () => (++calls === 1 ? { ...DEFAULT_SETTINGS } : { ...ON })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    expect(session.settings).toBeNull()
    expect(session.showOthersStyles).toBe(false)
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.settings).toEqual(DEFAULT_SETTINGS)
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(2)
    expect(session.settings).toEqual(ON)
    expect(session.showOthersStyles).toBe(true)
  })

  it('a server older than the settings (404): the defaults apply, nothing to show, the legacy value is kept', async () => {
    localStorage.setItem(LEGACY_SHOW_OTHERS_KEY, 'false')
    const api = fakeApi(async () => snapshot)
    api.settings = async () => { throw new ApiError(404, 'not_found', 'not found') }
    let patches = 0
    api.updateSettings = async () => { patches++; return { ...OFF } }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadSettings()
    expect(session.settings).toBeNull()
    expect(session.showOthersStyles).toBe(false)
    expect(session.showOthersStylesIn('g')).toBe(false)
    expect(patches).toBe(0)
    expect(localStorage.getItem(LEGACY_SHOW_OTHERS_KEY)).toBe('false')
  })

  it('a server older than the choices per conversation: none, the general one applies everywhere', async () => {
    const api = fakeApi(async () => snapshot)
    api.settings = async () => ({ show_others_styles: true })
    api.updateSettings = async () => ({ show_others_styles: false })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadSettings()
    expect(session.settings).toEqual(ON)
    expect(session.showOthersStylesIn('g')).toBe(true)
    await session.saveSettings({ show_others_styles: false })
    expect(session.settings).toEqual(OFF)
  })

  it('a change is shown at once (the bubbles follow), then the server\'s answer stays', async () => {
    const api = fakeApi(async () => snapshot)
    const answer = deferred<SettingsResp>()
    const sent: SettingsChanges[] = []
    api.updateSettings = (changes) => { sent.push(changes); return answer.promise }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadSettings()
    let shown: boolean | null = null
    const stop = $effect.root(() => { $effect(() => { shown = session.showOthersStylesIn('g') }) })
    flushSync()
    expect(shown).toBe(false)
    const saving = session.saveSettings({ show_others_styles: true })
    flushSync()
    expect(shown).toBe(true)
    expect(sent).toEqual([{ show_others_styles: true }])
    answer.resolve({ ...ON })
    await saving
    expect(session.settings).toEqual(ON)
    stop()
  })

  it('a refused change goes back to the server\'s settings and throws', async () => {
    const api = fakeApi(async () => snapshot)
    api.updateSettings = async () => { throw new ApiError(0, 'network', 'network unreachable') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadSettings()
    await expect(session.saveSettings({ show_others_styles: true })).rejects.toBeInstanceOf(ApiError)
    expect(session.settings).toEqual(DEFAULT_SETTINGS)
    // Two refused changes in a row: still the server's, not the first change.
    const first = session.saveSettings({ show_others_styles: true })
    const second = session.saveSettings({ show_others_styles: false })
    await expect(first).rejects.toBeInstanceOf(ApiError)
    await expect(second).rejects.toBeInstanceOf(ApiError)
    expect(session.settings).toEqual(DEFAULT_SETTINGS)
  })

  it('my choice for one conversation is shown at once there only, then the server\'s answer stays; null removes it', async () => {
    const api = fakeApi(async () => snapshot)
    const answers = [deferred<SettingsResp>(), deferred<SettingsResp>()]
    const sent: [string, boolean | null][] = []
    api.updateConversationSettings = (id, show) => { sent.push([id, show]); return answers[sent.length - 1].promise }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadSettings()
    let shown: [boolean, boolean] | null = null
    const stop = $effect.root(() => { $effect(() => { shown = [session.showOthersStylesIn('g'), session.showOthersStylesIn('h')] }) })
    flushSync()
    expect(shown).toEqual([false, false])
    const saving = session.saveShowOthersStylesIn('g', true)
    flushSync()
    expect(shown).toEqual([true, false])
    expect(session.showOthersStyles).toBe(false)
    const chosen: Settings = { show_others_styles: false, conversations: [{ conversation_id: 'g', show_others_styles: true }] }
    answers[0].resolve(chosen)
    await saving
    expect(session.settings).toEqual(chosen)
    const removing = session.saveShowOthersStylesIn('g', null)
    flushSync()
    expect(shown).toEqual([false, false])
    answers[1].resolve({ ...OFF })
    await removing
    expect(sent).toEqual([['g', true], ['g', null]])
    expect(session.settings).toEqual(OFF)
    stop()
  })

  it('a refused choice for one conversation goes back to the server\'s settings and throws', async () => {
    const api = fakeApi(async () => snapshot)
    api.settings = async () => ({ show_others_styles: true, conversations: [{ conversation_id: 'g', show_others_styles: false }] })
    api.updateConversationSettings = async () => { throw new ApiError(403, 'not_member', 'not a member') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadSettings()
    expect(session.showOthersStylesIn('g')).toBe(false)
    await expect(session.saveShowOthersStylesIn('g', null)).rejects.toBeInstanceOf(ApiError)
    expect(session.showOthersStylesIn('g')).toBe(false)
    expect(session.showOthersStylesIn('h')).toBe(true)
  })

  it('a server without a choice per conversation (no conversations field) says so, to hide that choice', async () => {
    const api = fakeApi(async () => snapshot)
    api.settings = async () => ({ show_others_styles: true })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    expect(session.perConversationSettings).toBe(false)
    await session.loadSettings()
    expect(session.settings).toEqual(ON)
    expect(session.perConversationSettings).toBe(false)
    api.settings = async () => ({ ...ON })
    await session.loadSettings()
    expect(session.perConversationSettings).toBe(true)
  })

  it('the legacy « styles des autres » of this browser is forgotten without a request: the server wins', async () => {
    const api = fakeApi(async () => snapshot)
    let patches = 0
    api.updateSettings = async () => { patches++; return { ...OFF } }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    // Since the server's reset of 2026-10-20, « affichés » there is a choice made on some device: it stays.
    api.settings = async () => ({ ...ON })
    localStorage.setItem(LEGACY_SHOW_OTHERS_KEY, 'false')
    await session.loadSettings()
    expect(localStorage.getItem(LEGACY_SHOW_OTHERS_KEY)).toBeNull()
    expect(session.settings).toEqual(ON)
    api.settings = async () => ({ ...OFF })
    localStorage.setItem(LEGACY_SHOW_OTHERS_KEY, 'true')
    await session.loadSettings()
    expect(localStorage.getItem(LEGACY_SHOW_OTHERS_KEY)).toBeNull()
    expect(session.settings).toEqual(OFF)
    expect(patches).toBe(0)
  })
})

describe('Session AI memory', () => {
  const group: Conversation = { id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }

  it('counts ai_memory.changed per group', async () => {
    const changed: SyncResponse = {
      snapshot: null, has_more: false, cursor: 3,
      events: [
        { id: 2, conversation_id: 'g', type: 'ai_memory.changed', payload: { conversation_id: 'g' } },
        { id: 3, conversation_id: 'g', type: 'ai_memory.changed', payload: { conversation_id: 'g' } },
      ],
    }
    const api = fakeApi(async (since) => (since === 0 ? snapshot : changed))
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    await session.syncNow()
    expect(session.aiMemoryRevision).toEqual({ g: 2 })
  })

  it('sends the backfill only when switching on, and reports an older server', async () => {
    const api = fakeApi(async () => snapshot)
    const bodies: unknown[] = []
    api.updateConversation = async (id, body) => {
      bodies.push(body)
      return { ...group, id, ai_memory_enabled: body.ai_memory_enabled }
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.setAiMemory('g', true, true)
    await session.setAiMemory('g', true, false)
    await session.setAiMemory('g', false, true)
    expect(bodies).toEqual([{ ai_memory_enabled: true, ai_memory_backfill: true }, { ai_memory_enabled: true }, { ai_memory_enabled: false }])
    expect(session.data.conversations.g.ai_memory_enabled).toBe(false)

    api.updateConversation = async (id) => ({ ...group, id })
    await expect(session.setAiMemory('g', true, false)).rejects.toThrow('Le serveur ne gère pas encore ce réglage')
    api.aiMemory = async () => { throw new ApiError(404, 'not_found', 'no route') }
    expect(await session.aiMemory('g')).toBeNull()
    api.aiMemory = async () => { throw new ApiError(403, 'not_admin', 'no') }
    await expect(session.aiMemory('g')).rejects.toBeInstanceOf(ApiError)
  })

  it('sends the agents switch and reports an older server (#224)', async () => {
    const api = fakeApi(async () => snapshot)
    const bodies: unknown[] = []
    api.updateConversation = async (id, body) => {
      bodies.push(body)
      return { ...group, id, agents_blocked: body.agents_blocked }
    }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    await session.setAgentsBlocked('g', true)
    expect(bodies).toEqual([{ agents_blocked: true }])
    expect(session.data.conversations.g.agents_blocked).toBe(true)
    api.updateConversation = async (id) => ({ ...group, id })
    await expect(session.setAgentsBlocked('g', false)).rejects.toThrow('Le serveur ne gère pas encore ce réglage')
  })
})

describe('Session wake-up (#310)', () => {
  it('back online, it syncs even when the connection held; stopped, it does not', async () => {
    let calls = 0
    const api = fakeApi(async () => {
      calls++
      return snapshot
    })
    // Its own sockets: sessions of other tests may still listen to `online` and redo theirs.
    const sockets: FakeSocket[] = []
    const session = new Session(api, ME, 'device', { createSocket: () => { const socket = new FakeSocket(); sockets.push(socket); return socket }, cache: null })
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    sockets[0].onopen?.()
    await vi.advanceTimersByTimeAsync(0)
    const before = calls
    window.dispatchEvent(new Event('online'))
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(before + 1)
    expect(sockets).toHaveLength(1)
    session.stop()
    window.dispatchEvent(new Event('online'))
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toBe(before + 1)
  })
})

describe('Session private translation', () => {
  const withMessage: SyncResponse = { ...snapshot, snapshot: { ...snapshot.snapshot!, messages: [message] } }
  const answer = { message_id: 'm', to: 'en', from: 'fr', label: '🌐 Traduit du français', text: 'Hi' }

  async function started() {
    const api = fakeApi(async () => withMessage)
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    return { api, session }
  }

  it('keeps the translation for the message, then hides it', async () => {
    const { api, session } = await started()
    const asked = deferred<typeof answer>()
    const langs: (string | null | undefined)[] = []
    api.translateMessage = (_id, options) => { langs.push(options?.lang); return asked.promise }
    const done = session.translate(message, 'en')
    expect(session.translating.m).toBe(true)
    asked.resolve(answer)
    await done
    expect(langs).toEqual(['en'])
    expect(session.translating.m).toBeUndefined()
    expect(session.data.privateTranslations.m).toEqual({ to: 'en', from: 'fr', label: '🌐 Traduit du français', text: 'Hi' })
    session.hideTranslation('m')
    expect(session.data.privateTranslations.m).toBeUndefined()
  })

  it('drops an answer for a message edited meanwhile', async () => {
    const { api, session } = await started()
    const asked = deferred<typeof answer>()
    api.translateMessage = () => asked.promise
    const done = session.translate(message)
    session.data.messages.g[0] = { ...message, body: 'Coucou', edited_at: '2026-10-06T11:00:00Z' }
    asked.resolve(answer)
    await done
    expect(session.data.privateTranslations.m).toBeUndefined()
  })

  it('throws the refusal and leaves the bubble as it was', async () => {
    const { api, session } = await started()
    api.translateMessage = async () => { throw new ApiError(504, 'ai_timeout', 'ai timeout') }
    await expect(session.translate(message)).rejects.toMatchObject({ status: 504 })
    expect(session.translating.m).toBeUndefined()
    expect(session.data.privateTranslations.m).toBeUndefined()
  })

  it('names the languages once known', async () => {
    const { api, session } = await started()
    api.translationLanguages = async () => [{ code: 'fr', name: 'français' }]
    expect(session.translationLanguagesKnown).toBeNull()
    await session.translationLanguages()
    expect(session.translationLanguagesKnown).toEqual([{ code: 'fr', name: 'français' }])
  })
})

describe('Session report, block and terms (#3)', () => {
  it('blocking and unblocking show at once; the terms once accepted are no longer asked', async () => {
    const api = fakeApi(async () => snapshot)
    api.settings = async () => ({ ...DEFAULT_SETTINGS, terms_accepted: false, blocked_user_ids: ['ann'] })
    const calls: string[] = []
    api.blockUser = async (id) => { calls.push(`block ${id}`) }
    api.unblockUser = async (id) => { calls.push(`unblock ${id}`) }
    api.acceptTerms = async () => { calls.push('terms') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache: null })
    await session.loadSettings()
    expect([...session.blocked]).toEqual(['ann'])
    await session.setBlocked('tom', true)
    expect([...session.blocked]).toEqual(['ann', 'tom'])
    await session.setBlocked('ann', false)
    expect([...session.blocked]).toEqual(['tom'])
    await session.acceptTerms()
    expect(session.settings?.terms_accepted).toBe(true)
    expect(calls).toEqual(['block tom', 'unblock ann', 'terms'])
  })

  it('a refused block changes nothing', async () => {
    const api = fakeApi(async () => snapshot)
    api.blockUser = async () => { throw new ApiError(400, 'bad_request', 'not a person') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache: null })
    await session.loadSettings()
    await expect(session.setBlocked('ia', true)).rejects.toBeInstanceOf(ApiError)
    expect(session.blocked.size).toBe(0)
  })

  it('a reaction refused `blocked`: « Tu ne peux pas écrire… », forgotten when my settings change', async () => {
    const api = fakeApi(async () => ({ ...snapshot, snapshot: { ...snapshot.snapshot!, messages: [message] } }))
    api.setReaction = async () => { throw new ApiError(403, 'blocked', 'blocked') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache: null })
    await session.syncNow()
    await session.toggleReaction('m', '👍')
    expect(session.writeRefused).toEqual({ g: true })
    expect(session.syncError).toBeNull()
    await session.loadSettings()
    expect(session.writeRefused).toEqual({})
  })

  it('blocking or unblocking someone forgets « Tu ne peux pas écrire… »', async () => {
    const api = fakeApi(async () => snapshot)
    api.blockUser = async () => {}
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket(), cache: null })
    session.writeRefused = { g: true }
    await session.setBlocked('tom', true)
    expect(session.writeRefused).toEqual({})
  })
})

describe('Session server info (multi-server spec 2026-12-27)', () => {
  const INFO = { name: 'Asso du quartier', short_name: 'Asso', color: '#7c3aed', icon_url: null, updated_at: '2026-12-27T10:00:00Z' }
  const updated: SyncResponse = { snapshot: null, has_more: false, cursor: 2, events: [{ id: 2, conversation_id: null, type: 'server.updated', payload: {} }] }

  it('loads it at start, and again after server.updated', async () => {
    const api = fakeApi(async (since) => (since === 0 ? snapshot : updated))
    let renamed = false
    api.serverInfo = async () => (renamed ? { ...INFO, name: 'Les voisins' } : { ...INFO })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    expect(session.serverInfo).toBeNull()
    session.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.serverInfo?.name).toBe('Asso du quartier')
    renamed = true
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.serverInfo?.name).toBe('Les voisins')
  })

  it('reads it again, and `server_admin`, after a snapshot (it skips `server.updated`)', async () => {
    let since0 = 0
    const api = fakeApi(async (since) => (since === 0 ? (since0++, snapshot) : { snapshot: null, has_more: false, cursor: 1, events: [] }))
    let infoCalls = 0
    api.serverInfo = async () => (++infoCalls === 1 ? { ...INFO } : { ...INFO, name: 'Les voisins' })
    api.me = async () => ({ ...ME, server_admin: true })
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(since0).toBe(1)
    expect(session.serverInfo?.name).toBe('Asso du quartier')
    expect(session.me.server_admin).toBe(true)
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(infoCalls).toBe(1)
  })

  it('an older server (405 on GET /users/me) keeps me as I was', async () => {
    const api = fakeApi(async () => snapshot)
    api.serverInfo = async () => ({ ...INFO })
    api.me = async () => { throw new ApiError(405, 'method_not_allowed', 'x') }
    const session = new Session(api, { ...ME, server_admin: true }, 'device', { createSocket: () => new FakeSocket() })
    await session.syncNow()
    await vi.advanceTimersByTimeAsync(0)
    expect(session.me.server_admin).toBe(true)
  })

  it('an older server (404): its host as name; another failure keeps what was known', async () => {
    const api = fakeApi(async () => snapshot)
    api.serverInfo = async () => { throw new ApiError(404, 'not_found', 'not found') }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.loadServerInfo()
    expect(session.serverInfo).toMatchObject({ name: location.hostname, icon_url: null, color: null })
    api.serverInfo = async () => ({ ...INFO })
    await session.loadServerInfo()
    api.serverInfo = async () => { throw new ApiError(0, 'network', 'offline') }
    await session.loadServerInfo()
    expect(session.serverInfo?.name).toBe('Asso du quartier')
  })

  it('« Mon serveur »: the icon is uploaded as an avatar, then set; every answer becomes the info', async () => {
    const api = fakeApi(async () => snapshot)
    const calls: string[] = []
    api.upload = async (_file, purpose) => { calls.push(`upload ${purpose}`); return { id: 'media-1', width: 512, height: 512, size: 1, mime: 'image/jpeg' } }
    api.setServerIcon = async (id) => { calls.push(`icon ${id}`); return { ...INFO, icon_url: 'https://x/server/icon?v=1' } }
    api.removeServerIcon = async () => ({ ...INFO })
    api.updateServerInfo = async (changes) => { calls.push(`patch ${JSON.stringify(changes)}`); return { ...INFO, ...changes } }
    const session = new Session(api, ME, 'device', { createSocket: () => new FakeSocket() })
    await session.setServerIcon(new Blob(['x']))
    expect(session.serverInfo?.icon_url).toBe('https://x/server/icon?v=1')
    await session.removeServerIcon()
    expect(session.serverInfo?.icon_url).toBeNull()
    await session.updateServerInfo({ short_name: 'Voisins' })
    expect(session.serverInfo?.short_name).toBe('Voisins')
    expect(calls).toEqual(['upload avatar', 'icon media-1', 'patch {"short_name":"Voisins"}'])
  })
})
