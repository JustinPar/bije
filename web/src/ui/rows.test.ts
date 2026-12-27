import { describe, expect, it } from 'vitest'
import type { Conversation, User } from '../lib/api/types'
import type { Data } from '../lib/sync/data'
import { avatarOf, isSelf, searchContext, titleOf } from './rows'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: 'my-photo', kind: 'human' }
const TOM: User = { id: 'tom', display_name: 'Tom', avatar_media_id: 'tom-photo', kind: 'human' }
const conversation = (id: string, kind: 'direct' | 'group' = 'direct', picture: Partial<Conversation> = {}) =>
  ({ id, kind, title: null, avatar_media_id: null, ...picture }) as unknown as Conversation
const data = {
  users: { me: ME, tom: TOM },
  members: { self: { me: { user_id: 'me' } }, withTom: { me: { user_id: 'me' }, tom: { user_id: 'tom' } }, alone: { me: { user_id: 'me' } } },
} as unknown as Data

describe('« Toi », the conversation with oneself', () => {
  it('is titled « Toi » with my own photo', () => {
    expect(isSelf(data, conversation('self'), 'me')).toBe(true)
    expect(titleOf(data, conversation('self'), 'me')).toBe('Toi')
    expect(avatarOf(data, conversation('self'), 'me')).toEqual({ kind: 'person', mediaId: 'my-photo', emoji: null })
  })

  it('leaves the other conversations alone', () => {
    expect(titleOf(data, conversation('withTom'), 'me')).toBe('Tom')
    expect(avatarOf(data, conversation('withTom'), 'me')).toEqual({ kind: 'person', mediaId: 'tom-photo', emoji: null })
    expect(isSelf(data, conversation('alone', 'group'), 'me')).toBe(false)
    expect(titleOf(data, conversation('alone', 'group'), 'me')).toBe('Groupe')
  })
})

describe('a group’s picture (« Group emoji »)', () => {
  it('is its photo, else its emoji, else the default symbol', () => {
    expect(avatarOf(data, conversation('alone', 'group', { avatar_media_id: 'g1' }), 'me')).toEqual({ kind: 'group', mediaId: 'g1', emoji: null })
    expect(avatarOf(data, conversation('alone', 'group', { avatar_emoji: '🏡' }), 'me')).toEqual({ kind: 'group', mediaId: null, emoji: '🏡' })
    expect(avatarOf(data, conversation('alone', 'group'), 'me')).toEqual({ kind: 'group', mediaId: null, emoji: null })
  })
})

describe('searchContext and blocking (#3)', () => {
  it('leaves the people I blocked out of the people and of the groups’ member names', () => {
    const ann: User = { id: 'ann', display_name: 'Ann', avatar_media_id: null, kind: 'human' }
    const withGroup = {
      users: { me: ME, tom: TOM, ann },
      conversations: { g: { id: 'g', kind: 'group' } },
      members: { g: { me: { user_id: 'me' }, tom: { user_id: 'tom' }, ann: { user_id: 'ann' } } },
    } as unknown as Data
    const context = searchContext(withGroup, 'me', new Set(['ann']))
    expect(context.directory.map((u) => u.id)).toEqual(['tom'])
    expect(context.memberNames.g).toEqual(['Tom'])
    expect(searchContext(withGroup, 'me').directory.map((u) => u.id)).toEqual(['tom', 'ann'])
  })
})
