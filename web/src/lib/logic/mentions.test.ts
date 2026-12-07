// Port of ios/BijeKit/Tests/BijeKitTests/MentionsTests.swift.
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { completeMention, mentionedUserIds, mentionBotNames, mentionCandidates, mentionQuery, mentionMenu, mentionRanges, mentionRowId, mentionRows, mentionSuggestions } from './mentions'

const names = ['Léa', 'Marie', 'Marie Claire', 'Tom', 'ia']
const mentioned = (text: string) => mentionRanges(text, names).map((r) => text.slice(r.start, r.end))

describe('Mentions', () => {
  // Same cases as the server's `mentions::tests`.
  it('finds mentions with the server rules', () => {
    expect(mentioned('@Léa tu viens ?')).toEqual(['@Léa'])
    expect(mentioned('salut @léa et @TOM!')).toEqual(['@léa', '@TOM'])
    expect(mentioned('demande à @ia.')).toEqual(['@ia'])
    expect(mentioned('(@Tom)')).toEqual(['@Tom'])
    expect(mentioned('@Marie Claire et @Marie'), 'the longest name wins').toEqual(['@Marie Claire', '@Marie'])
    expect(mentioned('@Marie Clairement')).toEqual(['@Marie'])
    expect(mentioned('écris à bob@tom.fr')).toEqual([])
    expect(mentioned('@Tommy')).toEqual([])
    expect(mentioned('@ian')).toEqual([])
  })

  it('ranges are UTF-16 offsets including the @', () => {
    expect(mentionRanges('👍 @Léa', names)).toEqual([{ start: 3, end: 7 }])
  })
})

describe('MentionComposer', () => {
  it('query', () => {
    expect(mentionQuery('Salut @')).toBe('')
    expect(mentionQuery('Salut @Ma')).toBe('Ma')
    expect(mentionQuery('@Marie Cl')).toBe('Marie Cl')
    expect(mentionQuery('Salut')).toBeNull()
    expect(mentionQuery('mail bob@tom'), 'inside a word').toBeNull()
    expect(mentionQuery('@Léa\nça va')).toBeNull()
  })

  it('suggestions ignore case and accents', () => {
    expect(mentionSuggestions('', names)).toEqual(['ia', 'Léa', 'Marie', 'Marie Claire', 'Tom'])
    expect(mentionSuggestions('lea', names)).toEqual(['Léa'])
    expect(mentionSuggestions('cla', names), 'a later word matches too').toEqual(['Marie Claire'])
    expect(mentionSuggestions('Marie C', names)).toEqual(['Marie Claire'])
    expect(mentionSuggestions('Léa ', names), 'a completed mention closes the list').toEqual([])
  })

  // « ia » leads the list whenever it matches, and every match is listed (no cap: the list scrolls).
  it('bot comes first when it matches', () => {
    const crowd = ['Alice', 'Bob', 'Chloé', 'Damien', 'Eva', 'Inès', 'ia', 'Zoé']
    expect(mentionSuggestions('', crowd)).toEqual(['ia', 'Alice', 'Bob', 'Chloé', 'Damien', 'Eva', 'Inès', 'Zoé'])
    expect(mentionSuggestions('i', crowd)).toEqual(['ia', 'Inès'])
    expect(mentionSuggestions('I', ['Inès', 'ia'])).toEqual(['ia', 'Inès'])
    expect(mentionSuggestions('e', crowd), 'no « ia » when it does not match').toEqual(['Eva'])
  })

  // The AI personas come right after « ia », before people (spec 2026-10-12-ai-personas-design.md).
  it('personas follow ia, before people', () => {
    const crowd = ['Alice', 'iavener', 'ia', 'Inès', 'iada']
    const bots = ['ia', 'iavener', 'iada']
    expect(mentionSuggestions('', crowd, bots)).toEqual(['ia', 'iada', 'iavener', 'Alice', 'Inès'])
    expect(mentionSuggestions('iav', crowd, bots)).toEqual(['iavener'])
    expect(mentionSuggestions('i', ['Inès', 'iada'], ['iada'])).toEqual(['iada', 'Inès'])
    expect(mentioned('@iavener salut')).toEqual([])
    expect(mentionRanges('@iavener et @ia-vener', [...names, 'iavener']).length).toBe(2)
  })

  // #261: the nickname is searched and sorts the row, the real name is what the list writes.
  it('finds people by nickname too', () => {
    const nicknames = { Rob: 'Le Baron', Tom: 'Albert' }
    expect(mentionSuggestions('bar', ['Rob', 'Tom'], [], nicknames)).toEqual(['Rob'])
    expect(mentionSuggestions('ro', ['Rob', 'Tom'], [], nicknames)).toEqual(['Rob'])
    expect(mentionSuggestions('', ['Rob', 'Tom'], [], nicknames), 'sorted by the name shown').toEqual(['Tom', 'Rob'])
    expect(mentionMenu('le b', ['Rob', 'Tom'], [], nicknames)).toEqual({ rows: ['Rob'], folded: [] })
  })

  it('completion replaces the query', () => {
    expect(completeMention('Salut @ma', 'Marie Claire')).toBe('Salut @Marie Claire ')
    expect(completeMention('Salut', 'Tom')).toBe('Salut')
  })
})

