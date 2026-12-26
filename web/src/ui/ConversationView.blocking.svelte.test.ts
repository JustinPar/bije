// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import ConversationView from './ConversationView.svelte'
import type { Session } from '../lib/session.svelte'
import type { Member, Message, User } from '../lib/api/types'
import { emptyData } from '../lib/sync/data'
import { SavedMedia } from '../lib/store/savedMedia.svelte'

// Blocking a person (#3): their group messages behind a grey line, the composer of a direct conversation where
// nobody can write, and « Signaler » from the menu of a message.

const ME: User = { id: 'me', display_name: 'Moi', avatar_media_id: null, kind: 'human' }
const MAX: User = { id: 'max', display_name: 'Max', avatar_media_id: null, kind: 'human' }

const message = (seq: number, author: string, body: string): Message => ({
  id: `m${seq}`, conversation_id: 'c', seq, author_id: author, kind: 'text', body, media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-12-26T10:00:00Z', edited_at: null, deleted_at: null,
})
const member = (userId: string): Member =>
  ({ conversation_id: 'c', user_id: userId, role: 'member', joined_at: '2026-12-26T10:00:00Z', last_read_seq: 2, muted_until: null })

function setup(kind: 'group' | 'direct', blocked: string[], writeRefused: Record<string, true> = {}) {
  const data = $state(emptyData())
  data.users = { me: ME, max: MAX }
  data.conversations = { c: { id: 'c', kind, title: kind === 'group' ? 'Famille' : null, avatar_media_id: null, last_seq: 2, created_at: '2026-12-26T10:00:00Z' } }
  data.members = { c: { me: member('me'), max: member('max') } }
  data.messages = { c: [message(1, 'max', 'Un message de Max'), message(2, 'me', 'Le mien')] }
  const setBlocked = vi.fn(async () => {})
  const reportMessage = vi.fn(async () => {})
  const base = {
    blocked: new Set(blocked), writeRefused, setBlocked, reportMessage,
    me: ME, data, outbox: [], online: {}, typing: {}, quick: null, settled: true, commands: [], refusedCommand: null,
    savedMedia: new SavedMedia('me'), showOthersStylesIn: () => true, loadOlder: async () => false, markRead: vi.fn(async () => {}),
    askSupport: { search: true, ask: true },
  }
  const session = new Proxy(base, { get: (target, key) => (key in target ? target[key as keyof typeof target] : () => undefined) }) as unknown as Session
  render(ConversationView, { props: { session, conversationId: 'c' } })
  return { setBlocked, reportMessage }
}

beforeEach(() => {
  localStorage.clear()
  Element.prototype.scrollIntoView = () => {}
})
afterEach(() => cleanup())

describe('a person I blocked (#3)', () => {
  it('in a group: a grey line in place of the message, shown once at a click', async () => {
    setup('group', ['max'])
    expect(screen.queryByText('Un message de Max')).toBeNull()
    await fireEvent.click(screen.getByTestId('blocked-message'))
    expect(screen.getByText('Un message de Max')).toBeTruthy()
    expect(screen.queryByTestId('blocked-message')).toBeNull()
  })

  it('in our direct conversation: the history stays, the composer gives way to « Débloquer »', async () => {
    const { setBlocked } = setup('direct', ['max'])
    expect(screen.getByText('Un message de Max')).toBeTruthy()
    expect(screen.getByTestId('composer-blocked').textContent).toContain('Tu as bloqué Max.')
    expect(document.querySelector('.composer-wrap')!.hasAttribute('hidden')).toBe(true)
    await fireEvent.click(screen.getByTestId('composer-unblock'))
    expect(setBlocked).toHaveBeenCalledWith('max', false)
  })

  it('a send refused `blocked` without a block of mine: « Tu ne peux pas écrire… » above a composer still there', () => {
    setup('direct', [], { c: true })
    expect(screen.getByTestId('composer-refused').textContent).toBe('Tu ne peux pas écrire dans cette conversation.')
    expect(screen.getByTestId('composer-refused').getAttribute('role')).toBe('status')
    expect(screen.queryByTestId('composer-blocked')).toBeNull()
    expect(screen.queryByTestId('composer-unblock')).toBeNull()
    expect(document.querySelector('.composer-wrap')!.hasAttribute('hidden')).toBe(false)
  })

  it('my block wins: « Tu as bloqué Max. » alone, and no quick reaction offered', async () => {
    setup('direct', ['max'], { c: true })
    expect(screen.queryByTestId('composer-refused')).toBeNull()
    expect(screen.queryAllByTitle(/^Réagir /)).toHaveLength(0)
    await fireEvent.contextMenu(screen.getByText('Un message de Max'))
    expect(screen.queryByRole('menuitem', { name: /Réagir|👍/ })).toBeNull()
  })

  it('nobody blocked: the composer as usual, the quick reactions offered', () => {
    setup('direct', [])
    expect(screen.queryAllByTitle(/^Réagir /).length).toBeGreaterThan(0)
    expect(screen.queryByTestId('composer-blocked')).toBeNull()
    expect(screen.queryByTestId('composer-refused')).toBeNull()
    expect(document.querySelector('.composer-wrap')!.hasAttribute('hidden')).toBe(false)
  })
})

