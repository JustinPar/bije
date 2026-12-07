// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/svelte'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import BijouView from './BijouView.svelte'
import type { Session } from '../lib/session.svelte'
import type { Bijou, User } from '../lib/api/types'
import { bijouState, calendarRecords } from '../lib/logic/calendarSync'

afterEach(() => {
  cleanup()
  localStorage.clear()
  vi.unstubAllGlobals()
})

const fixtures = join(dirname(fileURLToPath(import.meta.url)), '../../../contract/fixtures')
const OWNER = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
const GUEST = '9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c'
const users: Record<string, User> = {
  [OWNER]: { id: OWNER, display_name: 'Tony', avatar_media_id: null, kind: 'human' },
  [GUEST]: { id: GUEST, display_name: 'Léa', avatar_media_id: null, kind: 'human' },
}

function bijou(changes: Partial<Bijou> = {}): Bijou {
  const base = JSON.parse(readFileSync(join(fixtures, 'bijou.json'), 'utf8'))
  // Next year: never over while the test runs.
  return { ...base, starts_at: `${new Date().getFullYear() + 1}-11-14T18:00:00Z`, ends_at: null, ...changes }
}

function setup(me: string, b: Bijou | null, unavailable = false) {
  const session = {
    me: users[me],
    data: { bijoux: b ? { [b.id]: b } : {}, users, members: {}, conversations: {} },
    bijouUnavailable: new Set(unavailable ? ['b0000000-0000-4000-8000-000000000001'] : []),
    refreshBijou: vi.fn(async () => b),
    refreshDirectory: vi.fn(async () => {}),
    respondBijou: vi.fn(async () => {}),
    uninviteFromBijou: vi.fn(async () => null),
  } as unknown as Session
  render(BijouView, { props: { session, id: 'b0000000-0000-4000-8000-000000000001' } })
  return session
}

