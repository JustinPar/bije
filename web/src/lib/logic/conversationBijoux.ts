// The Bijoux of a conversation in its infos (docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md): the
// Bijoux born there that I see, up to 3 rows, then « Voir les N Bijoux » opens a page with all of them.

import type { Uuid } from '../api/types'

export const CONVERSATION_BIJOUX_TEXT = { title: 'Bijoux' } as const

/** Rows shown in the section before « Voir les N Bijoux ». */
export const CONVERSATION_BIJOUX_SHOWN = 3

export const seeAllLabel = (count: number) => `Voir les ${count} Bijoux`

/**
 * The section: null (hidden) while nothing came and when the list is empty; else the first 3 in the server's order,
 * and « Voir les N Bijoux » past 3.
 */
export function bijouxSection<T>(bijoux: T[] | null): { rows: T[]; seeAll: string | null } | null {
  if (!bijoux?.length) return null
  return {
    rows: bijoux.slice(0, CONVERSATION_BIJOUX_SHOWN),
    seeAll: bijoux.length > CONVERSATION_BIJOUX_SHOWN ? seeAllLabel(bijoux.length) : null,
  }
}

/**
 * Rises when a `bijou.changed` concerns one of the Bijoux shown (the session counts them per Bijou, upward only): the
 * list reloads.
 */
export function bijouxRevision(shown: { id: Uuid }[], revisions: Record<Uuid, number>): number {
  return shown.reduce((sum, b) => sum + (revisions[b.id] ?? 0), 0)
}
