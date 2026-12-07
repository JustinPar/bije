// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, within } from '@testing-library/svelte'
import PublicGroups from './PublicGroups.svelte'
import PublicGroupsButton from './PublicGroupsButton.svelte'
import type { Session } from '../lib/session.svelte'
import type { PublicConversation, PublicConversations } from '../lib/api/types'

afterEach(cleanup)

describe('PublicGroupsButton', () => {
  it('opens the list; the dot shows while there are new groups, and screen readers say so', async () => {
    const onclick = vi.fn()
    const { rerender } = render(PublicGroupsButton, { props: { hasNew: false, onclick } })
    const button = screen.getByTestId('public-groups-button')
    expect(button.getAttribute('aria-label')).toBe('Groupes publics')
    expect(button.getAttribute('title')).toBe('Groupes publics')
    expect(button.getAttribute('aria-haspopup')).toBe('dialog')
    expect(screen.queryByTestId('public-groups-dot')).toBeNull()
    await fireEvent.click(button)
    expect(onclick).toHaveBeenCalledTimes(1)
    await rerender({ hasNew: true, onclick })
    expect(screen.getByTestId('public-groups-dot').getAttribute('aria-hidden')).toBe('true')
    expect(button.getAttribute('aria-label')).toBe('Groupes publics, nouveaux groupes')
  })
})

describe('PublicGroups', () => {
  // Noon to noon: « hier » in any time zone the tests run in.
  const NOW = new Date('2026-10-20T12:00:00Z')
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(NOW)
  })
  afterEach(() => vi.useRealTimers())

  const base = { avatar_media_id: null, description: null, member_count: 12, is_member: false }
  const groups: PublicConversation[] = [
    { ...base, id: 'new', title: 'Voisins', is_new: true, last_message_at: '2026-10-19T12:00:00Z', messages_per_month: 30, activity: [0, 3, 1, 0, 5, 2, 8, 4] },
    { ...base, id: 'quiet', title: 'Jardin', avatar_emoji: '🌻', is_new: false, last_message_at: null, messages_per_month: 0, activity: [0, 0, 0, 0, 0, 0, 0, 0] },
    { ...base, id: 'old', title: 'Rando' },
  ]

  function setup(load: () => Promise<PublicConversations> = async () => ({ conversations: groups, listed_at: '2026-10-20T11:59:59.5Z' })) {
    const publicGroupsSeen = vi.fn()
    const session = { data: { conversations: {} }, publicGroups: vi.fn(load), publicGroupsSeen } as unknown as Session
    render(PublicGroups, { props: { session, onOpen: () => {}, onClose: () => {} } })
    return { publicGroupsSeen }
  }

  const row = async (title: string) => (await screen.findAllByTestId('public-group')).find((li) => li.textContent?.includes(title))!

  it('each row: « Nouveau », the last message, the activity with its chart; the loaded list records the visit', async () => {
    const { publicGroupsSeen } = setup()
    const voisins = await row('Voisins')
    expect(publicGroupsSeen).toHaveBeenCalledTimes(1)
    expect(publicGroupsSeen).toHaveBeenCalledWith('2026-10-20T11:59:59.5Z')
    expect(within(voisins).getByTestId('public-group-new').textContent).toBe('Nouveau')
    expect(within(voisins).getByTestId('public-group-details').textContent).toBe('12 membres · dernier message hier')
    expect(within(voisins).getByTestId('public-group-activity').textContent).toBe('≈ 30 messages par mois')
    const chart = within(voisins).getByTestId('public-group-chart')
    expect(chart.getAttribute('aria-hidden')).toBe('true')
    const rects = chart.querySelectorAll('rect')
    expect(rects).toHaveLength(8)
    // The busiest week is 14 high, an empty week a stub on the baseline.
    expect([rects[6].getAttribute('height'), rects[6].getAttribute('y')]).toEqual(['14', '0'])
    expect([rects[0].getAttribute('height'), rects[0].getAttribute('y'), rects[0].classList.contains('empty')]).toEqual(['1.5', '12.5', true])
    expect(rects[6].classList.contains('empty')).toBe(false)
    expect(rects[7].getAttribute('x')).toBe('35')

    // No message yet: the count alone, the text without a chart.
    const jardin = await row('Jardin')
    expect(within(jardin).queryByTestId('public-group-new')).toBeNull()
    expect(within(jardin).getByTestId('public-group-details').textContent).toBe('12 membres')
    expect(within(jardin).getByTestId('public-group-activity').textContent).toBe("Aucun message pour l'instant")
    expect(within(jardin).queryByTestId('public-group-chart')).toBeNull()
    // Its emoji instead of a photo (« Group emoji »).
    expect(jardin.querySelector('.avatar')?.textContent?.trim()).toBe('🌻')

    // From an older server: as before.
    const rando = await row('Rando')
    expect(within(rando).getByTestId('public-group-details').textContent).toBe('12 membres')
    expect(within(rando).queryByTestId('public-group-activity')).toBeNull()
    expect(within(rando).queryByTestId('public-group-chart')).toBeNull()
    expect(rando.querySelector('.avatar svg')).not.toBeNull()
  })

  it('a list that does not load records nothing', async () => {
    const { publicGroupsSeen } = setup(async () => { throw new Error('offline') })
    expect(await screen.findByTestId('public-groups-retry')).toBeTruthy()
    expect(publicGroupsSeen).not.toHaveBeenCalled()
  })
})
