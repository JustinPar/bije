import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { applyBijou, applyEvent, applySnapshot, addHistory, dropBijou, emptyData, messagesOf, reducedCardBijoux, replaceBijoux, setMyBijouStatus, UnknownConversation } from './data'
import { unreadState } from '../logic/reads'
import type { Member, Message, SyncEvent, SyncResponse } from '../api/types'

const fixture = (name: string) =>
  JSON.parse(readFileSync(new URL(`../../../../contract/fixtures/${name}.json`, import.meta.url), 'utf8'))

const GROUP = 'c0000000-0000-4000-8000-00000000000a'

function loaded() {
  const snap: SyncResponse = fixture('sync_snapshot')
  const data = emptyData()
  applySnapshot(data, snap.snapshot!, snap.cursor)
  return data
}

describe('snapshot', () => {
  it('fills users, conversations, members, messages by seq and reactions', () => {
    const data = loaded()
    const snap: SyncResponse = fixture('sync_snapshot')
    expect(Object.keys(data.users)).toHaveLength(snap.snapshot!.users.length)
    expect(data.conversations[GROUP].title).toBe('Famille')
    const seqs = messagesOf(data, GROUP).map((m) => m.seq)
    expect(seqs).toEqual([...seqs].sort((a, b) => a - b))
    expect(data.cursor).toBe(snap.cursor)
    const reacted = snap.snapshot!.reactions[0]
    expect(data.reactions[reacted.message_id]).toContainEqual(reacted)
  })

  it('keeps each group’s emoji (« Group emoji »), none for a direct conversation', () => {
    const data = loaded()
    expect(data.conversations[GROUP].avatar_emoji).toBe('👨‍👩‍👧')
    expect(data.conversations['c0000000-0000-4000-8000-00000000000b'].avatar_emoji).toBeNull()
  })

  it('replaces what was there', () => {
    const data = loaded()
    data.conversations['old'] = { ...data.conversations[GROUP], id: 'old' }
    applySnapshot(data, fixture('sync_snapshot').snapshot, 7)
    expect(data.conversations['old']).toBeUndefined()
    expect(data.cursor).toBe(7)
  })
})

describe('every event type of the contract', () => {
  const ME = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
  const events: SyncResponse = fixture('sync_events')

  it('applies them in order without throwing, and reports only new messages of others', () => {
    const data = loaded()
    const incoming = events.events.flatMap((event) => applyEvent(data, event, ME))
    expect(incoming.every((m) => m.author_id !== ME)).toBe(true)
    expect(incoming.map((m) => m.id)).toContain('a0000000-0000-4000-8000-000000000004')
  })

  it('conversation.updated brings the group’s emoji', () => {
    const data = loaded()
    for (const event of events.events) applyEvent(data, event, ME)
    expect(data.conversations['c0000000-0000-4000-8000-00000000000c'].avatar_emoji).toBe('🏡')
  })

  it('message.new upserts by id instead of duplicating', () => {
    const data = loaded()
    const event = events.events.find((e) => e.type === 'message.new')!
    applyEvent(data, event, ME)
    applyEvent(data, event, ME)
    const id = (event.payload as { message: { id: string } }).message.id
    expect(messagesOf(data, GROUP).filter((m) => m.id === id)).toHaveLength(1)
  })

  it('message.updated replaces the message (a deletion empties it)', () => {
    const data = loaded()
    const event = events.events.find((e) => e.type === 'message.updated')!
    applyEvent(data, event, ME)
    const message = (event.payload as { message: { id: string; body: string } }).message
    expect(messagesOf(data, GROUP).find((m) => m.id === message.id)?.body).toBe(message.body)
  })

  it('reactions are set once and unset', () => {
    const data = loaded()
    const set = events.events.find((e) => e.type === 'reaction.set')!
    applyEvent(data, set, ME)
    applyEvent(data, set, ME)
    const p = set.payload as { message_id: string; user_id: string; emoji: string }
    expect(data.reactions[p.message_id].filter((r) => r.user_id === p.user_id && r.emoji === p.emoji)).toHaveLength(1)
    applyEvent(data, { ...set, type: 'reaction.unset' } as never, ME)
    expect(data.reactions[p.message_id].some((r) => r.user_id === p.user_id && r.emoji === p.emoji)).toBe(false)
  })

  it('read.updated moves the member forward, never back', () => {
    const data = loaded()
    const read = events.events.find((e) => e.type === 'read.updated')!
    const p = read.payload as { conversation_id: string; user_id: string; seq: number }
    applyEvent(data, read, ME)
    expect(data.members[p.conversation_id][p.user_id].last_read_seq).toBe(p.seq)
    applyEvent(data, { ...read, payload: { ...p, seq: 0 } } as never, ME)
    expect(data.members[p.conversation_id][p.user_id].last_read_seq).toBe(p.seq)
  })

  it('member.removed of me drops the conversation', () => {
    const data = loaded()
    applyEvent(data, { id: 999, conversation_id: GROUP, type: 'member.removed', payload: { conversation_id: GROUP, user_id: ME } }, ME)
    expect(data.conversations[GROUP]).toBeUndefined()
    expect(messagesOf(data, GROUP)).toEqual([])
  })

  it('member.removed of someone else removes the member only', () => {
    const data = loaded()
    const other = Object.keys(data.members[GROUP]).find((id) => id !== ME)!
    applyEvent(data, { id: 999, conversation_id: GROUP, type: 'member.removed', payload: { conversation_id: GROUP, user_id: other } }, ME)
    expect(data.members[GROUP][other]).toBeUndefined()
    expect(data.conversations[GROUP]).toBeDefined()
  })

  it('an unknown event type is ignored', () => {
    const data = loaded()
    expect(applyEvent(data, { id: 1000, conversation_id: null, type: 'future.thing', payload: {} }, ME)).toEqual([])
  })

  it('public_groups.changed is for the session (the dot): the data stays as it is', () => {
    const data = loaded()
    const before = JSON.stringify(data)
    expect(applyEvent(data, events.events.find((e) => e.type === 'public_groups.changed')!, ME)).toEqual([])
    expect(JSON.stringify(data)).toBe(before)
  })
})

