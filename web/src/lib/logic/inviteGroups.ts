import type { User, Uuid } from '../api/types'

// « Conversations » in a Bijou's invitees picker (#248): one of my groups checks all its members at once. Only the
// members of the moment are invited, read from the local copy: the server only receives the people checked.

/** A conversation as the list shows it (`ui/rows.ts`): `kind` is `group` for a group. */
export interface GroupCandidate {
  id: Uuid
  kind: 'person' | 'group' | 'bot'
  title: string
  avatarMediaId: Uuid | null
  avatarEmoji: string | null
  /** Its last activity: the list's order. */
  date: Date
}

export interface InviteGroup {
  id: Uuid
  title: string
  avatarMediaId: Uuid | null
  avatarEmoji: string | null
  /** The people a click checks. */
  memberIds: Uuid[]
}

/**
 * The members of a group a click checks: people only (never an AI, bije_app nor a deleted account), never me nor
 * someone `excluded` (the picker does not offer them: they already answered, or come with the origin's members), never
 * a person I `blocked` (#3).
 */
export function eligibleMembers(memberIds: Iterable<Uuid>, users: Record<Uuid, User>, me: Uuid, excluded: Iterable<Uuid> = [], blocked: ReadonlySet<Uuid> = new Set()): Uuid[] {
  const left = new Set(excluded)
  return [...memberIds].filter((id) => {
    const u = users[id]
    return id !== me && !left.has(id) && !blocked.has(id) && u?.kind === 'human' && !u.deleted
  })
}

/**
 * The groups offered, most recent first like the list: groups only (no direct conversation), not the `skipped` ones
 * (the Bijou's own discussion, the origin conversation, which has its own switch), none with no one to invite.
 */
export function inviteGroups(
  conversations: GroupCandidate[], members: Record<Uuid, Record<Uuid, unknown>>, users: Record<Uuid, User>, me: Uuid,
  skipped: (Uuid | null | undefined)[] = [], excluded: Uuid[] = [], blocked: ReadonlySet<Uuid> = new Set(),
): InviteGroup[] {
  return conversations
    .filter((c) => c.kind === 'group' && !skipped.includes(c.id))
    .sort((a, b) => b.date.getTime() - a.date.getTime())
    .map((c) => ({ id: c.id, title: c.title, avatarMediaId: c.avatarMediaId, avatarEmoji: c.avatarEmoji, memberIds: eligibleMembers(Object.keys(members[c.id] ?? {}), users, me, excluded, blocked) }))
    .filter((g) => g.memberIds.length > 0)
}

/** Every member of the group is checked: its row shows the checkmark. */
export function isGroupPicked(selected: Uuid[], memberIds: Uuid[]): boolean {
  return memberIds.length > 0 && memberIds.every((id) => selected.includes(id))
}

/** A click on a group: checks its members not checked yet, or, when they all were, unchecks them all. */
export function toggleGroup(selected: Uuid[], memberIds: Uuid[]): Uuid[] {
  if (isGroupPicked(selected, memberIds)) return selected.filter((id) => !memberIds.includes(id))
  return [...selected, ...memberIds.filter((id) => !selected.includes(id))]
}
