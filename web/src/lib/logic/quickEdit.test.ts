import { describe, expect, it } from 'vitest'
import { BUILT_IN_QUICK_REACTIONS, quickEditState, quickWording } from './quick'

// Ported from QuickReactionsTests.swift (editState) and QuickReactionsView.swift (wording).
const mineHere = ['🔥', '🎉']
const group = ['👏', '🙌']
const mine = ['😍']
const builtIn = [...BUILT_IN_QUICK_REACTIONS]

describe('quickEditState', () => {
  it('my general list: only the built-in emojis are below it', () => {
    expect(quickEditState('mine', { mineInConversation: mineHere, group, mine })).toEqual({
      own: mine, shown: { emojis: mine, source: 'mine' }, fallback: { emojis: builtIn, source: 'builtIn' },
    })
    expect(quickEditState('mine', { group }).shown).toEqual({ emojis: builtIn, source: 'builtIn' })
  })
  it('my list for a conversation falls back to the group’s, then mine', () => {
    expect(quickEditState('mineIn', { mineInConversation: mineHere, group, mine })).toEqual({
      own: mineHere, shown: { emojis: mineHere, source: 'mineInConversation' }, fallback: { emojis: group, source: 'group' },
    })
    expect(quickEditState('mineIn', { mine }).own).toBeNull()
    expect(quickEditState('mineIn', { mine }).shown).toEqual({ emojis: mine, source: 'mine' })
  })
  it('the group’s list ignores my own list for the group', () => {
    expect(quickEditState('group', { mineInConversation: mineHere, mine })).toEqual({
      own: null, shown: { emojis: mine, source: 'mine' }, fallback: { emojis: mine, source: 'mine' },
    })
    expect(quickEditState('group', { group, mine }).shown).toEqual({ emojis: group, source: 'group' })
  })
})

describe('quickWording', () => {
  it('titles each level', () => {
    expect(quickWording('mine', quickEditState('mine', { mine })).title).toBe('Mes réactions rapides')
    expect(quickWording('mineIn', quickEditState('mineIn', {})).title).toBe('Mes réactions')
    expect(quickWording('group', quickEditState('group', {})).title).toBe('Réactions du groupe')
  })
  it('says which list is shown', () => {
    expect(quickWording('mine', quickEditState('mine', { mine })).header).toBe('Ma liste')
    expect(quickWording('mine', quickEditState('mine', {})).header).toBe('Emojis par défaut')
    expect(quickWording('mineIn', quickEditState('mineIn', { mineInConversation: mineHere })).header).toBe('Ma liste pour cette conversation')
    expect(quickWording('mineIn', quickEditState('mineIn', { group })).header).toBe('Aucune liste à moi ici · la liste du groupe s’applique')
    expect(quickWording('mineIn', quickEditState('mineIn', { mine })).header).toBe('Aucune liste à moi ici · ma liste générale s’applique')
    expect(quickWording('mineIn', quickEditState('mineIn', {})).header).toBe('Aucune liste à moi ici · les emojis par défaut s’appliquent')
    expect(quickWording('group', quickEditState('group', { group })).header).toBe('Liste du groupe')
    expect(quickWording('group', quickEditState('group', {})).header).toBe('Aucune liste du groupe : chacun voit la sienne')
  })
  it('names the reset after what comes back', () => {
    expect(quickWording('group', quickEditState('group', { group })).reset).toBe('Retirer la liste du groupe')
    expect(quickWording('mineIn', quickEditState('mineIn', { mineInConversation: mineHere, group })).reset).toBe('Revenir à la liste du groupe')
    expect(quickWording('mineIn', quickEditState('mineIn', { mineInConversation: mineHere, mine })).reset).toBe('Revenir à ma liste générale')
    expect(quickWording('mine', quickEditState('mine', { mine })).reset).toBe('Revenir aux emojis par défaut')
  })
  it('explains who the list is for', () => {
    expect(quickWording('mine', quickEditState('mine', {})).explanation).toContain('S’applique à toutes tes conversations')
    expect(quickWording('mineIn', quickEditState('mineIn', {})).explanation).toContain('pour toi seul')
    expect(quickWording('group', quickEditState('group', {})).explanation).toContain('Tous les membres voient ces emojis')
  })
})
