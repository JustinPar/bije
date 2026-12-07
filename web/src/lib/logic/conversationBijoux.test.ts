import { describe, expect, it } from 'vitest'
import { CONVERSATION_BIJOUX_TEXT, bijouxRevision, bijouxSection, seeAllLabel } from './conversationBijoux'

// The Bijoux of a conversation in its infos (docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md).
const bijoux = (n: number) => Array.from({ length: n }, (_, i) => ({ id: `b${i}` }))

describe('the « Bijoux » section of the infos', () => {
  it('is hidden while nothing came, and when the list is empty', () => {
    expect(bijouxSection(null)).toBeNull()
    expect(bijouxSection([])).toBeNull()
  })

  it('shows up to 3 rows in the server’s order, without « Voir les N Bijoux »', () => {
    expect(bijouxSection(bijoux(1))).toEqual({ rows: bijoux(1), seeAll: null })
    expect(bijouxSection(bijoux(3))).toEqual({ rows: bijoux(3), seeAll: null })
  })

  it('past 3, the first 3 then « Voir les N Bijoux »', () => {
    const section = bijouxSection(bijoux(7))!
    expect(section.rows.map((b) => b.id)).toEqual(['b0', 'b1', 'b2'])
    expect(section.seeAll).toBe('Voir les 7 Bijoux')
    expect(bijouxSection(bijoux(4))!.seeAll).toBe('Voir les 4 Bijoux')
  })

  it('its texts', () => {
    expect(CONVERSATION_BIJOUX_TEXT.title).toBe('Bijoux')
    expect(seeAllLabel(12)).toBe('Voir les 12 Bijoux')
  })

  it('reloads when a Bijou shown changes, not another one', () => {
    const shown = bijoux(2)
    expect(bijouxRevision(shown, {})).toBe(0)
    const before = bijouxRevision(shown, { b1: 1, other: 4 })
    expect(bijouxRevision(shown, { b1: 1, other: 5 })).toBe(before)
    expect(bijouxRevision(shown, { b1: 2, other: 5 })).not.toBe(before)
    expect(bijouxRevision(shown, { b0: 1, b1: 2, other: 5 })).not.toBe(bijouxRevision(shown, { b1: 2, other: 5 }))
  })
})
