// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/svelte'
import { flushSync } from 'svelte'
import Bubble from './Bubble.svelte'
import type { Session } from '../lib/session.svelte'
import type { Message, User } from '../lib/api/types'
import type { OutboxItem } from '../lib/outbox/outbox'
import { SavedMedia } from '../lib/store/savedMedia.svelte'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const TOM: User = { id: 'tom', display_name: 'Tom', avatar_media_id: null, kind: 'human' }

const photo = (id: string, animated: boolean): Message => ({
  id, conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'image', body: '', media_id: `p-${id}`, reply_to_id: null, client_id: null,
  created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null,
  image: { mime: animated ? 'image/webp' : 'image/jpeg', width: 400, height: 300, animated },
})

function show(
  message: Message,
  extra: { privateTranslations?: Record<string, unknown>; translating?: Record<string, true>; onShowPhoto?: (m: Message) => void } = {},
) {
  const onShowPhoto = extra.onShowPhoto ?? (() => {})
  const savedMedia = new SavedMedia('me')
  const session = {
    blocked: new Set(),
    me: ME, data: { users: { me: ME, tom: TOM }, messages: {}, members: {}, reactions: {}, conversations: {}, privateTranslations: extra.privateTranslations ?? {} },
    showOthersStyles: true, showOthersStylesIn: () => true, savedMedia, translating: extra.translating ?? {},
  } as unknown as Session
  const row = { key: message.id, type: 'message' as const, message, mine: false, position: { startsRun: true, endsRun: true, daySeparator: null } }
  const noop = () => {}
  render(Bubble, { props: { row, session, isGroup: false, names: [], quick: [], onReply: noop, onShowPhoto, onJump: noop, onMenu: noop, onReactions: noop, onVoiceError: noop } })
  return savedMedia
}

beforeEach(() => localStorage.clear())
afterEach(cleanup)

describe('Bubble « Déjà enregistrée »', () => {
  it('marks a photo once saved in this browser', () => {
    const saved = show(photo('m1', false))
    expect(screen.queryByTestId('saved-badge')).toBeNull()
    expect(screen.getByLabelText('Ouvrir la photo')).toBeTruthy()
    saved.mark('p-m1')
    flushSync()
    expect(screen.getByTestId('saved-badge').getAttribute('aria-label')).toBe('Déjà enregistrée')
    expect(screen.getByLabelText('Ouvrir la photo, déjà enregistrée')).toBeTruthy()
  })

  it('marks a GIF too', () => {
    const saved = show(photo('m2', true))
    saved.mark('p-m2')
    flushSync()
    expect(screen.getByTestId('saved-badge')).toBeTruthy()
  })
})

