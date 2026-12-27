// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/svelte'
import BijouInvite from './BijouInvite.svelte'
import type { Session } from '../lib/session.svelte'
import type { Bijou, Conversation, User } from '../lib/api/types'
import { BOT_USER_ID } from '../lib/logic/people'

afterEach(cleanup)

const person = (id: string): User => ({ id, display_name: id, avatar_media_id: null, kind: 'human' })
const group = (id: string, day: number): Conversation =>
  ({ id, kind: 'group', title: id, avatar_media_id: null, last_seq: 0, created_at: `2026-10-${day}T10:00:00Z` })
const membersOf = (...ids: string[]) => Object.fromEntries(['Léa', ...ids].map((id) => [id, { user_id: id }]))

function setup() {
  const inviteToBijou = vi.fn(async () => {})
  const users = Object.fromEntries([person('Léa'), person('Ana'), person('Bob'), person('Rob'), { ...person(BOT_USER_ID), kind: 'bot' as const }].map((u) => [u.id, u]))
  const session = {
    blocked: new Set(),
    me: users['Léa'],
    data: {
      users,
      conversations: { Famille: group('Famille', 19), Rando: group('Rando', 18), Discussion: group('Discussion', 20), Robs: group('Robs', 17) },
      members: { Famille: membersOf('Ana', 'Bob', BOT_USER_ID), Rando: membersOf('Bob'), Discussion: membersOf('Rob'), Robs: membersOf('Rob') },
      messages: {},
    },
    refreshDirectory: async () => {},
    inviteToBijou,
  } as unknown as Session
  // Rob already answered: neither he nor a group of his alone is offered; the Bijou's own discussion neither.
  const bijou = { id: 'b', conversation_id: 'Discussion', responses: [{ user_id: 'Léa', status: 'going' }, { user_id: 'Rob', status: 'going' }] } as unknown as Bijou
  render(BijouInvite, { props: { session, bijou, onClose: () => {} } })
  return { inviteToBijou }
}

describe('BijouInvite: « Conversations » (#248)', () => {
  it('a group checks its people, shown checked among the people, and invites them', async () => {
    const { inviteToBijou } = setup()
    const groups = screen.getAllByTestId('invite-group')
    expect(groups.map((g) => g.textContent?.replace(/\s+/g, ' ').trim())).toEqual(['Famille 2 membres', 'Rando 1 membre'])
    await fireEvent.click(groups[0])
    expect(groups[0].getAttribute('aria-checked')).toBe('true')
    // Bob alone makes Rando complete too.
    expect(groups[1].getAttribute('aria-checked')).toBe('true')
    expect(screen.getAllByTestId('new-person').map((p) => p.getAttribute('aria-checked'))).toEqual(['true', 'true'])
    await fireEvent.click(screen.getByTestId('invite-send'))
    expect(inviteToBijou).toHaveBeenCalledWith('b', ['Ana', 'Bob'])
  })

  it('a second click unchecks them, and the search filters the groups too', async () => {
    setup()
    const famille = screen.getAllByTestId('invite-group')[0]
    await fireEvent.click(famille)
    await fireEvent.click(famille)
    expect(screen.getAllByTestId('new-person').map((p) => p.getAttribute('aria-checked'))).toEqual(['false', 'false'])
    await fireEvent.input(screen.getByLabelText('Rechercher une personne ou une conversation'), { target: { value: 'ran' } })
    expect(screen.getAllByTestId('invite-group').map((g) => g.textContent)).toEqual([expect.stringContaining('Rando')])
  })
})