describe('« Marquer comme non lu » (marked_unread)', () => {
  const ME = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
  const TOM = '9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c'
  const VOISINS = 'c0000000-0000-4000-8000-00000000000c'
  const events: SyncResponse = fixture('sync_events')
  const ofType = (type: string) => events.events.find((e) => e.type === type)!

  it('the snapshot keeps the mark; an older server without the key reads as not marked', () => {
    const data = loaded()
    expect(data.members[GROUP][ME].marked_unread).toBe(false)
    expect(unreadState(data.conversations[GROUP].last_seq, data.members[GROUP][ME]).markedUnread).toBe(false)
    const snap: SyncResponse = fixture('sync_snapshot')
    const old = { ...snap.snapshot!, members: snap.snapshot!.members.map(({ marked_unread: _, ...rest }) => rest) }
    applySnapshot(data, old, 1)
    expect('marked_unread' in data.members[GROUP][ME]).toBe(false)
    expect(unreadState(data.conversations[GROUP].last_seq, data.members[GROUP][ME]).markedUnread).toBe(false)
  })

  it('member.updated sets the mark, then clears it; read.updated leaves it alone', () => {
    const data = loaded()
    const set = ofType('member.updated')
    applyEvent(data, set, ME)
    expect(data.members[GROUP][TOM].marked_unread).toBe(true)
    const p = set.payload as { conversation_id: string; member: Member }
    applyEvent(data, { id: 200, conversation_id: GROUP, type: 'read.updated', payload: { conversation_id: GROUP, user_id: TOM, seq: 3 } }, ME)
    expect(data.members[GROUP][TOM].marked_unread).toBe(true)
    applyEvent(data, { ...set, id: 201, payload: { ...p, member: { ...p.member, last_read_seq: 3, marked_unread: false } } } as SyncEvent, ME)
    expect(data.members[GROUP][TOM].marked_unread).toBe(false)
  })

  it('the members of a conversation.updated bundle keep their mark', () => {
    const data = loaded()
    const bundle = events.events.find((e) => e.type === 'conversation.updated' && (e.payload as { members?: Member[] }).members)!
    const p = bundle.payload as { members: Member[] }
    applyEvent(data, { ...bundle, payload: { ...p, members: p.members.map((m) => ({ ...m, marked_unread: true })) } } as SyncEvent, ME)
    expect(data.members[VOISINS][ME].marked_unread).toBe(true)
  })
})