describe('Bubble video (docs/superpowers/specs/2026-11-12-video-messages-design.md)', () => {
  const video = (poster: boolean, body = '', size = { width: 720, height: 1280 }): Message => ({
    id: 'v', conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'video', body, media_id: 'media-v', reply_to_id: null, client_id: null,
    created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null,
    video: { duration_ms: 65_000, ...size, size: 1, mime: 'video/mp4', poster },
  })

  it('shows the poster at the video\'s proportions, ▶︎ and the length; a click opens the player', async () => {
    const open = vi.fn()
    show(video(true, 'Le premier pas'), { onShowPhoto: open })
    const bubble = screen.getByTestId('video-bubble')
    expect(bubble.getAttribute('aria-label')).toBe('Lire la vidéo, 1:05')
    expect(bubble.querySelector('img')?.getAttribute('src')).toBe('/media/media-v/thumb')
    expect(bubble.textContent).toContain('1:05')
    expect([bubble.style.width, bubble.style.height]).toEqual(['180px', '320px'])
    expect(screen.getByText('Le premier pas')).toBeTruthy()
    await fireEvent.click(bubble)
    expect(open).toHaveBeenCalledWith(expect.objectContaining({ id: 'v' }))
  })

  it('without a poster: no image; without a size: 16:9', () => {
    show(video(false, '', { width: 0, height: 0 }))
    const bubble = screen.getByTestId('video-bubble')
    expect(bubble.querySelector('img')).toBeNull()
    expect([bubble.style.width, bubble.style.height]).toEqual(['240px', '135px'])
  })

  // #355: a send under way shows how much has left, then waits again for the server.
  function showPending(progress: Record<string, number>, status: 'pending' | 'failed' = 'pending') {
    const item: OutboxItem = {
      client_id: 'v1', conversation_id: 'c', kind: 'video', body: '', reply_to_id: null, status, created_at: '2026-10-20T10:00:00Z',
      jpeg: null, audio: null, duration_ms: 65_000, attachment: new Blob(['x']), file: null, media_id: null, poster: null, video: { width: 720, height: 1280 },
    }
    const session = {
      blocked: new Set(),
      me: ME, data: { users: { me: ME, tom: TOM }, messages: {}, members: {}, reactions: {}, conversations: {} }, showOthersStyles: true, showOthersStylesIn: () => true,
      savedMedia: new SavedMedia('me'), uploadProgress: progress,
    } as unknown as Session
    const row = { key: 'v1', type: 'pending' as const, item, mine: true as const, position: { startsRun: true, endsRun: true, daySeparator: null } }
    const noop = () => {}
    render(Bubble, { props: { row, session, isGroup: false, names: [], quick: [], onReply: noop, onShowPhoto: noop, onJump: noop, onMenu: noop, onReactions: noop, onVoiceError: noop } })
    return screen.getByTestId('video-bubble')
  }

  it('while it uploads: a ring and « 42 % » in place of the length', () => {
    const bubble = showPending({ v1: 42 })
    expect(screen.getByTestId('video-progress').getAttribute('data-percent')).toBe('42')
    expect(bubble.querySelector('.video-spinner')).toBeNull()
    expect(bubble.textContent).toContain('42\u00a0%')
    expect(bubble.textContent).not.toContain('1:05')
    expect(bubble.getAttribute('aria-label')).toBe('Vidéo, envoi 42\u00a0%')
  })

  it('before the first byte and once all is sent: the spinner and the length', () => {
    for (const progress of [{}, { v1: 100 }] as Record<string, number>[]) {
      const bubble = showPending(progress)
      expect(screen.queryByTestId('video-progress')).toBeNull()
      expect(bubble.querySelector('.video-spinner')).not.toBeNull()
      expect(bubble.textContent).toContain('1:05')
      cleanup()
    }
  })

  it('nothing once deleted', () => {
    show({ ...video(true), deleted_at: '2026-10-20T11:00:00Z', video: null })
    expect(screen.queryByTestId('video-bubble')).toBeNull()
    expect(screen.getByText('Message supprimé')).toBeTruthy()
  })
})

// #261: in a group, the header reads the nickname, `@real name` and the title; a member who left keeps the real name.
describe('Bubble author in a group', () => {
  const text = (id: string): Message => ({
    id, conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null, client_id: null,
    created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null,
  })
  function showIn(members: Record<string, unknown>) {
    const session = {
      blocked: new Set(),
      me: ME, savedMedia: new SavedMedia('me'), showOthersStyles: true, showOthersStylesIn: () => true,
      data: { users: { me: ME, tom: TOM }, messages: {}, members: { c: members }, reactions: {}, conversations: { c: { id: 'c', kind: 'group' } } },
    } as unknown as Session
    const row = { key: 'm', type: 'message' as const, message: text('m'), mine: false, position: { startsRun: true, endsRun: true, daySeparator: null } }
    const noop = () => {}
    render(Bubble, { props: { row, session, isGroup: true, names: [], quick: [], onReply: noop, onShowPhoto: noop, onJump: noop, onMenu: noop, onReactions: noop, onVoiceError: noop } })
    return document.querySelector('.author')?.textContent
  }

  it('shows the nickname, the real name and the title', () => {
    expect(showIn({ tom: { user_id: 'tom', role: 'member', nickname: 'Le Baron', title: 'Mec incroyable' } })).toBe('Le Baron@TomMec incroyable')
    expect(document.querySelector('.real-name')?.textContent).toBe('@Tom')
    expect(document.querySelector('.title-tag')?.textContent).toBe('Mec incroyable')
  })

  it('keeps the real name once the member left', () => {
    expect(showIn({})).toBe('Tom')
  })
})

