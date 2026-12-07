// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/svelte'
import { tick } from 'svelte'
import Composer from './Composer.svelte'
import { emojiUsage, loadEmojis } from '../lib/logic/emoji'
import type { VideoInfo } from './video'

// The browser's reading of a video (a hidden <video>), which jsdom cannot do: each test says what it reads.
const videoReading = vi.hoisted(() => ({ next: null as Promise<VideoInfo> | null }))
vi.mock('./video', () => ({
  readVideo: () => videoReading.next ?? Promise.resolve({ durationMs: null, width: 0, height: 0, poster: null }),
}))

afterEach(cleanup)

type Editing = { text: string; preview: string; allowsEmpty: boolean } | null

function setup(reply: { author: string; text: string } | null = null,
  { names = ['ia', 'Léa', 'Lucas', 'Tom'], editing = null, suggestion = null, onBijou, onVideo = vi.fn(async () => true), onFileError = vi.fn() }:
    { names?: string[]; editing?: Editing; suggestion?: string | null; onBijou?: () => void; onVideo?: (file: File, video: VideoInfo, caption: string) => Promise<boolean>; onFileError?: (m: string) => void } = {}) {
  const onSend = vi.fn()
  const onCancelReply = vi.fn()
  const onCancelEdit = vi.fn()
  const onDismissSuggestion = vi.fn()
  const onDraftEmpty = vi.fn()
  render(Composer, {
    props: {
      names, botNames: [], reply, editing, suggestion, onDismissSuggestion, onDraftEmpty,
      onSend, onPhoto: async () => true, onGif: () => {}, onPoll: () => {}, onBijou, onFile: async () => true, onVideo, onFileError, onVoice: () => {},
      onVoiceError: () => {}, onTyping: () => {}, onCancelReply, onCancelEdit,
    },
  })
  const field = screen.getByTestId('composer') as HTMLTextAreaElement
  return { field, onSend, onCancelReply, onCancelEdit, onDismissSuggestion, onDraftEmpty, onVideo, onFileError }
}

async function type(field: HTMLTextAreaElement, value: string) {
  await fireEvent.input(field, { target: { value } })
}

const rows = () => screen.queryAllByRole('option')
const selected = () => rows().find((row) => row.getAttribute('aria-selected') === 'true')?.textContent