describe('history', () => {
  it('older messages merge in seq order with their reactions', () => {
    const data = loaded()
    const page = fixture('messages_page')
    const older = { ...page.messages[0], id: 'older', seq: -5, conversation_id: GROUP }
    addHistory(data, { messages: [older], reactions: [{ ...page.reactions[0], message_id: 'older' }] })
    expect(messagesOf(data, GROUP)[0].id).toBe('older')
    expect(data.reactions['older']).toHaveLength(1)
  })
})

describe('rules shared with the iPhone (research §7)', () => {
  const ME = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
  const known = () => messagesOf(loaded(), GROUP)[0]

  it('message.updated for an unknown message is ignored', () => {
    const data = loaded()
    const ghost = { ...known(), id: 'ghost', seq: 99 }
    applyEvent(data, { id: 1, conversation_id: GROUP, type: 'message.updated', payload: { message: ghost } }, ME)
    expect(messagesOf(data, GROUP).some((m) => m.id === 'ghost')).toBe(false)
  })

  it('message.updated adds, then removes, the link preview', () => {
    const data = loaded()
    const preview = fixture('message').link_preview
    const withPreview = { ...known(), link_preview: preview }
    applyEvent(data, { id: 1, conversation_id: GROUP, type: 'message.updated', payload: { message: withPreview } }, ME)
    expect(messagesOf(data, GROUP).find((m) => m.id === withPreview.id)?.link_preview).toEqual(preview)
    applyEvent(data, { id: 2, conversation_id: GROUP, type: 'message.updated', payload: { message: { ...withPreview, link_preview: null } } }, ME)
    expect(messagesOf(data, GROUP).find((m) => m.id === withPreview.id)?.link_preview).toBeNull()
  })

  it('keeps a translation, which an edit (message.updated) takes away', () => {
    const data = loaded()
    const translation = fixture('translated_message').translation
    const translated = { ...known(), translation }
    applyEvent(data, { id: 1, conversation_id: GROUP, type: 'message.updated', payload: { message: translated } }, ME)
    expect(messagesOf(data, GROUP).find((m) => m.id === translated.id)?.translation).toEqual(translation)
    applyEvent(data, { id: 2, conversation_id: GROUP, type: 'message.updated', payload: { message: { ...translated, body: 'Autre', translation: null } } }, ME)
    expect(messagesOf(data, GROUP).find((m) => m.id === translated.id)?.translation).toBeNull()
  })

  it('keeps my private translation while the message stays the same, forgets it once edited or deleted', () => {
    const fromFixture = fixture('private_translation')
    const { message_id: _id, ...translation } = fromFixture
    const data = loaded()
    const message = known()
    const event = (id: number, m: Message): SyncEvent => ({ id, conversation_id: GROUP, type: 'message.updated', payload: { message: m } })
    data.privateTranslations[message.id] = translation
    applyEvent(data, event(1, { ...message, link_preview: null }), ME)
    expect(data.privateTranslations[message.id]).toEqual(translation)
    applyEvent(data, event(2, { ...message, body: 'Autre', edited_at: '2026-11-07T12:00:00Z' }), ME)
    expect(data.privateTranslations[message.id]).toBeUndefined()
    data.privateTranslations[message.id] = translation
    applyEvent(data, event(3, { ...message, body: '', edited_at: '2026-11-07T12:00:00Z', deleted_at: '2026-11-07T12:01:00Z' }), ME)
    expect(data.privateTranslations[message.id]).toBeUndefined()
  })

  it('a snapshot keeps my private translations of messages unchanged', () => {
    const data = loaded()
    const message = known()
    const translation = { to: 'en', from: 'fr', label: '🌐 Traduit du français', text: 'Hello' }
    data.privateTranslations[message.id] = translation
    applySnapshot(data, fixture('sync_snapshot').snapshot, 20)
    expect(data.privateTranslations[message.id]).toEqual(translation)
  })

  it('reaction.set on an unknown message is ignored', () => {
    const data = loaded()
    applyEvent(data, { id: 1, conversation_id: GROUP, type: 'reaction.set', payload: { conversation_id: GROUP, message_id: 'ghost', user_id: ME, emoji: '👍' } }, ME)
    expect(data.reactions['ghost']).toBeUndefined()
  })

  it('an event on an unknown conversation asks for a full resync', () => {
    const data = loaded()
    const message = { ...known(), id: 'x', conversation_id: 'unknown' }
    expect(() => applyEvent(data, { id: 1, conversation_id: 'unknown', type: 'message.new', payload: { message } }, ME)).toThrow(UnknownConversation)
  })

  it('a second snapshot keeps older history of conversations still there and drops the others', () => {
    const data = loaded()
    addHistory(data, { messages: [{ ...known(), id: 'older', seq: -3 }], reactions: [] })
    data.conversations['left'] = { ...data.conversations[GROUP], id: 'left' }
    data.messages['left'] = [{ ...known(), id: 'l', conversation_id: 'left' }]
    applySnapshot(data, fixture('sync_snapshot').snapshot, 20)
    expect(messagesOf(data, GROUP).some((m) => m.id === 'older')).toBe(true)
    expect(data.messages['left']).toBeUndefined()
  })
})

