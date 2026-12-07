import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { Member, User } from '../api/types'
import {
  badgeText, looksUnread, READ_ACTION_TITLES, readAction, readActionError, readBy, readByMembers, readDue, readReceipt, receiptLabel,
  showsUnreadDot, unreadCount, unreadDivider, unreadState, unreadTotal, type ReadByMember,
} from './reads'

describe('readBy', () => {
  // Shared with the other clients: contract/cases/read_by.json.
  const cases: { name: string; me: string; message: { author_id: string; seq: number; created_at: string }; members: ReadByMember[]; read: string[]; unread: string[] }[] =
    JSON.parse(readFileSync(new URL('../../../../contract/cases/read_by.json', import.meta.url), 'utf8'))
  it.each(cases.map((c) => [c.name, c] as const))('%s', (_, c) => {
    const lists = readBy(c.message, c.members, c.me)
    expect(lists.read.map((m) => m.user_id)).toEqual(c.read)
    expect(lists.unread.map((m) => m.user_id)).toEqual(c.unread)
  })

  it('compares instants, not text: a whole second comes before its fractions', () => {
    // As text, « 10:00:00Z » sorts after « 10:00:00.5Z » ('Z' > '.').
    const tom: ReadByMember = { user_id: 'tom', display_name: 'Tom', kind: 'human', last_read_seq: 0, joined_at: '2026-10-14T10:00:00Z' }
    expect(readBy({ author_id: 'me', seq: 1, created_at: '2026-10-14T10:00:00.5Z' }, [tom], 'me').unread).toEqual([tom])
  })

  it('leaves out the system account bije_app (#213)', () => {
    const app: ReadByMember = { user_id: 'app', display_name: 'bije_app', kind: 'system', last_read_seq: 0, joined_at: '2026-10-14T09:00:00Z' }
    expect(readBy({ author_id: 'me', seq: 1, created_at: '2026-10-14T10:00:00Z' }, [app], 'me')).toEqual({ read: [], unread: [] })
  })

  it('takes the names and kinds from the users; one not known yet is a human', () => {
    const member = (user_id: string, last_read_seq: number): Member => ({
      conversation_id: 'c', user_id, role: 'member', joined_at: '2026-10-01T08:00:00Z', last_read_seq, muted_until: null,
    })
    const users: Record<string, User> = {
      tom: { id: 'tom', display_name: 'Tom', avatar_media_id: 'p1', kind: 'human' },
      ia: { id: 'ia', display_name: 'ia', avatar_media_id: null, kind: 'bot' },
    }
    const members = readByMembers({ tom: member('tom', 3), ia: member('ia', 3), ghost: member('ghost', 1) }, users)
    expect(members.map((m) => [m.user_id, m.display_name, m.kind, m.avatar_media_id])).toEqual([
      ['tom', 'Tom', 'human', 'p1'], ['ia', 'ia', 'bot', null], ['ghost', 'Quelqu’un', 'human', null],
    ])
    const lists = readBy({ author_id: 'me', seq: 2, created_at: '2026-10-14T10:00:00Z' }, members, 'me')
    expect(lists.read.map((m) => m.user_id)).toEqual(['tom'])
    expect(lists.unread.map((m) => m.user_id)).toEqual(['ghost'])
  })
})

describe('readReceipt', () => {
  const person = (user_id: string, last_read_seq: number, kind: 'human' | 'bot' = 'human', joined_at = '2026-10-01T08:00:00Z'): ReadByMember =>
    ({ user_id, display_name: user_id, kind, last_read_seq, joined_at })
  const mine = (seq: number) => ({ author_id: 'me', seq, created_at: '2026-10-14T10:00:00Z' })

  // QueriesTests.testReadReceiptsCountOtherHumansOnly: Léa read 2, Tom read 1, the bot 0.
  const members = [person('me', 2), person('lea', 2), person('tom', 1), person('ia', 0, 'bot')]
  it('counts other humans only', () => {
    expect(readReceipt(readBy(mine(1), members, 'me'))).toEqual({ readers: 2, audience: 2, readByAll: true })
    expect(readReceipt(readBy(mine(2), members, 'me'))).toEqual({ readers: 1, audience: 2, readByAll: false })
  })
  it('leaves out who joined after the message, like « Qui a lu »', () => {
    // The server starts a new member past the end: without the rule, they would have read everything.
    const late = [...members, person('new', 20, 'human', '2026-10-14T10:00:01Z')]
    expect(readReceipt(readBy(mine(2), late, 'me'))).toEqual({ readers: 1, audience: 2, readByAll: false })
    expect(readReceipt(readBy(mine(1), late, 'me'))).toEqual({ readers: 2, audience: 2, readByAll: true })
    expect(receiptLabel(readReceipt(readBy(mine(2), late, 'me')))).toBe('Lu par 1')
  })
  it('is never read by all without an audience', () => {
    expect(readReceipt({ read: [], unread: [] })).toEqual({ readers: 0, audience: 0, readByAll: false })
    expect(readReceipt(readBy(mine(1), [person('me', 1), person('ia', 1, 'bot')], 'me'))).toEqual({ readers: 0, audience: 0, readByAll: false })
  })
  it('labels like the bubble mark', () => {
    expect(receiptLabel({ readers: 1, audience: 1, readByAll: true })).toBe('Lu')
    expect(receiptLabel({ readers: 2, audience: 4, readByAll: false })).toBe('Lu par 2')
    expect(receiptLabel({ readers: 0, audience: 4, readByAll: false })).toBeNull()
    expect(receiptLabel(null)).toBeNull()
  })
})