describe('Composer « @ » list keys (#159)', () => {
  it('selects the first row, and again when the list changes', async () => {
    const { field } = setup()
    await type(field, 'Salut @')
    expect(rows().map((row) => row.textContent)).toEqual(['@Léa', '@Lucas', '@Tom', '✨ IA (1) ▸'])
    expect(selected()).toBe('@Léa')
    await fireEvent.keyDown(field, { key: 'ArrowDown' })
    expect(selected()).toBe('@Lucas')
    await type(field, 'Salut @L')
    expect(selected()).toBe('@Léa')
    expect(field.getAttribute('aria-activedescendant')).toMatch(/-0$/)
  })

  it('moves with the arrows, in a loop', async () => {
    const { field } = setup()
    await type(field, '@L')
    await fireEvent.keyDown(field, { key: 'ArrowUp' })
    expect(selected()).toBe('@Lucas')
    await fireEvent.keyDown(field, { key: 'ArrowDown' })
    expect(selected()).toBe('@Léa')
  })

  it('completes with Tab or Entrée, without sending', async () => {
    const { field, onSend } = setup()
    await type(field, 'Salut @L')
    await fireEvent.keyDown(field, { key: 'ArrowDown' })
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(field.value).toBe('Salut @Lucas ')
    expect(onSend).not.toHaveBeenCalled()
    await type(field, 'Salut @Lucas et @T')
    await fireEvent.keyDown(field, { key: 'Tab' })
    expect(field.value).toBe('Salut @Lucas et @Tom ')
    expect(rows()).toHaveLength(0)
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onSend).toHaveBeenCalledWith('Salut @Lucas et @Tom ')
  })

  it('leaves Shift + Entrée and a composition to the field', async () => {
    const { field, onSend } = setup()
    await type(field, '@L')
    expect(await fireEvent.keyDown(field, { key: 'Enter', shiftKey: true })).toBe(true)
    expect(await fireEvent.keyDown(field, { key: 'Enter', isComposing: true })).toBe(true)
    expect(field.value).toBe('@L')
    expect(onSend).not.toHaveBeenCalled()
  })

  it('closes on Échap for this « @ » only, leaving the reply alone', async () => {
    const { field, onCancelReply } = setup({ author: 'Léa', text: 'Coucou' })
    await type(field, '@L')
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(rows()).toHaveLength(0)
    expect(onCancelReply).not.toHaveBeenCalled()
    await type(field, '@Lu')
    expect(rows()).toHaveLength(0)
    await type(field, '@Lu @')
    expect(rows()).toHaveLength(4)
    await fireEvent.keyDown(field, { key: 'Escape' })
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(onCancelReply).toHaveBeenCalledOnce()
  })

  it('selects on hover and completes on click', async () => {
    const { field } = setup()
    await type(field, '@')
    await fireEvent.pointerMove(rows()[2])
    expect(selected()).toBe('@Tom')
    await fireEvent.click(rows()[1])
    expect(field.value).toBe('@Lucas ')
  })

  // The AI personas fold under « IA (n) » (#148): Tab or Entrée on that row unfolds them and keeps it selected.
  it('unfolds the AI row from the keyboard, then completes a persona', async () => {
    const { field, onSend } = setup()
    await type(field, '@')
    await fireEvent.keyDown(field, { key: 'ArrowUp' })
    expect(selected()).toBe('✨ IA (1) ▸')
    expect(rows()[3].getAttribute('aria-label')).toBe('IA (1), repliées')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(rows().map((row) => row.textContent)).toEqual(['@Léa', '@Lucas', '@Tom', '✨ IA (1) ▾', '@ia'])
    expect(selected()).toBe('✨ IA (1) ▾')
    await fireEvent.keyDown(field, { key: 'ArrowDown' })
    await fireEvent.keyDown(field, { key: 'Tab' })
    expect(field.value).toBe('@ia ')
    expect(onSend).not.toHaveBeenCalled()
  })

  it('unfolds and folds the AI row on click', async () => {
    const { field } = setup()
    await type(field, '@')
    await fireEvent.click(rows()[3])
    expect(rows()).toHaveLength(5)
    await fireEvent.click(rows()[3])
    expect(rows()).toHaveLength(4)
    expect(field.value).toBe('@')
  })
})

describe('Composer « :nom » emoji list (#160)', () => {
  beforeEach(() => localStorage.clear())

  /** Types, then waits for the emoji list fetched on the first « : ». */
  async function typeEmoji(field: HTMLTextAreaElement, value: string) {
    await type(field, value)
    await loadEmojis()
    await tick()
  }

  it('opens in a private conversation, the first row selected', async () => {
    const { field } = setup(null, { names: [] })
    await typeEmoji(field, 'Salut :jo')
    expect(screen.getByTestId('emoji-menu')).toBeTruthy()
    expect(selected()).toBe('😂:joy:')
    expect(rows()[0].getAttribute('aria-label')).toBe('😂 :joy:')
    expect(field.getAttribute('aria-activedescendant')).toMatch(/-0$/)
    await type(field, 'Salut :jo ')
    expect(rows()).toHaveLength(0)
  })

  it('completes the selected row with Entrée or Tab, without sending, and counts it', async () => {
    const { field, onSend } = setup()
    await typeEmoji(field, 'Bravo :feu')
    await fireEvent.keyDown(field, { key: 'ArrowDown' })
    expect(selected()).toBe('🌿:herb:')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(field.value).toBe('Bravo 🌿 ')
    expect(onSend).not.toHaveBeenCalled()
    expect(emojiUsage()).toEqual({ '🌿': 1 })
    await typeEmoji(field, 'Bravo 🌿 :feu')
    // The count moves 🌿 up.
    expect(selected()).toBe('🌿:herb:')
    await fireEvent.keyDown(field, { key: 'ArrowUp' })
    await fireEvent.keyDown(field, { key: 'Tab' })
    expect(field.value).not.toContain(':feu')
    expect(rows()).toHaveLength(0)
  })

  it('closes on Échap for this « : » only, leaving the reply alone', async () => {
    const { field, onCancelReply } = setup({ author: 'Léa', text: 'Coucou' })
    await typeEmoji(field, ':coeur')
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(rows()).toHaveLength(0)
    expect(onCancelReply).not.toHaveBeenCalled()
    await typeEmoji(field, ':coeurs')
    expect(rows()).toHaveLength(0)
    await typeEmoji(field, ':coeurs :co')
    expect(rows().length).toBeGreaterThan(0)
  })

  it('selects on hover and completes on click', async () => {
    const { field } = setup()
    await typeEmoji(field, ':coeur')
    await fireEvent.pointerMove(rows()[1])
    expect(selected()).toBe(rows()[1].textContent)
    await fireEvent.click(rows()[0])
    expect(field.value).toBe('❤️ ')
  })

  it('works while editing a message, Entrée completing instead of saving', async () => {
    const { field, onSend } = setup(null, { editing: { text: 'Merci', preview: 'Merci', allowsEmpty: false } })
    await typeEmoji(field, 'Merci :pray')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(field.value).toBe('Merci 🙏 ')
    expect(onSend).not.toHaveBeenCalled()
  })

  it('leaves 10:30 and :) as text', async () => {
    const { field, onSend } = setup()
    await typeEmoji(field, 'à 10:30 :)')
    expect(rows()).toHaveLength(0)
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onSend).toHaveBeenCalledWith('à 10:30 :)')
  })
})