// A click on a chip reacts like it (mine comes off); a long press, a right click, or a click on a deleted
// message's chip opens « Réactions » (contract/cases/reaction_capsule_tap.json).
describe('Bubble reaction chips', () => {
  const text = (deleted: boolean): Message => ({
    id: 'm', conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'text', body: deleted ? '' : 'Salut', media_id: null, reply_to_id: null,
    client_id: null, created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: deleted ? '2026-10-20T11:00:00Z' : null,
  })
  function showChips(deleted = false) {
    const toggleReaction = vi.fn()
    const onReactions = vi.fn()
    const reactions = { m: [
      { message_id: 'm', user_id: 'tom', emoji: '👍', created_at: '2026-10-20T10:01:00Z' },
      { message_id: 'm', user_id: 'me', emoji: '❤️', created_at: '2026-10-20T10:02:00Z' },
    ] }
    const session = {
      blocked: new Set(),
      me: ME, savedMedia: new SavedMedia('me'), showOthersStyles: true, showOthersStylesIn: () => true, toggleReaction,
      data: { users: { me: ME, tom: TOM }, messages: {}, members: {}, reactions, conversations: {} },
    } as unknown as Session
    const message = text(deleted)
    const row = { key: 'm', type: 'message' as const, message, mine: false, position: { startsRun: true, endsRun: true, daySeparator: null } }
    const noop = () => {}
    render(Bubble, { props: { row, session, isGroup: false, names: [], quick: [], onReply: noop, onShowPhoto: noop, onJump: noop, onMenu: noop, onReactions, onVoiceError: noop } })
    const chip = (emoji: string) => [...document.querySelectorAll<HTMLButtonElement>('.chip')].find((b) => b.textContent?.includes(emoji))!
    return { toggleReaction, onReactions, chip, message }
  }

  it('puts the same emoji on, or takes mine off, at a click', async () => {
    const { toggleReaction, onReactions, chip } = showChips()
    expect(chip('👍').getAttribute('aria-pressed')).toBe('false')
    expect(chip('❤️').getAttribute('aria-pressed')).toBe('true')
    await fireEvent.click(chip('👍'))
    await fireEvent.click(chip('❤️'))
    expect(toggleReaction.mock.calls).toEqual([['m', '👍'], ['m', '❤️']])
    expect(onReactions).not.toHaveBeenCalled()
  })

  it('opens « Réactions » on a deleted message instead', async () => {
    const { toggleReaction, onReactions, chip, message } = showChips(true)
    await fireEvent.click(chip('👍'))
    expect(toggleReaction).not.toHaveBeenCalled()
    expect(onReactions).toHaveBeenCalledWith(message)
  })

  it('opens « Réactions » at a right click', async () => {
    const { toggleReaction, onReactions, chip, message } = showChips()
    await fireEvent.contextMenu(chip('👍'))
    expect(onReactions).toHaveBeenCalledWith(message)
    expect(toggleReaction).not.toHaveBeenCalled()
  })

  it('opens « Réactions » at a long press, and the click that ends it does not react', async () => {
    vi.useFakeTimers()
    try {
      const { toggleReaction, onReactions, chip, message } = showChips()
      await fireEvent.pointerDown(chip('👍'), { button: 0, clientX: 10, clientY: 10 })
      vi.advanceTimersByTime(500)
      expect(onReactions).toHaveBeenCalledWith(message)
      await fireEvent.pointerUp(chip('👍'))
      await fireEvent.click(chip('👍'))
      expect(toggleReaction).not.toHaveBeenCalled()
      // The next click reacts again.
      await fireEvent.click(chip('👍'))
      expect(toggleReaction).toHaveBeenCalledWith('m', '👍')
    } finally {
      vi.useRealTimers()
    }
  })

  it('reacts at a short press', async () => {
    vi.useFakeTimers()
    try {
      const { toggleReaction, onReactions, chip } = showChips()
      await fireEvent.pointerDown(chip('👍'), { button: 0, clientX: 10, clientY: 10 })
      vi.advanceTimersByTime(200)
      await fireEvent.pointerUp(chip('👍'))
      await fireEvent.click(chip('👍'))
      vi.advanceTimersByTime(1000)
      expect(onReactions).not.toHaveBeenCalled()
      expect(toggleReaction).toHaveBeenCalledWith('m', '👍')
    } finally {
      vi.useRealTimers()
    }
  })
})

