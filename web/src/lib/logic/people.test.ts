import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { BOT_USER_ID, authorColor, authorColorIndex, AUTHOR_COLORS, conversationTitle, initials, isSelfConversation, isSystem, SELF_SUBTITLE, SELF_TITLE } from './people'

describe('isSystem', () => {
  it('recognises the system account bije_app by its kind, not its id (#213)', () => {
    expect(isSystem({ kind: 'system' })).toBe(true)
    expect(isSystem({ kind: 'bot' })).toBe(false)
    expect(isSystem({ kind: 'human' })).toBe(false)
    expect(isSystem(undefined)).toBe(false)
  })
})

describe('conversationTitle', () => {
  it('names groups and directs like Queries.titleAndAvatar', () => {
    expect(conversationTitle({ kind: 'group', title: 'Famille' }, ['Tom'])).toBe('Famille')
    expect(conversationTitle({ kind: 'group', title: null }, ['Tom'])).toBe('Groupe')
    expect(conversationTitle({ kind: 'direct', title: null }, ['Tom'])).toBe('Tom')
    expect(conversationTitle({ kind: 'direct', title: null }, ['ia'])).toBe('ia')
    expect(conversationTitle({ kind: 'direct', title: null }, [])).toBe('Conversation')
  })
})

describe('isSelfConversation', () => {
  // Shared with the other clients: contract/cases/self_conversation.json.
  const file: { me: string; title: string; new_conversation_subtitle: string; is_self: { kind: 'direct' | 'group'; members: string[]; is_self: boolean }[] } =
    JSON.parse(readFileSync(new URL('../../../../contract/cases/self_conversation.json', import.meta.url), 'utf8'))
  it.each(file.is_self.map((c) => [`${c.kind} ${c.members.length}`, c] as const))('%s', (_, c) => {
    expect(isSelfConversation(c.kind, c.members, file.me)).toBe(c.is_self)
  })
  it('uses the shared title and subtitle', () => {
    expect(SELF_TITLE).toBe(file.title)
    expect(SELF_SUBTITLE).toBe(file.new_conversation_subtitle)
  })
})

describe('initials', () => {
  it('takes the first letter of the first two words', () => {
    expect(initials('Léa Martin Dupont')).toBe('LM')
    expect(initials('tom')).toBe('T')
    expect(initials('  marie   claire ')).toBe('MC')
    expect(initials('')).toBe('?')
    expect(initials('   ')).toBe('?')
    expect(initials('👍 ok')).toBe('👍O')
  })
})

// Ported from AuthorColorTests.swift.
describe('authorColor', () => {
  it('is stable and pinned', () => {
    expect(authorColorIndex(BOT_USER_ID)).toBe(2)
    expect(authorColorIndex('tom')).toBe(3)
    expect(authorColorIndex('lea')).toBe(1)
    expect(authorColorIndex('me')).toBe(7)
    expect(authorColorIndex('TOM')).toBe(authorColorIndex('tom'))
    expect(authorColor('tom')).toEqual({ light: '#00796B', dark: '#4DB6AC' })
  })
  it('spreads ids over the whole palette', () => {
    const hex = (n: number, w: number) => n.toString(16).padStart(w, '0')
    const ids = Array.from({ length: 50 }, (_, i) => `${hex(i, 8)}-0000-4000-8000-${hex(i * 7919, 12)}`)
    expect(new Set(ids.map(authorColorIndex)).size).toBe(AUTHOR_COLORS.length)
  })
})