describe('Composer « + » menu', () => {
  it('offers « Bijou » next to « Sondage » and calls it', async () => {
    const onBijou = vi.fn()
    setup(null, { onBijou })
    await fireEvent.click(screen.getByLabelText('Joindre une photo, une vidéo ou un fichier'))
    const items = screen.getAllByRole('menuitem').map((item) => item.textContent?.trim())
    expect(items).toEqual(['Photo ou vidéo…', 'GIF', 'Fichier…', 'Sondage', 'Bijou'])
    await fireEvent.click(screen.getByRole('menuitem', { name: 'Bijou' }))
    expect(onBijou).toHaveBeenCalledTimes(1)
    expect(screen.queryByRole('menu')).toBeNull()
  })

  it('has no « Bijou » where it cannot be made', async () => {
    setup()
    await fireEvent.click(screen.getByLabelText('Joindre une photo, une vidéo ou un fichier'))
    expect(screen.queryByRole('menuitem', { name: 'Bijou' })).toBeNull()
  })
})

describe('Composer videos', () => {
  const mp4 = (size = 5, name = 'clip.mp4', type = 'video/mp4') => new File([new Uint8Array(size)], name, { type })
  const choose = async (file: File) => {
    const picker = screen.getByTestId('photo-picker') as HTMLInputElement
    Object.defineProperty(picker, 'files', { value: [file], configurable: true })
    await fireEvent.change(picker)
  }

  it('« Photo ou vidéo… » takes MP4 and MOV', () => {
    setup()
    expect(screen.getByTestId('photo-picker').getAttribute('accept')).toBe('image/*,video/mp4,video/quicktime,.heic,.heif,.mov,.mp4,.m4v')
  })

  it('a chosen MP4 waits above the field with its length, « Envoyer » waiting for its reading, then leaves with its caption', async () => {
    let read!: (info: VideoInfo) => void
    videoReading.next = new Promise((resolve) => (read = resolve))
    const { field, onVideo } = setup()
    const file = mp4()
    await choose(file)
    expect(screen.getByTestId('pending-video')).toBeTruthy()
    const send = screen.getByRole('button', { name: 'Envoyer' }) as HTMLButtonElement
    expect(send.disabled).toBe(true)
    const info = { durationMs: 42_000, width: 720, height: 1280, poster: null }
    read(info)
    await tick()
    await tick()
    expect(screen.getByTestId('pending-video').getAttribute('aria-label')).toBe('Vidéo à envoyer, 0:42')
    expect(screen.getByTestId('pending-video').textContent).toContain('0:42')
    expect(send.disabled).toBe(false)
    await type(field, 'Jules')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onVideo).toHaveBeenCalledWith(file, info, 'Jules')
    await tick()
    expect(screen.queryByTestId('pending-video')).toBeNull()
    expect(field.value).toBe('')
    videoReading.next = null
  })

  it('a video the browser cannot read waits without a length; ✕ takes it away', async () => {
    setup()
    await choose(mp4(5, 'clip.mov', 'video/quicktime'))
    await tick()
    expect(screen.getByTestId('pending-video').getAttribute('aria-label')).toBe('Vidéo à envoyer')
    await fireEvent.click(screen.getByRole('button', { name: 'Retirer la vidéo' }))
    expect(screen.queryByTestId('pending-video')).toBeNull()
  })

  it('refuses another type of video, a video too heavy, a video too long', async () => {
    const { onFileError } = setup()
    await choose(mp4(5, 'clip.webm', 'video/webm'))
    expect(onFileError).toHaveBeenLastCalledWith('Seuls les MP4 et les MOV peuvent être envoyés comme vidéo. Envoie-la comme fichier.')
    const heavy = mp4(1)
    Object.defineProperty(heavy, 'size', { value: 100_000_001 })
    await choose(heavy)
    expect(onFileError).toHaveBeenLastCalledWith('Cette vidéo est trop lourde : 100 Mo au plus.')
    expect(screen.queryByTestId('pending-video')).toBeNull()
    videoReading.next = Promise.resolve({ durationMs: 305_001, width: 1, height: 1, poster: null })
    await choose(mp4())
    await tick()
    await tick()
    expect(onFileError).toHaveBeenLastCalledWith('Cette vidéo est trop longue : 5 minutes au plus.')
    expect(screen.queryByTestId('pending-video')).toBeNull()
    videoReading.next = null
  })

  it('one item waits at a time: a photo replaces the video', async () => {
    setup()
    await choose(mp4())
    await tick()
    URL.createObjectURL ??= () => 'blob:x'
    await choose(new File(['x'], 'a.png', { type: 'image/png' }))
    expect(screen.queryByTestId('pending-video')).toBeNull()
    expect(screen.getByTestId('pending-photo')).toBeTruthy()
  })
})