// « /traduire » (docs/superpowers/specs/2026-11-04-translate-command-design.md): the server's mark under the bubble,
// the original folded behind « Voir l’original ».
describe('Bubble translation mark', () => {
  const text = (translation: Message['translation']): Message => ({
    id: 't', conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'text', body: 'See you Saturday?', media_id: null, reply_to_id: null,
    client_id: null, created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null, translation,
  })

  it('shows the label, and unfolds then folds the original', async () => {
    show(text({ kind: 'own', from: 'fr', to: 'en', label: '🌐 Traduit du français', original: 'On se voit samedi ?' }))
    expect(document.querySelector('.translation')?.textContent).toContain('🌐 Traduit du français')
    expect(screen.queryByText('On se voit samedi ?')).toBeNull()
    screen.getByRole('button', { name: 'Voir l’original' }).click()
    flushSync()
    expect(screen.getByText('On se voit samedi ?')).toBeTruthy()
    screen.getByRole('button', { name: 'Masquer l’original' }).click()
    flushSync()
    expect(screen.queryByText('On se voit samedi ?')).toBeNull()
  })

  it('a reader\'s translation has no original to show', () => {
    show(text({ kind: 'quoted', from: 'es', to: 'fr', label: '🌐 Traduction du message de Ana, de l’espagnol', original: null }))
    expect(document.querySelector('.translation')?.textContent).toContain('Traduction du message de Ana')
    expect(screen.queryByRole('button', { name: 'Voir l’original' })).toBeNull()
  })

  it('no mark without a translation (an older server) or once deleted', () => {
    show(text(undefined))
    expect(document.querySelector('.translation')).toBeNull()
    cleanup()
    show({ ...text({ kind: 'own', from: 'fr', to: 'en', label: '🌐 Traduit du français', original: 'x' }), deleted_at: '2026-10-20T11:00:00Z' })
    expect(document.querySelector('.translation')).toBeNull()
  })
})

// « Traduction privée »: my translation in place of the text, its label and « Voir l’original » under it.
describe('Bubble private translation', () => {
  const text: Message = {
    id: 'p', conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'text', body: 'See you Saturday?', media_id: null, reply_to_id: null,
    client_id: null, created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null,
  }
  const translation = { to: 'fr', from: 'en', label: '🌐 Traduit de l\'anglais', text: 'On se voit samedi ?' }

  it('shows the translation, then the original and back', () => {
    show(text, { privateTranslations: { p: translation } })
    expect(screen.getByText('On se voit samedi ?')).toBeTruthy()
    expect(screen.queryByText('See you Saturday?')).toBeNull()
    expect(screen.getByTestId('private-translation').textContent).toContain('🌐 Traduit de l\'anglais')
    screen.getByRole('button', { name: 'Voir l’original' }).click()
    flushSync()
    expect(screen.getByText('See you Saturday?')).toBeTruthy()
    expect(screen.queryByText('On se voit samedi ?')).toBeNull()
    screen.getByRole('button', { name: 'Voir la traduction' }).click()
    flushSync()
    expect(screen.getByText('On se voit samedi ?')).toBeTruthy()
  })

  it('replaces the transcript of a voice message', () => {
    const voice: Message = { ...text, kind: 'voice', body: '', media_id: 'v', voice: { duration_ms: 2000, status: 'done', transcript: 'See you Saturday?', summary: null, audio_expired: false } }
    show(voice, { privateTranslations: { p: translation } })
    expect(screen.getByTestId('voice-transcript').textContent).toBe('On se voit samedi ?')
  })

  it('says « 🌐 Traduction… » while it is asked', () => {
    show(text, { translating: { p: true } })
    expect(screen.getByText('🌐 Traduction…')).toBeTruthy()
    expect(screen.getByText('See you Saturday?')).toBeTruthy()
  })
})
