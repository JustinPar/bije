import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { AVATAR_LIMIT, chipTapRemoves, reactionCapsules, reactionChips, reactionEntries, reactionFilters } from './reactions'

// Ported from ReactionDetailsTests.swift (grouping and capsules).
const t0 = Date.UTC(2026, 0, 1)
const reaction = (user_id: string, emoji: string, seconds: number) => ({
  message_id: 'm',
  user_id,
  emoji,
  created_at: new Date(t0 + seconds * 1000).toISOString(),
})

describe('reactionChips', () => {
  it('orders by reactors then first reaction, me first', () => {
    const chips = reactionChips(
      [
        reaction('lea', '😂', 0),
        reaction('tom', '❤️', 1),
        reaction('lea', '❤️', 2),
        reaction('me', '❤️', 3),
        reaction('max', '👍', 4),
        reaction('me', '👍', 5),
      ],
      'me',
    )
    expect(chips.map((c) => c.emoji)).toEqual(['❤️', '👍', '😂'])
    expect(chips.map((c) => c.count)).toEqual([3, 2, 1])
    expect(chips.map((c) => c.includesMe)).toEqual([true, true, false])
    expect(chips[0].userIds).toEqual(['me', 'tom', 'lea'])
    expect(chips[1].userIds).toEqual(['me', 'max'])
  })

  it('keeps the earliest first reaction first on equal counts', () => {
    const chips = reactionChips([reaction('max', '👍', 4), reaction('lea', '😂', 0), reaction('tom', '🎉', 2)], 'me')
    expect(chips.map((c) => c.emoji)).toEqual(['😂', '🎉', '👍'])
  })

  it('groups nothing', () => {
    expect(reactionChips([], 'me')).toEqual([])
  })

  it('shows avatars up to three reactors', () => {
    const three = reactionChips(['a', 'b', 'c'].map((u, i) => reaction(u, '👍', i)), 'me')[0]
    expect(three.showsAvatars).toBe(true)
    const four = reactionChips(['a', 'b', 'c', 'd'].map((u, i) => reaction(u, '👍', i)), 'me')[0]
    expect(four.showsAvatars).toBe(false)
    expect(AVATAR_LIMIT).toBe(3)
  })
})

describe('reactionCapsules', () => {
  it('turns chips beyond the limit into a plus capsule', () => {
    const chips = reactionChips(['👍', '❤️', '😂', '🎉', '🙏', '🔥'].map((e, i) => reaction(`u${i}`, e, i)), 'me')
    const split = reactionCapsules(chips, 4)
    expect(split.shown.map((c) => c.emoji)).toEqual(['👍', '❤️', '😂', '🎉'])
    expect(split.hidden).toBe(2)
    const few = reactionCapsules(chips.slice(0, 4), 4)
    expect(few.shown.length).toBe(4)
    expect(few.hidden).toBe(0)
    expect(reactionCapsules(chips, 1).hidden).toBe(5)
    expect(reactionCapsules(chips, -1).hidden).toBe(6)
  })
})

describe('chipTapRemoves', () => {
  // Shared with the iPhone and Android: contract/cases/reaction_capsule_tap.json.
  const cases: {
    name: string
    message: { kind: string; status: 'sent' | 'pending' | 'failed'; deleted: boolean }
    capsule: { emoji: string; mine: boolean }
    expect: { removes: boolean } | null
  }[] = JSON.parse(readFileSync(new URL('../../../../contract/cases/reaction_capsule_tap.json', import.meta.url), 'utf8'))

  it('follows the shared cases', () => {
    expect(cases.length).toBeGreaterThan(0)
    for (const c of cases) {
      // A send not acknowledged yet is an outbox item on the web, not a message.
      const message = c.message.status === 'sent' ? { kind: c.message.kind, deleted_at: c.message.deleted ? '2026-11-05T10:00:00Z' : null } : null
      expect(chipTapRemoves(message, { includesMe: c.capsule.mine }), c.name).toEqual(c.expect ? c.expect.removes : null)
    }
  })

  it('opens the list on a system line', () => {
    expect(chipTapRemoves({ kind: 'system', deleted_at: null }, { includesMe: false })).toBeNull()
  })
})

describe('the « Réactions » list', () => {
  const reactions = [
    reaction('lea', '❤️', 0),
    reaction('tom', '👍', 1),
    reaction('me', '👍', 2),
    reaction('max', '❤️', 3),
    reaction('me', '😂', 4),
  ]

  it('has « Toutes » then one filter per emoji, in the chips’ order', () => {
    expect(reactionFilters(reactionChips(reactions, 'me'))).toEqual([
      { emoji: null, count: 5 },
      { emoji: '❤️', count: 2 },
      { emoji: '👍', count: 2 },
      { emoji: '😂', count: 1 },
    ])
  })

  it('lists mine first, then everyone by reaction time', () => {
    expect(reactionEntries(reactions, 'me', null).map((e) => `${e.userId} ${e.emoji}`)).toEqual([
      'me 👍', 'me 😂', 'lea ❤️', 'tom 👍', 'max ❤️',
    ])
    expect(reactionEntries(reactions, 'me', null).filter((e) => e.isMine).length).toBe(2)
  })

  it('keeps one emoji when filtered', () => {
    expect(reactionEntries(reactions, 'me', '❤️').map((e) => e.userId)).toEqual(['lea', 'max'])
    expect(reactionEntries(reactions, 'me', '🎉')).toEqual([])
  })
})