describe('BijouView', () => {
  it('a guest invited: « Participer », the discussion closed until answered, 📅, no organizer blocks', () => {
    setup(GUEST, bijou({ visibility: 'private', my_status: 'invited' }))
    expect(screen.getByTestId('bijou-title').textContent).toBe('Les 30 ans de Rob')
    expect(screen.getByText('Organisé par Tony · Privé')).toBeTruthy()
    expect(screen.getByTestId('bijou-response').textContent).toContain('Participer')
    expect((screen.getByTestId('bijou-discussion') as HTMLButtonElement).disabled).toBe(true)
    expect(screen.getByText('Réponds pour rejoindre la discussion')).toBeTruthy()
    expect(screen.getByLabelText('Ajouter à mon agenda')).toBeTruthy()
    expect(screen.getByTestId('bijou-counts').getAttribute('aria-label')).toBe('Voir les réponses : 1 participe · 0 peut-être · 1 sans réponse')
    expect(screen.queryByTestId('bijou-share')).toBeNull()
    expect(screen.queryByText('Réglages du Bijou')).toBeNull()
    expect(screen.queryByText('Annuler le Bijou')).toBeNull()
  })

  it('a guest who may invite gets ↗', () => {
    setup(GUEST, bijou({ visibility: 'private', my_status: 'going', guests_can_invite: true }))
    expect(screen.getByTestId('bijou-share').textContent).toBe('↗')
    expect(screen.getByTestId('bijou-response').textContent).toContain('✓ Je participe ▾')
    expect((screen.getByTestId('bijou-discussion') as HTMLButtonElement).disabled).toBe(false)
  })

  it('an organizer: callout, 🖊, « ＋ Inviter », « ↗ Partager » and the read-only settings; cancel and organizers live in the edit form', async () => {
    setup(OWNER, bijou({ visibility: 'private', my_status: 'going' }))
    expect(screen.getByTestId('bijou-invite').textContent).toBe('＋ Inviter')
    expect(screen.getByTestId('bijou-share').textContent).toBe('↗ Partager')
    expect(screen.getByText('Réglages du Bijou')).toBeTruthy()
    expect(screen.getByText('🔒 Privé, sur invitation')).toBeTruthy()
    expect(screen.getByText('👥 Les invités ne peuvent pas inviter')).toBeTruthy()
    expect(screen.getByTestId('bijou-organizer-callout').textContent?.trim()).toBe('Tu es l’organisateur de ce Bijou')
    expect(screen.getByLabelText('Modifier le Bijou')).toBeTruthy()
    expect(screen.queryByText('Organisation')).toBeNull()
    expect(screen.queryByText('✎ Modifier le Bijou')).toBeNull()
    expect(screen.queryByTestId('bijou-cancel')).toBeNull()
  })

  it('the 🖊 opens the edit form, which holds « Gérer les organisateurs » and « Annuler le Bijou »', async () => {
    setup(OWNER, bijou({ visibility: 'private', my_status: 'going' }))
    await fireEvent.click(screen.getByTestId('bijou-edit'))
    expect(screen.getByTestId('bijou-organizers').textContent).toContain('Gérer les organisateurs')
    expect(screen.getByTestId('bijou-cancel').textContent).toContain('Annuler le Bijou')
  })

  it('a co-organizer reads « co-organisateur »', () => {
    setup(OWNER, bijou({ owner_id: 'u-other', organizer_ids: ['u-other', OWNER], my_status: 'going' }))
    expect(screen.getByTestId('bijou-organizer-callout').textContent?.trim()).toBe('Tu es co-organisateur de ce Bijou')
  })

  it('a guest has no callout', () => {
    setup(GUEST, bijou({ visibility: 'private', my_status: 'invited' }))
    expect(screen.queryByTestId('bijou-organizer-callout')).toBeNull()
    expect(screen.queryByTestId('bijou-edit')).toBeNull()
  })

  it("the owner's menu has no « Non »", async () => {
    setup(OWNER, bijou({ my_status: 'going' }))
    await fireEvent.click(screen.getByTestId('bijou-response'))
    const items = screen.getAllByRole('menuitemradio').map((item) => item.textContent?.replace('✓', '').trim())
    expect(items).toEqual(['Je participe', 'Peut-être'])
  })

  it('a cancelled Bijou says so, without answers', () => {
    setup(GUEST, bijou({ my_status: 'going', cancelled_at: '2026-10-20T09:00:00Z' }))
    expect(screen.getByTestId('bijou-cancelled').textContent).toBe('Annulé')
    expect(screen.queryByTestId('bijou-response')).toBeNull()
  })

  it('a cancelled Bijou does not ask to answer to join the discussion', () => {
    setup(GUEST, bijou({ my_status: 'invited', cancelled_at: '2026-10-20T09:00:00Z' }))
    expect(screen.queryByText('Réponds pour rejoindre la discussion')).toBeNull()
  })

  it('a past Bijou: no answer, no « Modifier le Bijou », no « Annuler le Bijou »', () => {
    setup(OWNER, bijou({ my_status: 'going', starts_at: '2026-01-10T18:00:00Z', ends_at: '2026-01-10T22:00:00Z' }))
    expect(screen.queryByTestId('bijou-response')).toBeNull()
    expect(screen.queryByTestId('bijou-invite')).toBeNull()
    expect(screen.queryByTestId('bijou-edit')).toBeNull()
    expect(screen.queryByTestId('bijou-cancel')).toBeNull()
    expect(screen.queryByTestId('bijou-organizers')).toBeNull()
  })

  it('a past Bijou does not ask to answer to join the discussion, nor offers sharing', () => {
    setup(GUEST, bijou({ visibility: 'public', my_status: null, starts_at: '2026-01-10T18:00:00Z', ends_at: '2026-01-10T22:00:00Z' }))
    expect(screen.queryByText('Réponds pour rejoindre la discussion')).toBeNull()
    expect(screen.queryByTestId('bijou-share')).toBeNull()
  })

  it('an organizer uninvites from the people (#271): no answer at once, « Je participe » confirmed first', async () => {
    const session = setup(OWNER, bijou({ visibility: 'private', my_status: 'going' }))
    await fireEvent.click(screen.getByTestId('bijou-counts'))
    // Only Léa: not the owner, not me.
    expect(screen.getAllByTestId('bijou-uninvite')).toHaveLength(1)
    await fireEvent.click(screen.getByLabelText('Désinviter Léa'))
    expect(session.uninviteFromBijou).toHaveBeenCalledWith('b0000000-0000-4000-8000-000000000001', GUEST)
    cleanup()
    const again = setup(OWNER, bijou({ visibility: 'private', my_status: 'going', responses: [
      { user_id: OWNER, status: 'going', invited_by: null }, { user_id: GUEST, status: 'going', invited_by: OWNER },
    ] }))
    await fireEvent.click(screen.getByTestId('bijou-counts'))
    await fireEvent.contextMenu(screen.getAllByTestId('bijou-person')[1])
    await fireEvent.click(screen.getByTestId('bijou-uninvite-menu'))
    expect(screen.getByText('Retirer Léa du Bijou ?')).toBeTruthy()
    expect(screen.getByText('Léa sera prévenu.')).toBeTruthy()
    expect(again.uninviteFromBijou).not.toHaveBeenCalled()
    await fireEvent.click(screen.getByTestId('bijou-uninvite-confirm'))
    expect(again.uninviteFromBijou).toHaveBeenCalledWith('b0000000-0000-4000-8000-000000000001', GUEST)
  })

  it('a guest, or a closed Bijou, offers no « Désinviter »', async () => {
    setup(GUEST, bijou({ visibility: 'private', my_status: 'invited' }))
    await fireEvent.click(screen.getByTestId('bijou-counts'))
    expect(screen.queryByTestId('bijou-uninvite')).toBeNull()
    cleanup()
    setup(OWNER, bijou({ visibility: 'private', my_status: 'going', cancelled_at: '2026-10-20T09:00:00Z' }))
    await fireEvent.click(screen.getByTestId('bijou-counts'))
    expect(screen.queryByTestId('bijou-uninvite')).toBeNull()
  })

  it('a Bijou gone for me says so', async () => {
    setup(GUEST, null, true)
    expect(screen.getByTestId('bijou-gone').textContent).toContain('Ce Bijou n’est plus disponible.')
  })
})