describe('Composer reply suggestion (#217)', () => {
  it('shows the suggestion as the placeholder of the empty field', () => {
    const { field } = setup(null, { suggestion: 'Oui !' })
    expect(field.placeholder).toBe('Oui !')
  })

  it('keeps « Message » without a suggestion', () => {
    const { field } = setup()
    expect(field.placeholder).toBe('Message')
  })

  it('takes the suggestion with Tab, caret at the end, without sending', async () => {
    const { field, onSend } = setup(null, { suggestion: 'Oui !' })
    expect(await fireEvent.keyDown(field, { key: 'Tab' })).toBe(false)
    expect(field.value).toBe('Oui !')
    await tick()
    expect(field.selectionStart).toBe(5)
    expect(field.selectionEnd).toBe(5)
    expect(onSend).not.toHaveBeenCalled()
  })

  it('leaves Tab alone with text in the field, or with Shift', async () => {
    const { field } = setup(null, { suggestion: 'Oui !' })
    expect(await fireEvent.keyDown(field, { key: 'Tab', shiftKey: true })).toBe(true)
    expect(field.value).toBe('')
    await type(field, 'Bon')
    expect(await fireEvent.keyDown(field, { key: 'Tab' })).toBe(true)
    expect(field.value).toBe('Bon')
  })

  it('dismisses it once something is typed', async () => {
    const { field, onDismissSuggestion } = setup(null, { suggestion: 'Oui !' })
    await type(field, 'B')
    expect(onDismissSuggestion).toHaveBeenCalled()
  })

  it('dismisses a pending one too: any input that fills the field', async () => {
    const { field, onDismissSuggestion } = setup()
    await type(field, 'B')
    expect(onDismissSuggestion).toHaveBeenCalled()
  })

  it('tells whether the draft is empty', async () => {
    const { field, onDraftEmpty } = setup()
    expect(onDraftEmpty).toHaveBeenLastCalledWith(true)
    await type(field, 'B')
    expect(onDraftEmpty).toHaveBeenLastCalledWith(false)
    await type(field, '')
    expect(onDraftEmpty).toHaveBeenLastCalledWith(true)
  })

  it('drops the suggestion on Échap before the reply', async () => {
    const { field, onDismissSuggestion, onCancelReply } = setup({ author: 'Léa', text: 'Coucou' }, { suggestion: 'Oui !' })
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(onDismissSuggestion).toHaveBeenCalledOnce()
    expect(onCancelReply).not.toHaveBeenCalled()
  })

  it('cancels the reply on Échap without a suggestion', async () => {
    const { field, onDismissSuggestion, onCancelReply } = setup({ author: 'Léa', text: 'Coucou' })
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(onCancelReply).toHaveBeenCalledOnce()
    expect(onDismissSuggestion).not.toHaveBeenCalled()
  })

  it('gives Tab to an open « @ » list first', async () => {
    const { field } = setup(null, { suggestion: 'Oui !' })
    await type(field, '@T')
    await fireEvent.keyDown(field, { key: 'Tab' })
    expect(field.value).toBe('@Tom ')
  })
})

