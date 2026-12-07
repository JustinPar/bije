// Read receipts, « Qui a lu », unread counts and the « n messages non lus » bar (port of BijeKit's
// Queries.swift receipt and unread rules, ReadReceipt and UnreadDivider.swift; « Qui a lu »:
// docs/superpowers/specs/2026-10-14-read-by-design.md, cases in contract/cases/read_by.json), and the
// « Marquer comme non lu » mark (contract: `PUT /conversations/{id}/unread`).

import { ApiError } from '../api/client'
import type { Member, User, Uuid } from '../api/types'

/** A member of the conversation as « Qui a lu » sees it: the read position, the user's name and kind. */
export interface ReadByMember {
  user_id: Uuid
  display_name: string
  kind: 'human' | 'bot' | 'system'
  last_read_seq: number
  joined_at: string
}

/** The two lists of « Qui a lu », in display order. */
export interface ReadBy<M extends ReadByMember = ReadByMember> {
  read: M[]
  unread: M[]
}

/**
 * Who read a message: its audience is the current human members (no AI nor system account) but its author, who were
 * there when it was sent (`joined_at <= created_at`, as instants); they read it when `last_read_seq >= seq`.
 * Each list: me first, then by lowercased name, then by id.
 */
export function readBy<M extends ReadByMember>(
  message: { author_id: Uuid; seq: number; created_at: string },
  members: M[],
  me: Uuid,
): ReadBy<M> {
  const sent = Date.parse(message.created_at)
  const key = (m: M) => [m.user_id === me ? 0 : 1, m.display_name.toLowerCase(), m.user_id] as const
  const audience = members
    .filter((m) => m.kind === 'human' && m.user_id !== message.author_id && Date.parse(m.joined_at) <= sent)
    .sort((a, b) => {
      const [x, y] = [key(a), key(b)]
      for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1
      return 0
    })
  return { read: audience.filter((m) => m.last_read_seq >= message.seq), unread: audience.filter((m) => m.last_read_seq < message.seq) }
}

/** The members of a conversation with their user's name, kind and photo; a user not known yet counts as a human. */
export function readByMembers(
  members: Record<Uuid, Member>,
  users: Record<Uuid, User>,
): (ReadByMember & { avatar_media_id: Uuid | null })[] {
  return Object.values(members).map((m) => {
    const user = users[m.user_id]
    return {
      user_id: m.user_id,
      display_name: user?.display_name ?? 'Quelqu’un',
      kind: user?.kind ?? 'human',
      avatar_media_id: user?.avatar_media_id ?? null,
      last_read_seq: m.last_read_seq,
      joined_at: m.joined_at,
    }
  })
}

export interface ReadReceipt {
  readers: number
  audience: number
  readByAll: boolean
}

/**
 * Receipt of one of my sent messages, from its « Qui a lu » so that the two always agree: the readers
 * and the audience of `readBy`. Like Swift, it exists even with no audience (then never read by all).
 */
export function readReceipt(lists: ReadBy): ReadReceipt {
  const readers = lists.read.length
  const audience = readers + lists.unread.length
  return { readers, audience, readByAll: audience > 0 && readers === audience }
}

/** « Lu » when everyone read it, « Lu par n » when some did, null otherwise. */
export function receiptLabel(r: ReadReceipt | null): 'Lu' | `Lu par ${number}` | null {
  if (!r) return null
  if (r.readByAll) return 'Lu'
  if (r.readers > 0) return `Lu par ${r.readers}`
  return null
}

/** Server rule `max(0, last_seq - last_read_seq)`, muted conversations included. Not a member: 0. */
export function unreadCount(lastSeq: number, myLastReadSeq: number | null): number {
  return Math.max(0, lastSeq - (myLastReadSeq ?? lastSeq))
}

export function badgeText(n: number): string {
  return n > 99 ? '99+' : String(n)
}

/** My unread state in one conversation: what its list row and the totals read. */
export interface UnreadState {
  /** Messages after my read position. */
  unread: number
  /** I marked it « non lu » (`marked_unread`). */
  markedUnread: boolean
}

