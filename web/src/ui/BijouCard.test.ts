// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import BijouCard from './BijouCard.svelte'
import type { Session } from '../lib/session.svelte'
import type { Bijou, BijouCard as Card, Message, User } from '../lib/api/types'

afterEach(cleanup)

const fixtures = join(dirname(fileURLToPath(import.meta.url)), '../../../contract/fixtures')
const fixture = (name: string) => JSON.parse(readFileSync(join(fixtures, `${name}.json`), 'utf8'))
const person = (id: string, display_name: string): User => ({ id, display_name, avatar_media_id: null, kind: 'human' })
const users: Record<string, User> = {
  tony: person('tony', 'Tony'), justin: person('justin', 'Justin'), gabou: person('gabou', 'Gabou'), me: person('me', 'Léa'),
}
const future = `${new Date().getFullYear() + 1}-11-14T18:00:00Z`

function setup(card: Partial<Card>, bijou: Partial<Bijou> | null = {}) {
  const message: Message = { ...fixture('bijou_message'), author_id: 'tony' }
  const full: Card = { ...message.bijou!, starts_at: future, ends_at: null, ...card }
  const loaded: Bijou | null = bijou && { ...fixture('bijou'), id: full.id, owner_id: 'tony', organizer_ids: ['tony'], starts_at: future, ends_at: null, my_status: 'invited', ...bijou }
  const session = {
    me: users.me,
    data: { users, bijoux: loaded ? { [full.id]: loaded } : {} },
    ensureBijou: vi.fn(),
    respondBijou: vi.fn(async () => {}),
  } as unknown as Session
  render(BijouCard, { props: { message, card: full, session, mine: false } })
  return session
}

describe('BijouCard', () => {
  it('a visible card: the header, the line, the faces, « Participer », no « Ouvrir » button', () => {
    setup({ counts: { going: 8, maybe: 0, invited: 2 }, going_preview: ['justin', 'gabou'], my_status: 'invited' })
    expect(screen.getByText('💎 Tony a créé un Bijou')).toBeTruthy()
    expect(screen.getByText('Les 30 ans de Rob')).toBeTruthy()
    expect(screen.getByText(/· Le Perchoir$/)).toBeTruthy()
    expect(screen.getByText('Justin, Gabou et 6 autres participent')).toBeTruthy()
    expect(screen.getByTestId('bijou-response').textContent).toContain('Participer')
    expect(screen.queryByText('Ouvrir')).toBeNull()
    expect(screen.getByTestId('bijou-card-open')).toBeTruthy()
  })

  it('a double-click opens the Bijou; a hidden card does not open', async () => {
    setup({ my_status: 'invited' })
    await fireEvent.dblClick(screen.getByTestId('bijou-card'))
    expect(location.hash + location.pathname).toContain('/b/b0000000-0000-4000-8000-000000000001')
  })

  it('past three people, the first two names then « N autres »', () => {
    setup({ counts: { going: 8, maybe: 0, invited: 0 }, going_preview: ['justin', 'gabou', 'tony'], my_status: 'going' })
    expect(screen.getByText('Justin, Gabou et 6 autres participent')).toBeTruthy()
  })

  it('« Participer » keeps a real « Autres réponses » target beside it', () => {
    setup({ my_status: 'invited' })
    const more = screen.getByRole('button', { name: 'Autres réponses' })
    expect(more.getAttribute('aria-haspopup')).toBe('menu')
  })

  it('a card whose Bijou is not loaded asks for it', () => {
    const session = setup({}, null)
    expect(session.ensureBijou).toHaveBeenCalledWith('b0000000-0000-4000-8000-000000000001')
  })

  it('a hidden card: « 🔒 Sur invitation », no button; a click says whom to ask', async () => {
    setup({ visible: false, location: null, counts: null, going_preview: [], visibility: 'private', my_status: null }, null)
    expect(screen.getByText('🔒 Sur invitation')).toBeTruthy()
    expect(screen.queryByTestId('bijou-response')).toBeNull()
    expect(screen.queryByTestId('bijou-card-open')).toBeNull()
    expect(screen.queryByText(/Le Perchoir/)).toBeNull()
    await fireEvent.click(screen.getByLabelText('Les 30 ans de Rob, sur invitation'))
    expect(screen.getByText('Demande à un organisateur de t’inviter')).toBeTruthy()
  })

  it('a past card: no answer', () => {
    const past = { starts_at: '2026-01-10T18:00:00Z', ends_at: '2026-01-10T22:00:00Z' }
    setup({ ...past, my_status: 'invited' }, past)
    expect(screen.queryByTestId('bijou-response')).toBeNull()
    expect(screen.queryByText('Participer')).toBeNull()
    expect(screen.queryByText('Ouvrir')).toBeNull()
  })

  it('a cancelled card: « Annulé », no answer', () => {
    setup({ cancelled: true }, { cancelled_at: '2026-10-20T09:00:00Z' })
    expect(screen.getByTestId('bijou-card-cancelled').textContent).toBe('Annulé')
    expect(screen.queryByTestId('bijou-response')).toBeNull()
    expect(screen.queryByText('Participer')).toBeNull()
    expect(screen.queryByText('Ouvrir')).toBeNull()
  })

  it('« Participer » waits for the Bijou, and asks again on a tap when the first request failed', async () => {
    cleanup()
    const message: Message = { ...fixture('bijou_message'), author_id: 'tony' }
    const card: Card = { ...message.bijou!, starts_at: future, ends_at: null }
    let calls = 0
    const session = {
      me: users.me, data: { users, bijoux: {} },
      // The first request fails (offline): the Bijou stays unloaded.
      ensureBijou: vi.fn(async () => { calls++ }),
    } as unknown as Session
    render(BijouCard, { props: { message, card, session, mine: false } })
    expect(calls).toBe(1)
    const button = screen.getByTestId('bijou-card-participate') as HTMLButtonElement
    await waitFor(() => expect(button.disabled).toBe(false))
    await fireEvent.click(button)
    expect(calls).toBe(2)
    // Back online: asked again too.
    await waitFor(() => expect(button.disabled).toBe(false))
    window.dispatchEvent(new Event('online'))
    expect(calls).toBe(3)
  })

  it('my own card says so', () => {
    cleanup()
    const message: Message = { ...fixture('bijou_message'), author_id: 'me' }
    const session = { me: users.me, data: { users, bijoux: {} }, ensureBijou: vi.fn() } as unknown as Session
    render(BijouCard, { props: { message, card: { ...message.bijou!, header: 'shared', starts_at: future }, session, mine: true } })
    expect(screen.getByText('💎 Tu as partagé un Bijou')).toBeTruthy()
  })
})