describe('« Signaler » (#3)', () => {
  it('from the menu of a message of someone else: a reason, « Bloquer aussi Max », then the thanks', async () => {
    const { reportMessage, setBlocked } = setup('group', [])
    await fireEvent.contextMenu(screen.getByText('Un message de Max'))
    expect(screen.getByTestId('menu-block').textContent).toBe('Bloquer Max')
    await fireEvent.click(screen.getByTestId('menu-report'))
    await fireEvent.input(screen.getByTestId('report-reason'), { target: { value: '  Insultes ' } })
    await fireEvent.click(screen.getByTestId('report-block'))
    await fireEvent.click(screen.getByTestId('report-send'))
    await waitFor(() => expect(screen.queryByTestId('report-sheet')).toBeNull())
    expect(reportMessage).toHaveBeenCalledWith('m1', 'Insultes')
    expect(setBlocked).toHaveBeenCalledWith('max', true)
    expect(screen.getByRole('status').textContent).toContain('Merci, le message a été signalé.')
  })

  it('never on my own message', async () => {
    setup('group', [])
    await fireEvent.contextMenu(screen.getByText('Le mien'))
    expect(screen.queryByTestId('menu-report')).toBeNull()
    expect(screen.queryByTestId('menu-block')).toBeNull()
  })
})

describe('« Bloquer Max » from the menu (#3)', () => {
  it('asks « Bloquer Max ? » first; « Annuler » blocks nothing', async () => {
    const { setBlocked } = setup('group', [])
    await fireEvent.contextMenu(screen.getByText('Un message de Max'))
    await fireEvent.click(screen.getByTestId('menu-block'))
    expect(screen.getByTestId('block-confirm').textContent).toContain('Bloquer Max ?')
    await fireEvent.click(screen.getByRole('button', { name: 'Annuler' }))
    expect(screen.queryByTestId('block-confirm')).toBeNull()
    expect(setBlocked).not.toHaveBeenCalled()
    await fireEvent.contextMenu(screen.getByText('Un message de Max'))
    await fireEvent.click(screen.getByTestId('menu-block'))
    await fireEvent.click(screen.getByTestId('block-confirm-ok'))
    expect(setBlocked).toHaveBeenCalledWith('max', true)
  })

  it('unblocking is not confirmed', async () => {
    const { setBlocked } = setup('group', ['max'])
    await fireEvent.click(screen.getByTestId('blocked-message'))
    await fireEvent.contextMenu(screen.getByText('Un message de Max'))
    await fireEvent.click(screen.getByTestId('menu-block'))
    expect(screen.queryByTestId('block-confirm')).toBeNull()
    expect(setBlocked).toHaveBeenCalledWith('max', false)
  })
})

describe('the report sheet and Escape (#3)', () => {
  it('closes the sheet only, the search stays open; the focus goes back to the message', async () => {
    setup('group', [])
    await fireEvent.click(screen.getByTestId('conversation-search'))
    await fireEvent.contextMenu(screen.getByText('Un message de Max'))
    await fireEvent.click(screen.getByTestId('menu-report'))
    ;(document.activeElement as HTMLElement).blur()
    await fireEvent.keyDown(window, { key: 'Escape' })
    expect(screen.queryByTestId('report-sheet')).toBeNull()
    expect(document.querySelector('.composer-area')!.hasAttribute('hidden')).toBe(true)
    await waitFor(() => expect(document.activeElement?.closest('[data-message-id="m1"]')).toBeTruthy())
  })
})