describe('mentionMenu', () => {
  const names = ['Zoé', 'venAIr', 'Alice', 'ia', 'ratafarAI']
  const bots = ['venAIr', 'ratafarAI']

  it('puts people first and folds the AI personas when nothing is typed', () => {
    expect(mentionMenu('', names, bots)).toEqual({ rows: ['Alice', 'Zoé'], folded: ['ia', 'ratafarAI', 'venAIr'] })
  })

  it('lists every match flat once a letter is typed', () => {
    expect(mentionMenu('ven', names, bots)).toEqual({ rows: ['venAIr'], folded: [] })
    expect(mentionMenu('a', names, bots)).toEqual({ rows: ['Alice'], folded: [] })
  })

  it('folds nothing in a group without AI', () => {
    expect(mentionMenu('', ['Bob', 'Alice'])).toEqual({ rows: ['Alice', 'Bob'], folded: [] })
  })
})

describe('mentionRows', () => {
  const menu = { rows: ['Alice', 'Zoé'], folded: ['ia', 'venAIr'] }

  it('shows the « IA (n) » row after people, the personas only once unfolded', () => {
    expect(mentionRows(menu, false).map(mentionRowId)).toEqual(['@Alice', '@Zoé', 'ia-fold'])
    expect(mentionRows(menu, true)).toEqual([
      { kind: 'name', name: 'Alice', ai: false },
      { kind: 'name', name: 'Zoé', ai: false },
      { kind: 'fold', count: 2, unfolded: true },
      { kind: 'name', name: 'ia', ai: true },
      { kind: 'name', name: 'venAIr', ai: true },
    ])
  })

  it('has no fold row when nothing is folded', () => {
    expect(mentionRows({ rows: ['venAIr'], folded: [] }, false).map(mentionRowId)).toEqual(['@venAIr'])
  })

  it('never gives a name the fold row\'s id', () => {
    expect(mentionRows({ rows: ['ia-fold'], folded: ['ia'] }, true).map(mentionRowId)).toEqual(['@ia-fold', 'ia-fold', '@ia'])
  })
})

describe('mentionCandidates', () => {
  it('never offers a deleted account', () => {
    const users = [
      { display_name: 'Léa', deleted: false },
      { display_name: 'Compte supprimé', deleted: true },
      { display_name: 'Tom' },
    ]
    expect(mentionCandidates(users)).toEqual(['Léa', 'Tom'])
    expect(mentionSuggestions('', mentionCandidates(users))).toEqual(['Léa', 'Tom'])
  })

  it('never offers the system account bije_app (#213)', () => {
    const users = [{ display_name: 'Léa', kind: 'human' }, { display_name: 'bije_app', kind: 'system' }]
    expect(mentionCandidates(users)).toEqual(['Léa'])
    expect(mentionBotNames(users)).toEqual([])
  })

  it('lists the AI personas by account kind', () => {
    const users = [
      { display_name: 'Léa', kind: 'human' },
      { display_name: 'ia', kind: 'bot' },
      { display_name: 'iada', kind: 'bot' },
    ]
    expect(mentionBotNames(users)).toEqual(['ia', 'iada'])
  })
})

// Shared with the server and the other clients: contract/cases/nicknames.json (#261).
describe('mentions with nicknames', () => {
  const cases: {
    mentions: { name: string; text: string; mentioned: string[] }[]
    mentions_members: { user_id: string; display_name: string; nickname: string | null }[]
  } = JSON.parse(readFileSync(new URL('../../../../contract/cases/nicknames.json', import.meta.url), 'utf8'))
  for (const c of cases.mentions) {
    it(c.name, () => {
      expect(mentionedUserIds(c.text, cases.mentions_members)).toEqual(c.mentioned)
    })
  }
})
