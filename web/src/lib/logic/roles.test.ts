import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { Conversation, Member, User } from '../api/types'
import {
  canChangeVisibility, group, isOldServer, leaveNeedsNewOwner, memberActions, newMemberRole, ownerCandidates, roleError, roleLabel, UNAVAILABLE,
} from './roles'

const conv = (extra: Partial<Conversation> = {}): Conversation => ({
  id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 3, created_at: '2026-10-14T10:00:00Z',
  owner_user_id: 'me', new_member_role: 'admin', ...extra,
})
const user = (id: string, name: string, extra: Partial<User> = {}): User => ({ id, display_name: name, avatar_media_id: null, kind: 'human', ...extra })
const member = (id: string, role: 'admin' | 'member'): Member => ({
  conversation_id: 'g', user_id: id, role, joined_at: '2026-10-14T10:00:00Z', last_read_seq: 0, muted_until: null,
})
const users = {
  me: user('me', 'Alice'), bob: user('bob', 'bob'), carol: user('carol', 'Carol'),
  ia: user('ia', 'ia', { kind: 'bot' }), gone: user('gone', 'Compte supprimé', { deleted: true }),
}
const members = {
  me: member('me', 'admin'), bob: member('bob', 'admin'), carol: member('carol', 'member'), ia: member('ia', 'member'), gone: member('gone', 'member'),
}
const row = (g: ReturnType<typeof group>, id: string) => g.members.find((r) => r.id === id)!

describe('group roles', () => {
  it('sorts the owner first, then the admins, then the members, each by name', () => {
    const g = group(conv(), members, users, 'me')
    expect(g.members.map((r) => r.id)).toEqual(['me', 'bob', 'carol', 'gone', 'ia'])
    expect(roleLabel(g, row(g, 'me'))).toBe('Propriétaire')
    expect(roleLabel(g, row(g, 'bob'))).toBe('Admin')
    expect(roleLabel(g, row(g, 'carol'))).toBeNull()
  })

  it('offers the owner every action but on themselves; an AI can only be removed', () => {
    const g = group(conv(), members, users, 'me')
    expect(memberActions(g, row(g, 'me'))).toEqual([])
    expect(memberActions(g, row(g, 'bob'))).toEqual(['removeAdmin', 'makeOwner', 'remove'])
    expect(memberActions(g, row(g, 'carol'))).toEqual(['makeAdmin', 'makeOwner', 'remove'])
    expect(memberActions(g, row(g, 'ia'))).toEqual(['remove'])
    expect(memberActions(g, row(g, 'gone'))).toEqual(['makeAdmin', 'remove'])
  })

  it('an admin manages everyone but the owner and can step down; a member manages nobody', () => {
    const asBob = group(conv(), members, users, 'bob')
    expect(memberActions(asBob, row(asBob, 'me'))).toEqual([])
    expect(memberActions(asBob, row(asBob, 'bob'))).toEqual(['stepDown'])
    expect(memberActions(asBob, row(asBob, 'carol'))).toEqual(['makeAdmin', 'remove'])
    const asCarol = group(conv(), members, users, 'carol')
    expect(asCarol.members.every((r) => memberActions(asCarol, r).length === 0)).toBe(true)
  })

  it('the owner names a person before leaving, unless alone', () => {
    const g = group(conv(), members, users, 'me')
    expect(ownerCandidates(g).map((r) => r.id)).toEqual(['bob', 'carol'])
    expect(leaveNeedsNewOwner(g)).toBe(true)
    expect(leaveNeedsNewOwner(group(conv(), members, users, 'bob'))).toBe(false)
    expect(leaveNeedsNewOwner(group(conv(), { me: members.me, ia: members.ia }, users, 'me'))).toBe(false)
  })

  it('only the owner changes the visibility', () => {
    expect(canChangeVisibility(group(conv(), members, users, 'me'))).toBe(true)
    expect(canChangeVisibility(group(conv(), members, users, 'bob')), 'an admin reads it').toBe(false)
    expect(canChangeVisibility(group(conv(), members, users, 'carol'))).toBe(false)
    expect(canChangeVisibility(group(conv({ owner_user_id: null }), members, users, 'me')), 'no owner: nobody').toBe(false)
  })

  it('an older server sends no owner nor setting: the former behaviour', () => {
    const g = group(conv({ owner_user_id: undefined, new_member_role: undefined }), members, users, 'me')
    expect(roleLabel(g, row(g, 'me'))).toBe('Admin')
    expect(memberActions(g, row(g, 'bob'))).toEqual(['removeAdmin', 'remove'])
    expect(leaveNeedsNewOwner(g)).toBe(false)
    expect(newMemberRole(g)).toBeNull()
    expect(newMemberRole(group(conv({ kind: 'direct', new_member_role: null }), members, users, 'me'))).toBeNull()
  })

  it('reads 405, and 404 without a known owner, as an older server', () => {
    expect(isOldServer(new ApiError(405, 'bad_request', ''), true)).toBe(true)
    expect(isOldServer(new ApiError(404, 'not_found', ''), false)).toBe(true)
    expect(isOldServer(new ApiError(404, 'not_found', ''), true)).toBe(false)
    expect(isOldServer(new ApiError(403, 'forbidden', ''), false)).toBe(false)
  })

  it('maps errors to French messages', () => {
    expect(roleError(new ApiError(403, 'forbidden', ''))).toBe("Tu n'as pas le droit de faire ça.")
    expect(roleError(new ApiError(403, 'not_admin', ''))).toBe('Seul un administrateur du groupe peut faire ça.')
    expect(roleError(new ApiError(404, 'not_found', ''))).toBe('Cette personne ne fait plus partie du groupe.')
    expect(roleError(new ApiError(0, 'network', ''))).toBe('Action impossible. Vérifie ta connexion internet.')
    expect(roleError(new Error(UNAVAILABLE))).toBe(UNAVAILABLE)
    expect(roleError(new Error('boom'))).toBe('Action impossible. Réessaie.')
  })
})