describe('last_seq', () => {
  it('a new message moves the conversation last_seq forward, never back', () => {
    const data = loaded()
    const ME = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
    const base = messagesOf(data, GROUP)[0]
    applyEvent(data, { id: 1, conversation_id: GROUP, type: 'message.new', payload: { message: { ...base, id: 'n', seq: 40 } } }, ME)
    expect(data.conversations[GROUP].last_seq).toBe(40)
    addHistory(data, { messages: [{ ...base, id: 'o', seq: -1 }], reactions: [] })
    expect(data.conversations[GROUP].last_seq).toBe(40)
  })
})

describe('voice messages (#14)', () => {
  it('message.updated brings the transcript and keeps the server edited_at', () => {
    const data = loaded()
    const first = messagesOf(data, GROUP)[0]
    const edited = '2026-09-30T16:00:00Z'
    const voice = { ...first, kind: 'voice' as const, body: '', edited_at: edited, voice: { duration_ms: 42_000, status: 'pending' as const, transcript: null, summary: null, audio_expired: false } }
    applyEvent(data, { id: 1000, conversation_id: GROUP, type: 'message.new', payload: { message: { ...voice, id: 'v1', seq: 999 } } }, 'me')
    const done = { ...voice, id: 'v1', seq: 999, voice: { ...voice.voice, status: 'done' as const, transcript: 'Salut' } }
    applyEvent(data, { id: 1001, conversation_id: GROUP, type: 'message.updated', payload: { message: done } }, 'me')
    const stored = messagesOf(data, GROUP).find((m) => m.id === 'v1')!
    expect(stored.voice?.transcript).toBe('Salut')
    expect(stored.edited_at).toBe(edited)
  })
})

describe('file messages', () => {
  it('message.new keeps the file of the contract; a caption edit keeps it too', () => {
    const data = loaded()
    const file = fixture('file_message')
    applyEvent(data, { id: 1000, conversation_id: GROUP, type: 'message.new', payload: { message: file } }, 'me')
    const stored = () => messagesOf(data, GROUP).find((m) => m.id === file.id)!
    expect(stored().file).toEqual({ name: 'Compte rendu été 2026.pdf', size: 1234567, mime: 'application/pdf' })
    const edited = { ...file, body: '', edited_at: '2026-09-30T15:08:00Z' }
    applyEvent(data, { id: 1001, conversation_id: GROUP, type: 'message.updated', payload: { message: edited } }, 'me')
    expect(stored().body).toBe('')
    expect(stored().file?.name).toBe('Compte rendu été 2026.pdf')
  })
})

describe('polls', () => {
  it('keeps my answers through shared events and takes the private poll.voted', async () => {
    const { applyEvent, applySnapshot, emptyData } = await import('./data')
    const data = emptyData()
    const poll = { question: 'Où ?', multiple: false, anonymous: true, allow_add: false, closes_at: null, closed_at: null, voter_count: 1,
      options: [{ id: 'o1', text: 'Pizza', votes: 1, voters: null, added_by: null }], my_votes: ['o1'] }
    const message = { id: 'm1', conversation_id: 'c1', seq: 1, author_id: 'u1', kind: 'poll' as const, body: '📊 Sondage : Où ?', media_id: null,
      reply_to_id: null, client_id: 'x', created_at: '2026-10-17T10:00:00Z', edited_at: null, deleted_at: null, poll }
    applySnapshot(data, { users: [], conversations: [{ id: 'c1', last_seq: 1 } as never], members: [], messages: [message], reactions: [] }, 1)
    const shared = { ...message, poll: { ...poll, voter_count: 2, my_votes: undefined } }
    applyEvent(data, { id: 2, conversation_id: 'c1', type: 'message.updated', payload: { message: shared } }, 'me')
    expect(data.messages.c1[0].poll?.voter_count).toBe(2)
    expect(data.messages.c1[0].poll?.my_votes).toEqual(['o1'])
    applyEvent(data, { id: 3, conversation_id: null, type: 'poll.voted', payload: { message_id: 'm1', option_ids: [] } }, 'me')
    expect(data.messages.c1[0].poll?.my_votes).toEqual([])
  })
})