/** From my member row; not a member: nothing unread, not marked. An older server omits the mark: not marked. */
export function unreadState(lastSeq: number, mine: { last_read_seq: number; marked_unread?: boolean } | null | undefined): UnreadState {
  return { unread: unreadCount(lastSeq, mine?.last_read_seq ?? null), markedUnread: mine?.marked_unread === true }
}

/** The row shows as unread: a numbered badge or a dot, the time in colour. */
export function looksUnread(s: UnreadState): boolean {
  return s.unread > 0 || s.markedUnread
}

/** Marked « non lu » with nothing to read: a dot without a number. With messages to read the count shows, mark or not. */
export function showsUnreadDot(s: UnreadState): boolean {
  return s.markedUnread && s.unread === 0
}

/**
 * Total of the tab title, like the server's badge: the unread messages of every conversation, plus 1 for
 * each conversation marked « non lu » with nothing to read.
 */
export function unreadTotal(states: UnreadState[]): number {
  return states.reduce((sum, s) => sum + (s.unread > 0 ? s.unread : s.markedUnread ? 1 : 0), 0)
}

/** The swipe of the phones' conversation list; on the web, the row's menu. */
export type ReadAction = 'markUnread' | 'markRead'

export const READ_ACTION_TITLES: Record<ReadAction, string> = {
  markUnread: 'Marquer comme non lu',
  markRead: 'Marquer comme lu',
}

/** « Marquer comme non lu » when nothing shows as unread, « Marquer comme lu » otherwise. */
export function readAction(s: UnreadState): ReadAction {
  return looksUnread(s) ? 'markRead' : 'markUnread'
}

/**
 * The screen shows the last message: `PUT …/read` is due when there are messages to read, or to clear
 * my mark when the conversation was marked « non lu » as the screen opened (`markedAtOpen`) and still is.
 * A mark set during the visit stays until the next opening (or until a new message is read there).
 */
export function readDue(lastSeq: number, myLastReadSeq: number, markedNow: boolean, markedAtOpen: boolean): boolean {
  return myLastReadSeq < lastSeq || (markedAtOpen && markedNow)
}

/** French message for a failed « Marquer comme lu / non lu ». */
export function readActionError(action: ReadAction, e: unknown): string {
  if (e instanceof ApiError) {
    if (e.status === 0) return 'Action impossible. Vérifie ta connexion internet.'
    if (e.code === 'not_member') return 'Tu ne fais plus partie de cette conversation.'
    // A server without the route answers 404 (no such route) or 405 (the site's files take the path).
    if (action === 'markUnread' && (e.status === 404 || e.status === 405)) {
      return 'Le serveur ne gère pas encore « Marquer comme non lu ». Réessaie après sa mise à jour.'
    }
  }
  return action === 'markUnread' ? 'Impossible de marquer la conversation comme non lue.' : 'Impossible de marquer la conversation comme lue.'
}

export interface UnreadDividerPlacement {
  /** Id of the row the bar sits above. */
  aboveId: string
  count: number
  label: string
}

/**
 * Above the oldest message from someone else with `lastReadSeq < seq <= lastSeqAtOpen` (both frozen
 * when the screen opened). Shown only when the loaded rows reach `lastReadSeq + 1`.
 */
export function unreadDivider(
  rowsNewestFirst: { id: string; seq: number | null; isMine: boolean }[],
  lastReadSeq: number | null,
  lastSeqAtOpen: number | null,
): UnreadDividerPlacement | null {
  if (lastReadSeq === null) return null
  const cap = lastSeqAtOpen ?? Number.MAX_SAFE_INTEGER
  const unread = rowsNewestFirst.filter((r) => !r.isMine && (r.seq ?? 0) > lastReadSeq && (r.seq ?? 0) <= cap)
  const oldest = unread[unread.length - 1]
  const seqs = rowsNewestFirst.map((r) => r.seq).filter((s): s is number => s !== null)
  if (!oldest || seqs.length === 0 || Math.min(...seqs) > lastReadSeq + 1) return null
  const count = unread.length
  return { aboveId: oldest.id, count, label: count === 1 ? '1 message non lu' : `${count} messages non lus` }
}
