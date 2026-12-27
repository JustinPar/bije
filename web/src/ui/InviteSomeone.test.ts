// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import InviteSomeone from './InviteSomeone.svelte'
import { ApiError } from '../lib/api/client'
import type { Invite } from '../lib/api/types'
import type { Session } from '../lib/session.svelte'

afterEach(() => {
  cleanup()
  vi.useRealTimers()
})

const invite = (code: string, uses_left = 1): Invite => ({
  code, link: `https://bije.example.org/invite/${code}`, uses_left, expires_at: '2027-01-03T12:00:00Z', created_at: '2026-12-27T12:00:00Z',
})

function fakeSession(overrides: Partial<Record<'invites' | 'createInvite' | 'revokeInvite', unknown>> = {}) {
  return {
    invites: vi.fn().mockResolvedValue([invite('old')]),
    createInvite: vi.fn().mockResolvedValue(invite('new', 10)),
    revokeInvite: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  } as unknown as Session & Record<'invites' | 'createInvite' | 'revokeInvite', ReturnType<typeof vi.fn>>
}

function clipboard() {
  const writeText = vi.fn().mockResolvedValue(undefined)
  Object.defineProperty(navigator, 'clipboard', { value: { writeText }, configurable: true })
  return writeText
}

describe('« Inviter quelqu’un »', () => {
  it('creates a link for several people, copies it, and lists it first', async () => {
    // Today is 27 December 2026: the 3rd of January is next year, so it shows.
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date('2026-12-27T12:00:00Z'))
    const writeText = clipboard()
    const session = fakeSession()
    render(InviteSomeone, { props: { session, onBack: () => {} } })
    await screen.findByText("1 inscription restante · jusqu'au 3 janvier 2027")
    await fireEvent.click(screen.getByRole('radio', { name: 'Plusieurs personnes' }))
    expect(screen.getByRole('radio', { name: 'Plusieurs personnes' }).getAttribute('aria-checked')).toBe('true')
    await fireEvent.click(screen.getByRole('button', { name: 'Créer le lien' }))
    await waitFor(() => expect(writeText).toHaveBeenCalledWith('https://bije.example.org/invite/new'))
    expect(session.createInvite).toHaveBeenCalledWith(10)
    expect(screen.getByRole('status').textContent).toBe('Lien copié')
    const rows = screen.getByTestId('invites').querySelectorAll('li')
    expect([...rows].map((row) => row.querySelector('.line')?.textContent?.split(' ·')[0])).toEqual(['10 inscriptions restantes', '1 inscription restante'])
  })

  it('« Retirer » takes it away at once; one already gone too', async () => {
    const session = fakeSession({ revokeInvite: vi.fn().mockRejectedValue(new ApiError(404, 'not_found', 'invitation not found')) })
    render(InviteSomeone, { props: { session, onBack: () => {} } })
    await fireEvent.click(await screen.findByRole('button', { name: /^Retirer : / }))
    await screen.findByText('Aucune invitation en cours.')
    expect(session.revokeInvite).toHaveBeenCalledWith('old')
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('says the 20-invitation limit', async () => {
    clipboard()
    const session = fakeSession({ createInvite: vi.fn().mockRejectedValue(new ApiError(400, 'bad_request', 'too many active invitations (at most 20)')) })
    render(InviteSomeone, { props: { session, onBack: () => {} } })
    await fireEvent.click(screen.getByRole('button', { name: 'Créer le lien' }))
    expect((await screen.findByRole('alert')).textContent).toBe('Tu as déjà 20 invitations en cours. Retires-en une.')
  })

  it('a server without invitations only says so', async () => {
    const session = fakeSession({ invites: vi.fn().mockRejectedValue(new ApiError(404, 'not_found', 'Not Found')) })
    render(InviteSomeone, { props: { session, onBack: () => {} } })
    expect((await screen.findByTestId('invite-unsupported')).textContent).toBe('Ton serveur ne propose pas encore les invitations.')
    expect(screen.queryByRole('button', { name: 'Créer le lien' })).toBeNull()
  })
})
