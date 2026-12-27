// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/svelte'
import { flushSync } from 'svelte'
import ReactionsList from './ReactionsList.svelte'
import type { Session } from '../lib/session.svelte'
import type { Message, User } from '../lib/api/types'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const TOM: User = { id: 'tom', display_name: 'Tom', avatar_media_id: null, kind: 'human' }
const MAX: User = { id: 'max', display_name: 'Max', avatar_media_id: null, kind: 'human' }

const message: Message = {
  id: 'm', conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null,
}
const reaction = (user_id: string, emoji: string, minute: number) =>
  ({ message_id: 'm', user_id, emoji, created_at: `2026-10-20T10:0${minute}:00Z` })

function open() {
  const data = $state({
    users: { me: ME, tom: TOM, max: MAX }, members: {}, conversations: {},
    reactions: { m: [reaction('tom', '👍', 1), reaction('max', '❤️', 2), reaction('me', '👍', 3)] } as Record<string, ReturnType<typeof reaction>[]>,
  })
  const toggleReaction = vi.fn()
  const onClose = vi.fn()
  const session = { me: ME, data, toggleReaction, blocked: new Set() } as unknown as Session
  render(ReactionsList, { props: { session, message, onClose } })
  const rows = () => [...document.querySelectorAll('li')].map((li) => `${li.querySelector('.name')?.textContent} ${li.querySelector('.emoji')?.textContent}`)
  return { data, toggleReaction, onClose, rows }
}

afterEach(cleanup)

describe('ReactionsList', () => {
  it('lists every reaction, mine first, with a filter per emoji', async () => {
    const { rows } = open()
    expect(screen.getAllByRole('button', { pressed: false }).map((b) => b.textContent)).toEqual(['👍 2', '❤️ 1'])
    expect(screen.getByRole('button', { pressed: true }).textContent).toBe('Toutes 3')
    expect(rows()).toEqual(['Toi 👍', 'Tom 👍', 'Max ❤️'])
    await fireEvent.click(screen.getByText('❤️ 1'))
    expect(rows()).toEqual(['Max ❤️'])
  })

  it('removes mine at a click', async () => {
    const { toggleReaction } = open()
    await fireEvent.click(screen.getByLabelText('Toi, 👍 : retirer'))
    expect(toggleReaction).toHaveBeenCalledWith('m', '👍')
  })

  it('goes back to « Toutes » when the filtered emoji is gone, and closes once nothing is left', () => {
    const { data, onClose, rows } = open()
    screen.getByText('❤️ 1').click()
    flushSync()
    data.reactions.m = data.reactions.m.filter((r) => r.emoji !== '❤️')
    flushSync()
    expect(rows()).toEqual(['Toi 👍', 'Tom 👍'])
    expect(onClose).not.toHaveBeenCalled()
    data.reactions.m = []
    flushSync()
    expect(onClose).toHaveBeenCalled()
  })
})
