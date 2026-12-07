// Direct messages, private groups and public groups, as on Slack (#15,
// docs/superpowers/specs/2026-10-14-public-groups-design.md): the list shows a lock before a private
// group, nothing before a public group or a direct message; a Bijou's discussion shows a calendar
// (docs/superpowers/specs/2026-10-20-bijoux-design.md).

import type { Visibility } from '../api/types'

export type ConversationKind = 'direct' | 'privateGroup' | 'publicGroup' | 'bijou'

/** An older server sends no visibility: private. A direct conversation is always private. */
export function visibilityOf(conversation: { kind: 'direct' | 'group'; visibility?: Visibility | null }): Visibility {
  return conversation.kind === 'group' && conversation.visibility === 'public' ? 'public' : 'private'
}

/** `bijouId`: the conversation is a Bijou's discussion (its calendar wins over the lock). */
export function conversationKind(kind: 'direct' | 'group', visibility?: Visibility | null, bijouId?: string | null): ConversationKind {
  if (kind === 'direct') return 'direct'
  if (bijouId) return 'bijou'
  return visibility === 'public' ? 'publicGroup' : 'privateGroup'
}

/** What screen readers say for the sign before the name. */
export const KIND_LABEL: Record<ConversationKind, string> = {
  direct: 'message direct',
  privateGroup: 'groupe privé',
  publicGroup: 'groupe public',
  bijou: 'discussion de Bijou',
}

/** Infos du groupe, « Visibilité ». */
export const VISIBILITY_LABEL: Record<Visibility, string> = {
  public: 'Groupe public',
  private: 'Groupe privé',
}

export const VISIBILITY_HELP: Record<Visibility, string> = {
  public: "Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique.",
  private: 'Seules les personnes que tu ajoutes peuvent y entrer.',
}

/** In the group's info, for everyone but the owner. */
export const VISIBILITY_OWNER_ONLY = 'Seul le propriétaire du groupe peut changer sa visibilité.'