describe('unread', () => {
  it('counts last_seq minus my read position, never below zero', () => {
    expect(unreadCount(2, 1)).toBe(1)
    expect(unreadCount(2, 5)).toBe(0)
    expect(unreadCount(7, null)).toBe(0)
  })
  it('caps the badge at 99+', () => {
    expect(badgeText(1)).toBe('1')
    expect(badgeText(99)).toBe('99')
    expect(badgeText(100)).toBe('99+')
  })
})

describe('« Marquer comme non lu »', () => {
  const state = (unread: number, markedUnread: boolean) => ({ unread, markedUnread })

  it('reads my member row; an older server without the key, or not a member: not marked', () => {
    expect(unreadState(5, { last_read_seq: 3, marked_unread: true })).toEqual(state(2, true))
    expect(unreadState(5, { last_read_seq: 5, marked_unread: false })).toEqual(state(0, false))
    expect(unreadState(5, { last_read_seq: 5 })).toEqual(state(0, false))
    expect(unreadState(5, undefined)).toEqual(state(0, false))
  })

  it('a dot only when marked with nothing to read; with messages to read the count shows', () => {
    expect(showsUnreadDot(state(0, true))).toBe(true)
    expect(showsUnreadDot(state(3, true))).toBe(false)
    expect(showsUnreadDot(state(0, false))).toBe(false)
    expect(looksUnread(state(0, true))).toBe(true)
    expect(looksUnread(state(3, false))).toBe(true)
    expect(looksUnread(state(0, false))).toBe(false)
  })

  it('offers « non lu » when nothing shows as unread, « lu » otherwise', () => {
    expect(readAction(state(0, false))).toBe('markUnread')
    expect(readAction(state(0, true))).toBe('markRead')
    expect(readAction(state(2, false))).toBe('markRead')
    expect(readAction(state(2, true))).toBe('markRead')
    expect(READ_ACTION_TITLES).toEqual({ markUnread: 'Marquer comme non lu', markRead: 'Marquer comme lu' })
  })

  it('the total counts 1 for a marked conversation with nothing to read, like the server badge', () => {
    expect(unreadTotal([])).toBe(0)
    expect(unreadTotal([state(3, false), state(0, true), state(2, true), state(0, false)])).toBe(6)
  })

  it('a read is due for new messages, or to clear a mark that was there when the screen opened', () => {
    expect(readDue(5, 3, false, false)).toBe(true)
    expect(readDue(5, 5, false, false)).toBe(false)
    // Marked when the screen opened, still marked: sent with nothing new to read.
    expect(readDue(5, 5, true, true)).toBe(true)
    // Marked during the visit: stays until the next opening.
    expect(readDue(5, 5, true, false)).toBe(false)
    // Cleared meanwhile (another device): nothing to send.
    expect(readDue(5, 5, false, true)).toBe(false)
  })

  it('says why the action failed', () => {
    expect(readActionError('markUnread', new ApiError(0, 'network', ''))).toBe('Action impossible. Vérifie ta connexion internet.')
    expect(readActionError('markRead', new ApiError(403, 'not_member', ''))).toBe('Tu ne fais plus partie de cette conversation.')
    expect(readActionError('markUnread', new ApiError(404, 'internal', ''))).toBe('Le serveur ne gère pas encore « Marquer comme non lu ». Réessaie après sa mise à jour.')
    expect(readActionError('markUnread', new ApiError(405, 'internal', ''))).toContain('ne gère pas encore')
    expect(readActionError('markUnread', new ApiError(500, 'internal', ''))).toBe('Impossible de marquer la conversation comme non lue.')
    expect(readActionError('markRead', new Error('boom'))).toBe('Impossible de marquer la conversation comme lue.')
  })
})

// Ported from UnreadDividerTests.swift. Rows newest first, id "m<seq>".
type Row = { id: string; seq: number | null; isMine: boolean }
const row = (seq: number | null, mine = false): Row => ({ id: seq === null ? 'pending' : `m${seq}`, seq, isMine: mine })
const rows = (from: number, to: number): Row[] => {
  const out: Row[] = []
  for (let s = to; s >= from; s--) out.push(row(s))
  return out
}

describe('unreadDivider', () => {
  it('needs a known read position', () => {
    expect(unreadDivider(rows(1, 5), null, null)).toBeNull()
  })
  it('sits above the oldest unread message', () => {
    expect(unreadDivider(rows(1, 5), 3, null)).toEqual({ aboveId: 'm4', count: 2, label: '2 messages non lus' })
    expect(unreadDivider(rows(1, 5), 4, null)?.label).toBe('1 message non lu')
  })
  it('shows nothing when everything is read', () => {
    expect(unreadDivider(rows(1, 5), 5, null)).toBeNull()
  })
  it('never counts my own messages', () => {
    expect(unreadDivider([row(5, true), row(4, true), row(3)], 3, null)).toBeNull()
    const interleaved = [row(null, true), row(6), row(5, true), row(4), row(3)]
    const placement = unreadDivider(interleaved, 3, null)
    expect(placement?.aboveId).toBe('m4')
    expect(placement?.count).toBe(2)
  })
  it('waits until every unread message is loaded', () => {
    expect(unreadDivider(rows(6, 10), 2, null)).toBeNull()
    expect(unreadDivider(rows(3, 10), 2, null)?.aboveId).toBe('m3')
    expect(unreadDivider([row(5), row(4, true)], 3, null)?.aboveId).toBe('m5')
  })
  it('ignores messages arriving during the visit', () => {
    expect(unreadDivider(rows(1, 6), 5, 5)).toBeNull()
    const placement = unreadDivider(rows(1, 7), 2, 5)
    expect(placement?.aboveId).toBe('m3')
    expect(placement?.count).toBe(3)
  })
})
