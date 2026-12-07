import { describe, expect, it } from 'vitest'
import { addingQuickReaction, BUILT_IN_QUICK_REACTIONS, isEmoji, MAX_QUICK_REACTIONS, resolveQuickReactions, sanitizedQuickReactions } from './quick'

// Ported from QuickReactionsTests.swift (resolution).
const mineHere = ['🔥', '🎉']
const group = ['👏', '🙌']
const mine = ['😍']

describe('resolveQuickReactions', () => {
  it('lets the most specific level win', () => {
    expect(resolveQuickReactions({ mineInConversation: mineHere, group, mine })).toEqual(mineHere)
    expect(resolveQuickReactions({ group, mine })).toEqual(group)
    expect(resolveQuickReactions({ mine })).toEqual(mine)
    expect(resolveQuickReactions({})).toEqual(BUILT_IN_QUICK_REACTIONS)
  })
  it('treats an empty list as absent', () => {
    expect(resolveQuickReactions({ mineInConversation: [], group: [], mine })).toEqual(mine)
    expect(resolveQuickReactions({ mine: [] })).toEqual(BUILT_IN_QUICK_REACTIONS)
    expect(resolveQuickReactions({ mineInConversation: null, group: null, mine: null })).toEqual(BUILT_IN_QUICK_REACTIONS)
  })
  it('keeps the built-in list the menu always had', () => {
    expect(BUILT_IN_QUICK_REACTIONS).toEqual(['👍', '❤️', '😂', '😮', '😢', '🙏'])
    expect(BUILT_IN_QUICK_REACTIONS.length).toBeLessThanOrEqual(MAX_QUICK_REACTIONS)
    expect(MAX_QUICK_REACTIONS).toBe(8)
  })
})

describe('editing quick reactions', () => {
  it('recognizes one emoji', () => {
    for (const e of ['👍', '❤️', '👍🏽', '👨‍👩‍👧', '🇫🇷', '1️⃣']) expect(isEmoji(e)).toBe(true)
    for (const e of ['a', '1', '#', '©', '👍👍', '', ' ']) expect(isEmoji(e)).toBe(false)
  })
  it('sanitizes a list before sending', () => {
    expect(sanitizedQuickReactions(['👍', 'a', '👍', '🔥'])).toEqual(['👍', '🔥'])
    expect(sanitizedQuickReactions(['😀', '😃', '😄', '😁', '😆', '😅', '🤣', '😂', '🙂'])).toHaveLength(MAX_QUICK_REACTIONS)
  })
  it('adds at the end, never twice, never past the limit', () => {
    expect(addingQuickReaction('🔥', ['👍'])).toEqual(['👍', '🔥'])
    expect(addingQuickReaction('👍', ['👍'])).toEqual(['👍'])
    const full = ['😀', '😃', '😄', '😁', '😆', '😅', '🤣', '😂']
    expect(addingQuickReaction('🙂', full)).toBe(full)
  })
})