describe('Composer reply suggestion with a file waiting (#217)', () => {
  it('is neither shown nor taken while a file waits, and comes back once it is removed', async () => {
    const { field, onDraftEmpty } = setup(null, { suggestion: 'Oui !' })
    const picker = screen.getByTestId('file-picker') as HTMLInputElement
    const file = new File(['pdf'], 'devis.pdf', { type: 'application/pdf' })
    Object.defineProperty(picker, 'files', { value: [file], configurable: true })
    await fireEvent.change(picker)
    expect(screen.getByTestId('pending-file')).toBeTruthy()
    expect(field.placeholder).toBe('Message')
    expect(onDraftEmpty).toHaveBeenLastCalledWith(false)
    await fireEvent.keyDown(field, { key: 'Tab' })
    expect(field.value).toBe('')
    await fireEvent.click(screen.getByRole('button', { name: 'Retirer le fichier' }))
    expect(onDraftEmpty).toHaveBeenLastCalledWith(true)
    expect(field.placeholder).toBe('Oui !')
  })
})

describe('Composer reply suggestion in an edit (#217)', () => {
  it('is neither shown nor taken, and Échap still ends the edit', async () => {
    const { field, onCancelEdit, onDismissSuggestion } = setup(null, {
      suggestion: 'Oui !', editing: { text: '', preview: 'Photo', allowsEmpty: true },
    })
    expect(field.placeholder).toBe('Message')
    await fireEvent.keyDown(field, { key: 'Tab' })
    expect(field.value).toBe('')
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(onCancelEdit).toHaveBeenCalledOnce()
    expect(onDismissSuggestion).not.toHaveBeenCalled()
  })
})

