// @vitest-environment jsdom
import { afterEach, describe, expect, it } from 'vitest'
import { cleanup, render, screen } from '@testing-library/svelte'
import Main from './Main.svelte'
import type { Session } from '../lib/session.svelte'
import type { User } from '../lib/api/types'
import { emptyData } from '../lib/sync/data'

// « Conditions d'utilisation » (#3): until accepted, everything behind the sheet is inert (no Tab, no focus from code).

const ME: User = { id: 'me', display_name: 'Moi', avatar_media_id: null, kind: 'human' }

function setup(termsAccepted: boolean) {
  const data = $state(emptyData())
  data.users = { me: ME }
  const base = {
    me: ME, data, settings: { terms_accepted: termsAccepted, blocked_user_ids: [] }, blocked: new Set(), writeRefused: {}, outbox: [],
    online: {}, typing: {}, quick: null, connected: true, ready: true, bijouBadge: 0, hasNewPublicGroups: false, api: {}, serverInfo: null,
  }
  const session = new Proxy(base, { get: (target, key) => (key in target ? target[key as keyof typeof target] : () => undefined) }) as unknown as Session
  render(Main, { props: { session, onSignOut: () => {}, onAccountDeleted: () => {} } })
}

afterEach(() => cleanup())

describe('the terms of use sheet (#3)', () => {
  it('makes the rest of the page inert until accepted', () => {
    setup(false)
    const behind = screen.getByTestId('behind-terms')
    // Svelte sets the property (the browser reflects it as the attribute; jsdom does not).
    expect(behind.inert).toBe(true)
    expect(behind.contains(screen.getByTestId('terms-sheet'))).toBe(false)
    expect(document.activeElement).toBe(screen.getByTestId('terms-accept'))
  })

  it('shows the welcome, the three rules, the link and the button', () => {
    setup(false)
    expect(screen.getByRole('heading', { level: 2, name: 'Bienvenue sur Bije' })).toBeTruthy()
    expect(screen.getAllByRole('heading', { level: 3 }).map((h) => h.textContent)).toEqual(['Respecte les autres', "Rien d'illégal ni de choquant", 'Signale, bloque'])
    expect(screen.getByRole('link', { name: "Lire les conditions d'utilisation" }).getAttribute('href')).toBe('/conditions.html')
    expect(screen.getByTestId('terms-accept').textContent).toBe("J'accepte et je continue")
    // The icons are decorative.
    for (const svg of screen.getByTestId('terms-sheet').querySelectorAll('svg')) expect(svg.getAttribute('aria-hidden')).toBe('true')
  })

  it('nothing inert once accepted', () => {
    setup(true)
    expect(screen.getByTestId('behind-terms').inert).toBe(false)
    expect(screen.queryByTestId('terms-sheet')).toBeNull()
  })
})
