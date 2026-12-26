// Blocking a person (#3, docs/superpowers/specs/2026-12-26-report-block-design.md): who can be blocked, what the
// app hides of the people I blocked (their group messages behind a grey line, their reactions, their names in the
// lists of people and in the mentions), and the composer of a direct conversation where nobody can write.

import { ApiError } from '../api/client'
import type { Conversation, Message, User, Uuid } from '../api/types'

export const BLOCK_TEXT = {
  hiddenMessage: "Message d'une personne bloquée",
  cannotWrite: 'Tu ne peux pas écrire dans cette conversation.',
  unblock: 'Débloquer',
  blockedPeople: 'Personnes bloquées',
  noneBlocked: "Tu n'as bloqué personne.",
  blockedHint: "Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe, et ses messages de groupe sont masqués. Elle n'est pas prévenue.",
  unknownPerson: 'Personne inconnue',
} as const

export const blockLabel = (name: string) => `Bloquer ${name}`
export const unblockLabel = (name: string) => `Débloquer ${name}`
/** Blocking from the menu of a message or the infos is confirmed first (not unblocking, nor « Bloquer aussi »). */
export function blockConfirmation(name: string) {
  return { title: `Bloquer ${name} ?`, message: BLOCK_TEXT.blockedHint, confirm: 'Bloquer', cancel: 'Annuler' } as const
}
/** In place of the composer, for the one who blocked, next to « Débloquer » (the iPhone and Android say the same). */
export const youBlocked = (name: string) => `Tu as bloqué ${name}.`

/** The people I blocked, from my settings; none before they load or from a server older than blocking. */
export function blockedIds(settings: { blocked_user_ids?: Uuid[] } | null): ReadonlySet<Uuid> {
  return new Set(settings?.blocked_user_ids ?? [])
}

/** A person who is not me: never the AI, its personas, bije_app or a deleted account. */
export function canBlock(user: User | undefined, me: Uuid): boolean {
  return !!user && user.id !== me && user.kind === 'human' && !user.deleted
}

/** In a group, a message of a person I blocked is a grey line, until shown once (`revealed`). */
export function hidesMessage(message: Message, blocked: ReadonlySet<Uuid>, isGroup: boolean, revealed: ReadonlySet<Uuid>): boolean {
  return isGroup && message.kind !== 'system' && !message.deleted_at && blocked.has(message.author_id) && !revealed.has(message.id)
}

/** The reactions, without those of the people I blocked (the same array when I blocked nobody). */
export function visibleReactions<T extends { user_id: Uuid }>(reactions: T[], blocked: ReadonlySet<Uuid>): T[] {
  return blocked.size === 0 ? reactions : reactions.filter((r) => !blocked.has(r.user_id))
}

export function withoutBlocked<T extends { id: Uuid }>(users: T[], blocked: ReadonlySet<Uuid>): T[] {
  return blocked.size === 0 ? users : users.filter((u) => !blocked.has(u.id))
}

export type ComposerBlock = { kind: 'open' } | { kind: 'iBlocked'; userId: Uuid; text: string } | { kind: 'cannotWrite'; text: string }

/**
 * The composer of a conversation. In a direct one with someone I blocked: `iBlocked`, the composer gives way to
 * « Tu as bloqué … » and « Débloquer ». After a send or a reaction refused `blocked` without a block of mine (they
 * blocked me): `cannotWrite`, « Tu ne peux pas écrire dans cette conversation. » as a notice above a composer that
 * stays shown and usable; the app cannot know when they unblock, so `refused` is forgotten at the next send that
 * goes through and whenever my settings change.
 */
export function composerBlock(kind: Conversation['kind'], other: User | undefined, blocked: ReadonlySet<Uuid>, refused: boolean): ComposerBlock {
  if (kind === 'direct' && other && blocked.has(other.id)) return { kind: 'iBlocked', userId: other.id, text: youBlocked(other.display_name) }
  return refused ? { kind: 'cannotWrite', text: BLOCK_TEXT.cannotWrite } : { kind: 'open' }
}

/** A send or a reaction the server refused because one of us blocked the other. */
export function sendRefusedByBlock(error: unknown): boolean {
  return error instanceof ApiError && error.status === 403 && error.code === 'blocked'
}

export function blockError(error: unknown, block: boolean): string {
  const what = block ? 'Blocage impossible' : 'Déblocage impossible'
  if (error instanceof ApiError) {
    if (error.status === 0) return `${what}. Vérifie ta connexion internet.`
    if (block && error.status === 400) return 'Cette personne ne peut pas être bloquée.'
  }
  return `${what}. Réessaie.`
}