describe('Composer « / » commands (#267)', () => {
  const commands = [
    { name: 'qui', usage: '[question]', description: 'Tire quelqu’un au sort dans la conversation', kind: 'server' as const },
    { name: 'rappel', usage: '<délai> <texte>', description: 'Fait revenir ce message dans la conversation plus tard', kind: 'server' as const, aliases: ['remind'] },
    { name: 'rappelperso', usage: '<quand> <texte>', description: 'Rappel pour toi seul', kind: 'app' as const },
    { name: 'rappelatous', usage: '<quand> <texte>', description: 'Ta demande visible de tous', kind: 'server' as const },
    { name: 'sondage', usage: '[question]', description: 'Crée un sondage', kind: 'app' as const },
    { name: 'bijou', usage: '[titre]', description: 'Crée un Bijou', kind: 'app' as const },
  ]

  function setupCommands(list = commands) {
    const onSend = vi.fn()
    const onShortcut = vi.fn()
    const onReminder = vi.fn()
    const onCancelReply = vi.fn()
    render(Composer, {
      props: {
        names: ['Léa'], botNames: [], reply: { author: 'Léa', text: 'Coucou' }, editing: null, commands: list, onShortcut, onReminder,
        onSend, onPhoto: async () => true, onGif: () => {}, onPoll: () => {}, onFile: async () => true, onVideo: async () => true, onFileError: () => {}, onVoice: () => {},
        onVoiceError: () => {}, onTyping: () => {}, onCancelReply, onCancelEdit: () => {},
      },
    })
    return { field: screen.getByTestId('composer') as HTMLTextAreaElement, onSend, onShortcut, onReminder, onCancelReply }
  }

  it('lists the commands, filtered by the start of the name', async () => {
    const { field } = setupCommands()
    await type(field, '/')
    expect(screen.getByTestId('command-menu')).toBeTruthy()
    expect(rows().map((row) => row.getAttribute('aria-label'))).toEqual([
      '/qui [question], Tire quelqu’un au sort dans la conversation',
      '/rappel <délai> <texte>, Fait revenir ce message dans la conversation plus tard',
      '/rappelperso <quand> <texte>, Rappel pour toi seul',
      '/rappelatous <quand> <texte>, Ta demande visible de tous',
      '/sondage [question], Crée un sondage',
      '/bijou [titre], Crée un Bijou',
    ])
    await type(field, '/RA')
    expect(rows()).toHaveLength(3)
    await type(field, '/ra ')
    expect(rows()).toHaveLength(0)
  })

  it('completes with the arrows and Entrée, without sending', async () => {
    const { field, onSend } = setupCommands()
    await type(field, '/')
    await fireEvent.keyDown(field, { key: 'ArrowDown' })
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(field.value).toBe('/rappel ')
    expect(onSend).not.toHaveBeenCalled()
    expect(rows()).toHaveLength(0)
  })

  it('closes on Échap, leaving the reply alone', async () => {
    const { field, onCancelReply } = setupCommands()
    await type(field, '/s')
    await fireEvent.keyDown(field, { key: 'Escape' })
    expect(rows()).toHaveLength(0)
    expect(onCancelReply).not.toHaveBeenCalled()
    await type(field, '/so')
    expect(rows()).toHaveLength(0)
    await type(field, '')
    await type(field, '/')
    expect(rows()).toHaveLength(6)
  })

  it('opens the shortcuts instead of sending them', async () => {
    const { field, onSend, onShortcut } = setupCommands()
    await type(field, '/Sondage On mange où ?')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onShortcut).toHaveBeenCalledWith('sondage', 'On mange où ?', '/Sondage On mange où ?')
    expect(onSend).not.toHaveBeenCalled()
    expect(field.value).toBe('')
  })

  it('opens a shortcut written anywhere, and sends the hidden reminders apart (#285, #319)', async () => {
    const { field, onSend, onShortcut, onReminder } = setupCommands()
    // Typed to the end (the menu, open on « /sondage », takes Entrée until a space).
    await type(field, 'Qui vient samedi ? /sondage ')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onShortcut).toHaveBeenCalledWith('sondage', 'Qui vient samedi ?', 'Qui vient samedi ? /sondage ')
    for (const text of ['/rappel demain Pain', '/rappelperso lundi Plombier']) {
      await type(field, text)
      await fireEvent.keyDown(field, { key: 'Enter' })
    }
    expect(onReminder.mock.calls.map((call) => call[0])).toEqual(['/rappel demain Pain', '/rappelperso lundi Plombier'])
    await type(field, '/rappelatous 2h Gâteau')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onSend).toHaveBeenCalledWith('/rappelatous 2h Gâteau')
  })

  it('opens the menu on a « / » word in the middle of the text, without the reminders', async () => {
    const { field } = setupCommands()
    await type(field, 'À /')
    expect(rows().map((row) => row.getAttribute('aria-label')?.split(' ')[0])).toEqual(['/qui', '/sondage', '/bijou'])
  })

  it('sends server commands and unknown ones as text', async () => {
    const { field, onSend, onShortcut } = setupCommands()
    for (const text of ['/qui fait la vaisselle ?', '/etc/hosts']) {
      await type(field, text)
      await fireEvent.keyDown(field, { key: 'Enter' })
    }
    expect(onSend.mock.calls.map((call) => call[0])).toEqual(['/qui fait la vaisselle ?', '/etc/hosts'])
    expect(onShortcut).not.toHaveBeenCalled()
  })

  it('opens no menu without the list (an older server), but still opens the shortcuts', async () => {
    const { field, onSend, onShortcut } = setupCommands([])
    await type(field, '/')
    expect(rows()).toHaveLength(0)
    await type(field, '/bijou Apéro')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onShortcut).toHaveBeenCalledWith('bijou', 'Apéro', '/bijou Apéro')
    await type(field, '/qui')
    await fireEvent.keyDown(field, { key: 'Enter' })
    expect(onSend).toHaveBeenCalledWith('/qui')
  })

  it('restores a refused command only into an empty field', async () => {
    const { component } = render(Composer, {
      props: {
        names: [], reply: null, editing: null, commands, onSend: () => {}, onPhoto: async () => true, onGif: () => {}, onPoll: () => {},
        onFile: async () => true, onVideo: async () => true, onFileError: () => {}, onVoice: () => {}, onVoiceError: () => {}, onTyping: () => {}, onCancelReply: () => {}, onCancelEdit: () => {},
      },
    })
    const field = screen.getByTestId('composer') as HTMLTextAreaElement
    await type(field, 'Un brouillon')
    expect(component.restore('/rappel 2h')).toBe(false)
    expect(field.value).toBe('Un brouillon')
    await type(field, '')
    expect(component.restore('/rappel 2h')).toBe(true)
    await tick()
    expect(field.value).toBe('/rappel 2h')
  })
})