describe('bijoux', () => {
  const ME = '9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c'
  const conversation = { id: GROUP, kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-10-20T09:00:00Z' } as const
  const card = (): Message => fixture('bijou_message')
  const hidden = (): Message => fixture('bijou_message_hidden')

  function withCard(message: Message = card()) {
    const data = emptyData()
    applySnapshot(data, { users: [], conversations: [{ ...conversation }], members: [], messages: [message], reactions: [] }, 1)
    return data
  }
  const updated = (message: Message): SyncEvent => ({ id: 2, conversation_id: GROUP, type: 'message.updated', payload: { message } })

  it('keeps my_status when a shared update omits it', () => {
    const data = withCard()
    const shared = card()
    delete shared.bijou!.my_status
    shared.bijou!.counts = { going: 9, maybe: 0, invited: 1 }
    applyEvent(data, updated(shared), ME)
    expect(messagesOf(data, GROUP)[0].bijou?.my_status).toBe('going')
    expect(messagesOf(data, GROUP)[0].bijou?.counts?.going).toBe(9)
  })

  it('a new card from an event takes my_status from the Bijou I hold when nothing is known for it', () => {
    const data = emptyData()
    applySnapshot(data, { users: [], conversations: [{ ...conversation }], members: [], messages: [], reactions: [] }, 1)
    data.bijoux['b0000000-0000-4000-8000-000000000001'] = { ...fixture('bijou'), my_status: 'going' }
    const shared = card()
    delete shared.bijou!.my_status
    applyEvent(data, { id: 2, conversation_id: GROUP, type: 'message.new', payload: { message: shared } }, ME)
    expect(messagesOf(data, GROUP)[0].bijou?.my_status).toBe('going')
    // What the card already knew wins over the cached Bijou.
    data.bijoux['b0000000-0000-4000-8000-000000000001'].my_status = 'maybe'
    const again = card()
    delete again.bijou!.my_status
    applyEvent(data, updated(again), ME)
    expect(messagesOf(data, GROUP)[0].bijou?.my_status).toBe('going')
    // Without a cached Bijou, nothing is made up.
    const other = { ...card(), id: 'a0000000-0000-4000-8000-0000000000bb', seq: 11, bijou: { ...card().bijou!, id: 'b-unknown' } }
    delete other.bijou.my_status
    applyEvent(data, { id: 3, conversation_id: GROUP, type: 'message.new', payload: { message: other } }, ME)
    expect('my_status' in messagesOf(data, GROUP)[1].bijou!).toBe(false)
  })

  it('clears my_status on an explicit null', () => {
    const data = withCard()
    const mine = card()
    mine.bijou!.my_status = null
    applyEvent(data, updated(mine), ME)
    expect(messagesOf(data, GROUP)[0].bijou?.my_status).toBeNull()
  })

  it('a reduced card never replaces a full one; reducedCardBijoux names it for a refetch', () => {
    const data = withCard()
    const reduced = card()
    reduced.bijou = { ...reduced.bijou!, visible: false, location: null, ends_at: null, counts: null, going_preview: [] }
    delete reduced.bijou.my_status
    applyEvent(data, updated(reduced), ME)
    expect(messagesOf(data, GROUP)[0].bijou?.visible).toBe(true)
    expect(messagesOf(data, GROUP)[0].bijou?.location).toBe('Le Perchoir')
    expect(reducedCardBijoux(updated(reduced))).toEqual(['b0000000-0000-4000-8000-000000000001'])
    expect(reducedCardBijoux(updated(card()))).toEqual([])
  })

  it('a snapshot is authoritative: its reduced card replaces a full one and the Bijou I held goes', () => {
    const data = withCard()
    data.bijoux['b0000000-0000-4000-8000-000000000001'] = fixture('bijou')
    const reduced = card()
    reduced.bijou = { ...reduced.bijou!, visible: false, location: null, ends_at: null, counts: null, going_preview: [] }
    delete reduced.bijou.my_status
    applySnapshot(data, { users: [], conversations: [{ ...conversation }], members: [], messages: [reduced], reactions: [] }, 3)
    expect(messagesOf(data, GROUP)[0].bijou).toMatchObject({ visible: false, location: null, counts: null, going_preview: [] })
    expect(messagesOf(data, GROUP)[0].bijou!.my_status ?? null).toBeNull()
    expect(data.bijoux['b0000000-0000-4000-8000-000000000001']).toBeUndefined()
  })

  it('a fetched Bijou fills its reduced cards; a 404 reduces them again and forgets it', () => {
    const data = withCard(hidden())
    const bijou = { ...fixture('bijou'), id: 'b0000000-0000-4000-8000-000000000002', title: 'Surprise pour Rob', visibility: 'private', my_status: 'invited' }
    applyBijou(data, bijou)
    const filled = messagesOf(data, GROUP)[0].bijou!
    expect(filled).toMatchObject({ visible: true, location: 'Le Perchoir', my_status: 'invited', going_preview: ['8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'] })
    expect(data.bijoux[bijou.id].title).toBe('Surprise pour Rob')
    dropBijou(data, bijou.id)
    expect(messagesOf(data, GROUP)[0].bijou).toMatchObject({ visible: false, location: null, counts: null, going_preview: [] })
    expect(data.bijoux[bijou.id]).toBeUndefined()
  })

  it('setMyBijouStatus patches every card of that bijou', () => {
    const second = { ...card(), id: 'a0000000-0000-4000-8000-0000000000ff', seq: 12 }
    const data = withCard()
    addHistory(data, { messages: [second, hidden()], reactions: [] })
    data.bijoux['b0000000-0000-4000-8000-000000000001'] = fixture('bijou')
    setMyBijouStatus(data, 'b0000000-0000-4000-8000-000000000001', 'maybe')
    const cards = messagesOf(data, GROUP).map((m) => [m.bijou?.id, m.bijou?.my_status])
    expect(cards).toEqual([
      ['b0000000-0000-4000-8000-000000000001', 'maybe'],
      ['b0000000-0000-4000-8000-000000000002', null],
      ['b0000000-0000-4000-8000-000000000001', 'maybe'],
    ])
    expect(data.bijoux['b0000000-0000-4000-8000-000000000001'].my_status).toBe('maybe')
  })

  it('replaceBijoux forgets the cached Bijoux of that list the page does not hold', () => {
    const data = emptyData()
    const one = fixture('bijou')
    data.bijoux.old = { ...one, id: 'old' }
    data.bijoux.past = { ...one, id: 'past', ends_at: '2026-01-01T00:00:00Z' }
    replaceBijoux(data, [one], (b) => b.id !== 'past')
    expect(Object.keys(data.bijoux).sort()).toEqual([one.id, 'past'])
  })

  it('ignores bijou events without touching data', () => {
    const data = withCard()
    const before = JSON.stringify(data)
    for (const event of (fixture('sync_events') as SyncResponse).events.filter((e) => e.type.startsWith('bijou'))) {
      expect(() => applyEvent(data, { ...event, conversation_id: 'c-unknown' }, ME)).not.toThrow(UnknownConversation)
    }
    expect(JSON.stringify(data)).toBe(before)
  })

  it('a snapshot keeps the Bijoux and the suggestions', () => {
    const data = withCard()
    data.bijoux.b = fixture('bijou')
    data.bijouSuggestions = fixture('bijou_suggestion').suggestions
    applySnapshot(data, fixture('sync_snapshot').snapshot, 9)
    expect(data.bijoux.b.title).toBe('Les 30 ans de Rob')
    expect(data.bijouSuggestions).toHaveLength(1)
  })

  it('a card without its bijou field (older server) stays a message with its fallback body', () => {
    const old = card()
    delete old.bijou
    const data = withCard(old)
    expect(messagesOf(data, GROUP)[0].body).toContain('💎 Bijou : Les 30 ans de Rob')
  })
})
