// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/svelte'
import NewConversation from './NewConversation.svelte'
import type { Session } from '../lib/session.svelte'
import type { User } from '../lib/api/types'

afterEach(cleanup)

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const TOM: User = { id: 'tom', display_name: 'Tom', avatar_media_id: null, kind: 'human' }

function setup(data: Record<string, unknown> = {}) {
  const createGroup = vi.fn(async () => 'new-group')
  const startDirect = vi.fn(async () => 'direct')
  const onOpen = vi.fn()
  const session = {
    blocked: new Set(),
    me: ME,
    data: { users: { me: ME, tom: TOM }, conversations: {}, members: {}, ...data },
    refreshDirectory: async () => {},
    createGroup,
    startDirect,
  } as unknown as Session
  render(NewConversation, { props: { session, onOpen, onBrowsePublic: () => {}, onClose: () => {} } })
  const submit = () => fireEvent.submit(screen.getByTestId('new-conversation').querySelector('form')!)
  return { createGroup, startDirect, onOpen, submit }
}

async function fillGroup() {
  await fireEvent.click(screen.getByTestId('new-kind-group'))
  await fireEvent.input(screen.getByTestId('new-group-title'), { target: { value: 'Rando' } })
  await fireEvent.click(screen.getByTestId('new-person'))
}

describe('NewConversation (#70)', () => {
  it('Enter in « Message direct » creates no group, even with a group filled in before', async () => {
    const { createGroup, submit } = setup()
    await fillGroup()
    await fireEvent.click(screen.getByTestId('new-kind-direct'))
    await submit()
    expect(createGroup).not.toHaveBeenCalled()
  })

  it('Enter in « Groupe » creates the group once it is ready', async () => {
    const { createGroup, submit } = setup()
    await fillGroup()
    await submit()
    expect(createGroup).toHaveBeenCalledWith('Rando', ['tom'], false)
  })

  it('heads the people with « Toi », which creates the conversation with oneself', async () => {
    const { startDirect, onOpen } = setup()
    const row = screen.getByTestId('new-self')
    expect(row.textContent).toContain('Toi')
    expect(row.textContent).toContain('Notes et rappels perso')
    await fireEvent.click(row)
    expect(startDirect).toHaveBeenCalledWith('me')
    await vi.waitFor(() => expect(onOpen).toHaveBeenCalledWith('direct'))
  })

  it('« Toi » opens the existing conversation with oneself', async () => {
    const { startDirect, onOpen } = setup({
      conversations: { self: { id: 'self', kind: 'direct' }, withTom: { id: 'withTom', kind: 'direct' } },
      members: { self: { me: { user_id: 'me' } }, withTom: { me: { user_id: 'me' }, tom: { user_id: 'tom' } } },
    })
    await fireEvent.click(screen.getByTestId('new-self'))
    expect(onOpen).toHaveBeenCalledWith('self')
    expect(startDirect).not.toHaveBeenCalled()
  })

  it('« Toi » is not offered in « Groupe »', async () => {
    setup()
    await fireEvent.click(screen.getByTestId('new-kind-group'))
    expect(screen.queryByTestId('new-self')).toBeNull()
  })
})
