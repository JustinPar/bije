// The keyboard of a menu the composer opens above itself while a « trigger » is typed at the end of the
// text: `@` for a mention (#159), and next `:` for an emoji (#160). Same rules as BijeKit's
// `SuggestionMenuState` (Presentation/SuggestionMenu.swift). Spec:
// docs/superpowers/specs/2026-10-15-composer-autocomplete-design.md, « Règles communes ».

/** What a key does while the menu is open. */
export type MenuKey = 'next' | 'previous' | 'complete' | 'dismiss'

/** The key's meaning for an open menu, null when the field keeps it (a composition, Shift + Entrée, …). */
export function menuKey(event: {
  key: string; shiftKey?: boolean; altKey?: boolean; ctrlKey?: boolean; metaKey?: boolean; isComposing?: boolean
}): MenuKey | null {
  if (event.isComposing) return null
  // The arrows and Tab with a modifier keep their meaning (select text, move the focus back, …).
  const modified = !!(event.shiftKey || event.altKey || event.ctrlKey || event.metaKey)
  switch (event.key) {
    case 'ArrowDown': return modified ? null : 'next'
    case 'ArrowUp': return modified ? null : 'previous'
    case 'Tab': return modified ? null : 'complete'
    // Shift + Entrée still breaks the line.
    case 'Enter': return event.shiftKey ? null : 'complete'
    case 'Escape': return 'dismiss'
    default: return null
  }
}

/**
 * Where the trigger being typed starts (UTF-16 offset of its `@` or `:`), null when none: the query
 * runs to the end of the text, right after its one-character trigger.
 */
export function triggerAnchor(text: string, query: string | null): number | null {
  return query === null ? null : text.length - query.length - 1
}

/**
 * The menu's state: the selected row and a dismissed trigger. Rows are named by an id each (the name,
 * the emoji): a list with other ids selects its first row again.
 */
export interface MenuState {
  /** The ids of the list the selection was made in. */
  ids: string[]
  index: number
  /** The anchor of the trigger Échap closed: the menu stays closed until another trigger. */
  dismissedAt: number | null
}

export const initialMenuState: MenuState = { ids: [], index: 0, dismissedAt: null }

const sameIds = (a: string[], b: string[]) => a.length === b.length && a.every((id, i) => id === b[i])

/** The selected row of `ids`: the first one whenever the list changed. */
export function selectedIndex(state: MenuState, ids: string[]): number {
  return sameIds(state.ids, ids) && state.index < ids.length ? state.index : 0
}

/** Whether the menu shows: rows to offer, for a trigger Échap did not close. */
export function isMenuOpen(state: MenuState, anchor: number | null, count: number): boolean {
  return anchor !== null && count > 0 && anchor !== state.dismissedAt
}

/** The text changed: a dismissal is forgotten once its trigger is gone (or another one is typed). */
export function textChanged(state: MenuState, anchor: number | null): MenuState {
  return state.dismissedAt !== null && anchor !== state.dismissedAt ? { ...state, dismissedAt: null } : state
}

/** The row under the mouse, or the one an arrow lands on. */
export function select(state: MenuState, ids: string[], index: number): MenuState {
  return { ...state, ids: [...ids], index: Math.max(0, Math.min(index, ids.length - 1)) }
}

/** Arrow down (`+1`) or up (`-1`), in a loop. */
export function move(state: MenuState, ids: string[], step: number): MenuState {
  if (ids.length === 0) return state
  const next = (selectedIndex(state, ids) + step) % ids.length
  return select(state, ids, (next + ids.length) % ids.length)
}

/**
 * A key for the open menu at `anchor`: the new state, and the row to complete with (Tab, Entrée).
 * Échap closes the menu for this trigger.
 */
export function handleMenuKey(state: MenuState, key: MenuKey, ids: string[], anchor: number):
  { state: MenuState; complete: number | null } {
  switch (key) {
    case 'next': return { state: move(state, ids, 1), complete: null }
    case 'previous': return { state: move(state, ids, -1), complete: null }
    case 'complete': return { state, complete: ids.length ? selectedIndex(state, ids) : null }
    case 'dismiss': return { state: { ...state, dismissedAt: anchor }, complete: null }
  }
}
