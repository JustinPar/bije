// Where the conversation screen opens (port of BijeKit's UnreadLanding): on the « n messages non
// lus » bar when others wrote since my read position, on the newest message otherwise.

import type { UnreadDividerPlacement } from './reads'

export type LandingDecision = { kind: 'wait' } | { kind: 'stayAtNewest' } | { kind: 'land'; rowId: string }

/** Beyond this many unread, the screen opens on the newest message (the « Résumer » pill is the way in). */
export const MAX_UNREAD_LANDING = 500

/**
 * `pageCoversReadPosition`: the loaded messages reach `lastReadSeq + 1` (or hold the whole
 * conversation), so a missing bar means no unread message from others.
 */
export function decideLanding(
  divider: Pick<UnreadDividerPlacement, 'aboveId'> | null,
  lastReadSeq: number | null,
  unreadAtOpen: number | null,
  pageCoversReadPosition: boolean,
): LandingDecision {
  if (lastReadSeq === null || unreadAtOpen === null) return { kind: 'wait' }
  if (unreadAtOpen === 0 || unreadAtOpen > MAX_UNREAD_LANDING) return { kind: 'stayAtNewest' }
  if (divider) return { kind: 'land', rowId: divider.aboveId }
  return pageCoversReadPosition ? { kind: 'stayAtNewest' } : { kind: 'wait' }
}

/** The web loads by history pages: covered once the oldest loaded message is `lastReadSeq + 1` or older. */
export function coversReadPosition(oldestLoadedSeq: number | null, lastReadSeq: number, hasOlder: boolean): boolean {
  return !hasOlder || oldestLoadedSeq === null || oldestLoadedSeq <= lastReadSeq + 1
}
