import { describe, expect, it } from 'vitest'
import {
  handleMenuKey, initialMenuState, isMenuOpen, menuKey, move, select, selectedIndex, textChanged, triggerAnchor,
} from './suggestionMenu'

const ids = ['ia', 'Léa', 'Tom']

describe('menuKey', () => {
  it('maps the menu keys', () => {
    expect(menuKey({ key: 'ArrowDown' })).toBe('next')
    expect(menuKey({ key: 'ArrowUp' })).toBe('previous')
    expect(menuKey({ key: 'Tab' })).toBe('complete')
    expect(menuKey({ key: 'Enter' })).toBe('complete')
    expect(menuKey({ key: 'Escape' })).toBe('dismiss')
    expect(menuKey({ key: 'a' })).toBeNull()
  })

  it('leaves Shift + Entrée, modified arrows and Shift + Tab to the field', () => {
    expect(menuKey({ key: 'Enter', shiftKey: true })).toBeNull()
    expect(menuKey({ key: 'ArrowDown', shiftKey: true })).toBeNull()
    expect(menuKey({ key: 'ArrowUp', metaKey: true })).toBeNull()
    expect(menuKey({ key: 'Tab', shiftKey: true })).toBeNull()
  })

  it('leaves every key to a composition under way', () => {
    for (const key of ['Enter', 'Tab', 'ArrowDown', 'Escape']) expect(menuKey({ key, isComposing: true })).toBeNull()
  })
})

describe('triggerAnchor', () => {
  it('is where the trigger starts', () => {
    expect(triggerAnchor('Salut @Lé', 'Lé')).toBe(6)
    expect(triggerAnchor('@', '')).toBe(0)
    expect(triggerAnchor('Salut', null)).toBeNull()
  })
})

describe('selection', () => {
  it('starts on the first row, and again whenever the list changes', () => {
    expect(selectedIndex(initialMenuState, ids)).toBe(0)
    const state = select(initialMenuState, ids, 2)
    expect(selectedIndex(state, ids)).toBe(2)
    expect(selectedIndex(state, ['Léa', 'Tom'])).toBe(0)
  })

  it('moves in a loop', () => {
    let state = move(initialMenuState, ids, 1)
    expect(selectedIndex(state, ids)).toBe(1)
    state = move(move(state, ids, 1), ids, 1)
    expect(selectedIndex(state, ids)).toBe(0)
    state = move(state, ids, -1)
    expect(selectedIndex(state, ids)).toBe(2)
  })

  it('moves from the first row of a new list', () => {
    const state = select(initialMenuState, ids, 2)
    expect(selectedIndex(move(state, ['Léa', 'Tom'], 1), ['Léa', 'Tom'])).toBe(1)
  })

  it('completes with the selected row', () => {
    const state = select(initialMenuState, ids, 1)
    expect(handleMenuKey(state, 'complete', ids, 0).complete).toBe(1)
    expect(handleMenuKey(state, 'next', ids, 0)).toEqual({ state: select(state, ids, 2), complete: null })
  })
})

describe('dismissal', () => {
  it('closes the menu for this trigger only', () => {
    const { state } = handleMenuKey(initialMenuState, 'dismiss', ids, 6)
    expect(isMenuOpen(state, 6, 3)).toBe(false)
    // Typing on after the same « @ » keeps it closed.
    expect(isMenuOpen(textChanged(state, 6), 6, 3)).toBe(false)
    // Another « @ » further on opens it.
    expect(isMenuOpen(textChanged(state, 12), 12, 3)).toBe(true)
  })

  it('is forgotten once the trigger is gone, even if retyped at the same place', () => {
    const { state } = handleMenuKey(initialMenuState, 'dismiss', ids, 6)
    const gone = textChanged(state, null)
    expect(isMenuOpen(textChanged(gone, 6), 6, 3)).toBe(true)
  })

  it('needs rows and a trigger', () => {
    expect(isMenuOpen(initialMenuState, null, 3)).toBe(false)
    expect(isMenuOpen(initialMenuState, 0, 0)).toBe(false)
    expect(isMenuOpen(initialMenuState, 0, 1)).toBe(true)
  })
})