describe('BijouView: the calendar banner (#255)', () => {
  const ID = 'b0000000-0000-4000-8000-000000000001'
  /** This browser added the Bijou `b` at the version of `at` (the same Bijou by default). */
  function added(b: Bijou, via: 'google' | 'ics', at: Bijou = b, sequence = 1) {
    localStorage.setItem(`bije.calendarAdded.${GUEST}`, JSON.stringify({ [ID]: { fingerprint: bijouState(at, location.origin).fingerprint, sequence, via } }))
  }

  it('unchanged since added, or never added: no banner', () => {
    const b = bijou({ my_status: 'going' })
    setup(GUEST, b)
    expect(screen.queryByTestId('bijou-calendar-banner')).toBeNull()
    cleanup()
    added(b, 'ics')
    setup(GUEST, b)
    expect(screen.queryByTestId('bijou-calendar-banner')).toBeNull()
  })

  it('changed, added as a file: the update downloads the .ics with the next SEQUENCE and the banner goes', async () => {
    const before = bijou({ my_status: 'going' })
    const now = bijou({ my_status: 'going', location: 'Ailleurs' })
    added(now, 'ics', before, 2)
    const blobs: Blob[] = []
    vi.stubGlobal('URL', Object.assign(URL, { createObjectURL: (blob: Blob) => { blobs.push(blob); return 'blob:x' }, revokeObjectURL: () => {} }))
    setup(GUEST, now)
    expect(screen.getByTestId('bijou-calendar-banner').textContent).toContain('Ce Bijou a changé depuis que tu l’as ajouté à ton agenda')
    await fireEvent.click(screen.getByTestId('bijou-calendar-update'))
    expect(await blobs[0].text()).toContain('SEQUENCE:3\r\n')
    expect(calendarRecords(GUEST)[ID]).toEqual({ fingerprint: bijouState(now, location.origin).fingerprint, sequence: 3, via: 'ics' })
    expect(screen.queryByTestId('bijou-calendar-banner')).toBeNull()
  })

  it('changed, added with Google: the update opens Google with « (mis à jour) »', async () => {
    const now = bijou({ my_status: 'maybe', title: 'Les 31 ans de Rob' })
    added(now, 'google', bijou({ my_status: 'maybe' }))
    setup(GUEST, now)
    const link = screen.getByTestId('bijou-calendar-update') as HTMLAnchorElement
    expect(link.textContent).toBe('Mettre à jour dans mon agenda')
    expect(decodeURIComponent(link.href)).toContain('text=💎 Les 31 ans de Rob (mis à jour)&')
    await fireEvent.click(link)
    expect(calendarRecords(GUEST)[ID].via).toBe('google')
    expect(screen.queryByTestId('bijou-calendar-banner')).toBeNull()
  })

  it('re-added from 📅 with nothing changed: Google keeps the plain title', async () => {
    const b = bijou({ my_status: 'going' })
    added(b, 'google')
    setup(GUEST, b)
    await fireEvent.click(screen.getByTestId('bijou-calendar'))
    expect(decodeURIComponent((screen.getByTestId('bijou-calendar-google') as HTMLAnchorElement).href)).not.toContain('mis à jour')
  })

  it('« C’est fait » on a remove banner forgets the Bijou and updates the service worker copy', async () => {
    const puts: string[] = []
    vi.stubGlobal('caches', { open: async () => ({ put: async (_: string, r: Response) => { puts.push(await r.text()) } }) })
    const cancelled = bijou({ my_status: 'going', cancelled_at: '2026-10-21T10:00:00Z' })
    localStorage.setItem(`bije.calendarAdded.${GUEST}`, JSON.stringify({
      [ID]: { fingerprint: 'f', sequence: 1, via: 'ics' },
      other: { fingerprint: 'g', sequence: 1, via: 'google' },
    }))
    setup(GUEST, cancelled)
    await fireEvent.click(screen.getByTestId('bijou-calendar-done'))
    expect(screen.queryByTestId('bijou-calendar-banner')).toBeNull()
    expect(Object.keys(calendarRecords(GUEST))).toEqual(['other'])
    await vi.waitFor(() => expect(puts).toEqual(['["other"]']))
    cleanup()
    added(cancelled, 'ics')
    setup(GUEST, null, true)
    await fireEvent.click(screen.getByTestId('bijou-calendar-done'))
    expect(screen.queryByTestId('bijou-calendar-banner')).toBeNull()
    expect(calendarRecords(GUEST)).toEqual({})
  })

  it('the first add from 📅 is remembered', async () => {
    const b = bijou({ my_status: 'going' })
    setup(GUEST, b)
    await fireEvent.click(screen.getByTestId('bijou-calendar'))
    expect(decodeURIComponent((screen.getByTestId('bijou-calendar-google') as HTMLAnchorElement).href)).not.toContain('mis à jour')
    await fireEvent.click(screen.getByTestId('bijou-calendar-google'))
    expect(calendarRecords(GUEST)[ID]).toEqual({ fingerprint: bijouState(b, location.origin).fingerprint, sequence: 1, via: 'google' })
  })

  it('cancelled, declined or gone: asks to remove it, no update button', () => {
    const cancelled = bijou({ my_status: 'going', cancelled_at: '2026-10-21T10:00:00Z' })
    added(cancelled, 'ics')
    setup(GUEST, cancelled)
    expect(screen.getByTestId('bijou-calendar-banner').textContent).toContain('Ce Bijou est annulé : retire-le de ton agenda')
    expect(screen.queryByTestId('bijou-calendar-update')).toBeNull()
    expect(screen.getByTestId('bijou-calendar-done').textContent).toBe('C’est fait')
    cleanup()
    const declined = bijou({ my_status: 'declined' })
    added(declined, 'ics')
    setup(GUEST, declined)
    expect(screen.getByTestId('bijou-calendar-banner').textContent).toContain('Tu as répondu « Non » : retire-le de ton agenda')
    cleanup()
    setup(GUEST, null, true)
    expect(screen.getByTestId('bijou-calendar-banner').textContent).toBe('S’il est dans ton agenda, retire-le.')
  })
})
