import { ApiError } from '../api/client'
import type { Conversation, Member, User, Uuid } from '../api/types'

// Owner, admins and the role of new members (docs/superpowers/specs/2026-10-14-group-owner-roles-design.md),
// the same rules as BijeKit's `ConversationDetails`.

export type Role = 'admin' | 'member'

/** What I can do on a member from the group's infos, in menu order. */
export type MemberAction = 'makeAdmin' | 'removeAdmin' | 'makeOwner' | 'remove' | 'stepDown'

export const ACTION_TITLES: Record<MemberAction, string> = {
  makeAdmin: 'Nommer admin',
  removeAdmin: "Retirer le rôle d'admin",
  makeOwner: 'Nommer propriétaire',
  remove: 'Retirer du groupe',
  stepDown: 'Ne plus être admin',
}

export const ROLE_TITLES: Record<Role, string> = { admin: 'Admin', member: 'Membre' }

export const UNAVAILABLE = 'Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.'

export interface MemberRow {
  id: Uuid
  name: string
  member: Member
  user: User | undefined
}

/** An AI or a deleted account never becomes admin nor owner. */
export function isPerson(row: MemberRow): boolean {
  return row.user !== undefined && row.user.kind === 'human' && !row.user.deleted
}

export interface Group {
  conversation: Conversation
  /** The owner first, then the admins, then the members, each by name. */
  members: MemberRow[]
  me: Uuid
}

export function group(conversation: Conversation, members: Record<Uuid, Member>, users: Record<Uuid, User>, me: Uuid): Group {
  const owner = conversation.owner_user_id ?? null
  const rank = (row: MemberRow) => (row.id === owner ? 0 : row.member.role === 'admin' ? 1 : 2)
  const rows = Object.values(members).map((member) => {
    const user = users[member.user_id]
    return { id: member.user_id, name: user?.display_name ?? '?', member, user }
  })
  rows.sort((a, b) => rank(a) - rank(b) || a.name.toLowerCase().localeCompare(b.name.toLowerCase(), 'fr'))
  return { conversation, members: rows, me }
}

/** null from an older server: no « Propriétaire », no transfer, leaving as before. */
export function isOwner(g: Group, userId: Uuid): boolean {
  return (g.conversation.owner_user_id ?? null) === userId
}

/** Public or private (#15): the owner only (server rule of `PATCH /conversations/{id}`); the admins read it. */
export function canChangeVisibility(g: Group): boolean {
  return g.conversation.kind === 'group' && isOwner(g, g.me)
}

export function amAdmin(g: Group): boolean {
  return g.members.find((row) => row.id === g.me)?.member.role === 'admin'
}

/** « Propriétaire », « Admin » or nothing. */
export function roleLabel(g: Group, row: MemberRow): string | null {
  if (isOwner(g, row.id)) return 'Propriétaire'
  return row.member.role === 'admin' ? 'Admin' : null
}

/** Admins only; nothing on the owner; on my own row, only giving the role up; an AI can only be removed. */
export function memberActions(g: Group, row: MemberRow): MemberAction[] {
  if (g.conversation.kind !== 'group' || !amAdmin(g) || isOwner(g, row.id)) return []
  if (row.id === g.me) return ['stepDown']
  if (row.user?.kind === 'bot') return ['remove']
  const actions: MemberAction[] = [row.member.role === 'admin' ? 'removeAdmin' : 'makeAdmin']
  if (isOwner(g, g.me) && isPerson(row)) actions.push('makeOwner')
  actions.push('remove')
  return actions
}

/** The other people of the group, who can become owner. */
export function ownerCandidates(g: Group): MemberRow[] {
  return g.members.filter((row) => row.id !== g.me && isPerson(row))
}

/** The server refuses the owner's departure while someone else remains: « Quitter le groupe » first asks who. */
export function leaveNeedsNewOwner(g: Group): boolean {
  return isOwner(g, g.me) && ownerCandidates(g).length > 0
}

/** null hides the setting (direct conversation, older server). */
export function newMemberRole(g: Group): Role | null {
  return g.conversation.kind === 'group' ? (g.conversation.new_member_role ?? null) : null
}

/**
 * An older server has no role routes: PATCH on a member answers 405 (only DELETE exists there), PUT on the
 * owner 404. A newer server also answers 404 for someone who already left, but it sends the owner.
 */
export function isOldServer(e: unknown, ownerKnown: boolean): boolean {
  return e instanceof ApiError && (e.status === 405 || (e.status === 404 && !ownerKnown))
}

/** French message for a failed role change, transfer, removal or departure. */
export function roleError(e: unknown): string {
  if (e instanceof ApiError) {
    if (e.status === 0) return 'Action impossible. Vérifie ta connexion internet.'
    if (e.code === 'not_admin') return 'Seul un administrateur du groupe peut faire ça.'
    if (e.code === 'forbidden') return "Tu n'as pas le droit de faire ça."
    if (e.code === 'not_member') return 'Tu ne fais plus partie de ce groupe.'
    if (e.code === 'not_found') return 'Cette personne ne fait plus partie du groupe.'
    return 'Action impossible. Réessaie.'
  }
  if (e instanceof Error && e.message === UNAVAILABLE) return e.message
  return 'Action impossible. Réessaie.'
}
