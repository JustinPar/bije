import { describe, expect, it } from 'vitest'
import type { User } from '../api/types'
import { eligibleMembers, inviteGroups, isGroupPicked, toggleGroup, type GroupCandidate } from './inviteGroups'
import { BIJE_APP_USER_ID, BOT_USER_ID } from './people'

const user = (id: string, changes: Partial<User> = {}): User => ({ id, display_name: id, avatar_media_id: null, kind: 'human', ...changes })
const users: Record<string, User> = Object.fromEntries([
  user('me'), user('ana'), user('bob'), user('cyd'), user('dan'),
  user(BOT_USER_ID, { kind: 'bot', display_name: 'ia' }),
  user('agent', { kind: 'bot' }),
  user(BIJE_APP_USER_ID, { kind: 'system', display_name: 'bije_app' }),
  user('gone', { deleted: true }),
].map((u) => [u.id, u]))

const conversation = (id: string, day: number, kind: GroupCandidate['kind'] = 'group'): GroupCandidate => ({
  id, kind, title: id, avatarMediaId: null, avatarEmoji: id === 'family' ? '👨‍👩‍👧' : null, date: new Date(Date.UTC(2026, 9, day)),
})
const membersOf = (...ids: string[]) => Object.fromEntries(ids.map((id) => [id, {}]))

describe('eligibleMembers', () => {
  it('keeps people only: never me, the AIs, bije_app, a deleted or unknown account', () => {
    expect(eligibleMembers(['me', 'ana', BOT_USER_ID, 'agent', BIJE_APP_USER_ID, 'gone', 'stranger', 'bob'], users, 'me')).toEqual(['ana', 'bob'])
  })

  it('leaves out the people excluded (already answered, or invited with the origin)', () => {
    expect(eligibleMembers(['ana', 'bob', 'cyd'], users, 'me', ['bob'])).toEqual(['ana', 'cyd'])
    // Nor a person I blocked (#3).
    expect(eligibleMembers(['ana', 'bob', 'cyd'], users, 'me', [], new Set(['cyd']))).toEqual(['ana', 'bob'])
  })
})

describe('inviteGroups', () => {
  const members = {
    family: membersOf('me', 'ana', 'bob', BOT_USER_ID),
    work: membersOf('me', 'cyd'),
    direct: membersOf('me', 'dan'),
    lonely: membersOf('me', BOT_USER_ID, 'gone'),
    origin: membersOf('me', 'dan'),
  }
  const list = [conversation('work', 3), conversation('direct', 9, 'person'), conversation('family', 7), conversation('lonely', 8), conversation('origin', 6)]

  it('offers my groups most recent first, with their picture and eligible members', () => {
    expect(inviteGroups(list, members, users, 'me')).toEqual([
      { id: 'family', title: 'family', avatarMediaId: null, avatarEmoji: '👨‍👩‍👧', memberIds: ['ana', 'bob'] },
      { id: 'origin', title: 'origin', avatarMediaId: null, avatarEmoji: null, memberIds: ['dan'] },
      { id: 'work', title: 'work', avatarMediaId: null, avatarEmoji: null, memberIds: ['cyd'] },
    ])
  })

  it('leaves out the skipped ones (the Bijou’s discussion, the origin) and those left with no one to invite', () => {
    expect(inviteGroups(list, members, users, 'me', ['origin', null]).map((g) => g.id)).toEqual(['family', 'work'])
    expect(inviteGroups(list, members, users, 'me', [], ['ana', 'bob']).map((g) => g.id)).toEqual(['origin', 'work'])
    expect(inviteGroups(list, members, users, 'me', [], [], new Set(['ana', 'bob'])).map((g) => g.id)).toEqual(['origin', 'work'])
  })
})

describe('a click on a group', () => {
  it('checks its members not checked yet, keeping the others', () => {
    expect(toggleGroup(['dan', 'ana'], ['ana', 'bob'])).toEqual(['dan', 'ana', 'bob'])
  })

  it('unchecks them all when they all were', () => {
    expect(toggleGroup(['ana', 'dan', 'bob'], ['ana', 'bob'])).toEqual(['dan'])
  })

  it('shows its checkmark only when every member is checked', () => {
    expect(isGroupPicked(['ana', 'bob', 'dan'], ['ana', 'bob'])).toBe(true)
    expect(isGroupPicked(['ana'], ['ana', 'bob'])).toBe(false)
    expect(isGroupPicked([], [])).toBe(false)
  })
})
