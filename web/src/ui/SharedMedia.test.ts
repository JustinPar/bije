// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import SharedMedia from './SharedMedia.svelte'
import type { Session } from '../lib/session.svelte'
import type { LinkPreview, Message, SharedPage, SharedTab, User } from '../lib/api/types'
import { SavedMedia } from '../lib/store/savedMedia.svelte'
import { savedPhotoName } from '../lib/logic/menu'

const ME: User = { id: 'me', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const TOM: User = { id: 'tom', display_name: 'Tom', avatar_media_id: null, kind: 'human' }

const message = (seq: number, fields: Partial<Message>): Message => ({
  id: `m${seq}`, conversation_id: 'c', seq, author_id: 'tom', kind: 'text', body: '', media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-09-28T10:00:00Z', edited_at: null, deleted_at: null, ...fields,
})
const photo = (seq: number, animated = false) =>
  message(seq, { kind: 'image', media_id: `p${seq}`, image: { mime: animated ? 'image/webp' : 'image/jpeg', width: 4, height: 3, animated } })
const card = (url: string, fields: Partial<LinkPreview> = {}): LinkPreview =>
  ({ url, site_name: null, title: null, description: null, image_media_id: null, image_width: null, image_height: null, ...fields })

/** `pages`: what each tab answers, page after page; past the last, an error. */
function setup(pages: Partial<Record<SharedTab, (Message[] | SharedPage | Error)[]>>) {
  const asked: [SharedTab, number | undefined][] = []
  const savedMedia = new SavedMedia('me')
  const shared = vi.fn(async (_conversationId: string, tab: SharedTab, before?: number): Promise<SharedPage> => {
    const answer = pages[tab]?.[asked.filter(([t]) => t === tab).length] ?? new Error('offline')
    asked.push([tab, before])
    if (answer instanceof Error) throw answer
    return Array.isArray(answer) ? { messages: answer } : answer
  })
  const session = { me: ME, data: { users: { me: ME, tom: TOM }, messages: {} }, savedMedia, shared } as unknown as Session
  const onBack = vi.fn()
  render(SharedMedia, { props: { session, conversationId: 'c', backLabel: 'Infos', onBack } })
  return { asked, savedMedia, onBack }
}

const items = () => screen.queryAllByTestId('shared-item')

/** The links of a download asked with `<a download>.click()`, without the navigation jsdom lacks. */
function downloads() {
  const seen: [string, string][] = []
  vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (this: HTMLAnchorElement) {
    seen.push([this.getAttribute('href')!, this.download])
  })
  return seen
}

beforeEach(() => localStorage.clear())
afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('« Médias, liens et fichiers »', () => {
  it('shows the media as thumbnails, GIF and « Déjà enregistrée » marked', async () => {
    const { asked, savedMedia } = setup({ media: [[photo(3, true), photo(2)]] })
    savedMedia.mark('p2')
    await waitFor(() => expect(items()).toHaveLength(2))
    expect(asked).toEqual([['media', undefined]])
    expect(items().map((i) => i.querySelector('img')!.getAttribute('src'))).toEqual(['/media/p3/thumb', '/media/p2/thumb'])
    expect(items()[0].textContent).toContain('GIF')
    expect(items()[0].querySelector('[data-testid="saved-badge"]')).toBeNull()
    expect(items()[1].querySelector('[data-testid="saved-badge"]')!.getAttribute('aria-label')).toBe('Déjà enregistrée')
    expect(items()[1].getAttribute('aria-label')).toBe('Photo, Tom · 28/09/2026, déjà enregistrée')
  })

  it('says when a tab is empty, and offers to retry after a failure', async () => {
    setup({ media: [new Error('offline'), []], links: [[]] })
    await screen.findByRole('alert')
    await fireEvent.click(screen.getByText('Réessayer'))
    await screen.findByText('Aucun média')
    await fireEvent.click(screen.getByTestId('shared-tab.links'))
    await screen.findByText('Aucun lien')
    expect(screen.getByTestId('shared-tab.links').getAttribute('aria-checked')).toBe('true')
    expect(screen.queryByTestId('shared-select')).toBeNull()
  })

  it('asks for older pages from the oldest seq once the end is in view, until a short page', async () => {
    let seen: (entries: { isIntersecting: boolean }[]) => void = () => {}
    vi.stubGlobal('IntersectionObserver', class {
      constructor(callback: typeof seen) { seen = callback }
      observe() {}
      unobserve() {}
      disconnect() {}
    })
    const full = Array.from({ length: 50 }, (_, i) => photo(200 - i))
    const { asked } = setup({ media: [full, [photo(10)]] })
    await waitFor(() => expect(items()).toHaveLength(50))
    seen([{ isIntersecting: true }])
    await waitFor(() => expect(items()).toHaveLength(51))
    expect(asked).toEqual([['media', undefined], ['media', 151]])
    seen([{ isIntersecting: true }])
    expect(asked).toHaveLength(2)
  })

  it('goes on from next_before after a short page of links, until it is null', async () => {
    let seen: (entries: { isIntersecting: boolean }[]) => void = () => {}
    vi.stubGlobal('IntersectionObserver', class {
      constructor(callback: typeof seen) { seen = callback }
      observe() {}
      unobserve() {}
      disconnect() {}
    })
    const link = (seq: number) => message(seq, { body: `https://exemple.fr/${seq}` })
    const { asked: all } = setup({ links: [{ messages: [link(900)], next_before: 400 }, { messages: [], next_before: 120 }, { messages: [link(80)], next_before: null }] })
    const asked = () => all.filter(([t]) => t === 'links')
    await fireEvent.click(screen.getByTestId('shared-tab.links'))
    await waitFor(() => expect(items()).toHaveLength(1))
    seen([{ isIntersecting: true }])
    await waitFor(() => expect(asked()).toHaveLength(2))
    await waitFor(() => {
      seen([{ isIntersecting: true }])
      expect(items()).toHaveLength(2)
    })
    expect(asked()).toEqual([['links', undefined], ['links', 400], ['links', 120]])
    seen([{ isIntersecting: true }])
    expect(asked()).toHaveLength(3)
  })

  it('saves the selected photos one after the other and marks them', async () => {
    const seen = downloads()
    const { savedMedia } = setup({ media: [[photo(3, true), photo(2), photo(1)]] })
    await waitFor(() => expect(items()).toHaveLength(3))
    await fireEvent.click(screen.getByTestId('shared-select'))
    await fireEvent.click(items()[0])
    await fireEvent.click(items()[2])
    expect(items()[0].getAttribute('aria-checked')).toBe('true')
    expect(screen.getByRole('status').textContent).toBe('2 sélectionnés')
    await fireEvent.click(screen.getByTestId('shared-save'))
    await waitFor(() => expect(screen.getByRole('status').textContent).toBe('2 photos enregistrées'))
    const date = new Date('2026-09-28T10:00:00Z')
    expect(seen).toEqual([['/media/p3', savedPhotoName(date, 'image/webp')], ['/media/p1', savedPhotoName(date, 'image/jpeg')]])
    expect([savedMedia.has('p3'), savedMedia.has('p2'), savedMedia.has('p1')]).toEqual([true, false, true])
    expect(items()[0].querySelector('[data-testid="saved-badge"]')).not.toBeNull()
    await fireEvent.click(screen.getByText('Annuler'))
    expect(screen.queryByTestId('shared-selection')).toBeNull()
  })

  it('shows a video among the photos with ▶︎ and its length, plays it in the viewer, saves it as video.mp4', async () => {
    const seen = downloads()
    const video = (seq: number, poster: boolean) =>
      message(seq, { kind: 'video', media_id: `v${seq}`, video: { duration_ms: 42_000, width: 720, height: 1280, size: 1, mime: 'video/mp4', poster } })
    setup({ media: [[video(3, true), video(2, false), photo(1)]] })
    await waitFor(() => expect(items()).toHaveLength(3))
    expect(items()[0].querySelector('img')!.getAttribute('src')).toBe('/media/v3/thumb')
    expect(items()[0].textContent).toContain('0:42')
    expect(items()[0].getAttribute('aria-label')).toBe('Vidéo (0:42), Tom · 28/09/2026')
    expect(items()[1].querySelector('img')).toBeNull()
    await fireEvent.click(items()[0])
    const player = screen.getByTestId('video-player') as HTMLVideoElement
    expect(player.getAttribute('src')).toBe('/media/v3')
    expect(player.getAttribute('poster')).toBe('/media/v3/thumb')
    expect(player.controls).toBe(true)
    expect(player.autoplay).toBe(true)
    expect(screen.getByLabelText('Enregistrer la vidéo').getAttribute('download')).toBe('video.mp4')
    await fireEvent.error(player)
    expect(screen.getByRole('alert').textContent).toBe('Impossible de lire la vidéo.')
    await fireEvent.click(screen.getByLabelText('Fermer'))
    await fireEvent.click(screen.getByTestId('shared-select'))
    await fireEvent.click(items()[1])
    await fireEvent.click(screen.getByTestId('shared-save'))
    await waitFor(() => expect(seen).toEqual([['/media/v2', 'video.mp4']]))
  })

  it('opens a photo in the viewer, whose download marks it', async () => {
    const { savedMedia } = setup({ media: [[photo(2)]] })
    await waitFor(() => expect(items()).toHaveLength(1))
    await fireEvent.click(items()[0])
    const save = screen.getByLabelText('Enregistrer la photo')
    save.addEventListener('click', (e) => e.preventDefault())
    await fireEvent.click(save)
    expect(savedMedia.has('p2')).toBe(true)
  })

  it('lists links with their card or their site, and copies the selected ones', async () => {
    const writeText = vi.fn(async () => {})
    vi.stubGlobal('navigator', { ...navigator, clipboard: { writeText } })
    setup({
      links: [[
        message(5, { body: 'regarde exemple.fr', link_preview: card('https://www.exemple.fr/article', { title: 'Un article', image_media_id: 'i5' }) }),
        message(4, { body: 'et www.autre.fr/page', author_id: 'me' }),
      ]],
    })
    await fireEvent.click(screen.getByTestId('shared-tab.links'))
    await waitFor(() => expect(items()).toHaveLength(2))
    const [first, second] = items() as HTMLAnchorElement[]
    expect([first.getAttribute('href'), first.target, first.rel]).toEqual(['https://www.exemple.fr/article', '_blank', 'noopener noreferrer'])
    expect(first.textContent).toContain('Un article')
    expect(first.querySelector('img')!.getAttribute('src')).toBe('/media/i5/thumb')
    expect(second.getAttribute('href')).toBe('https://www.autre.fr/page')
    expect(second.textContent).toContain('autre.fr')
    expect(second.textContent).toContain('Toi · 28/09/2026')
    await fireEvent.click(screen.getByTestId('shared-select'))
    await fireEvent.click(items()[0])
    await fireEvent.click(items()[1])
    await fireEvent.click(screen.getByTestId('shared-copy'))
    expect(writeText).toHaveBeenCalledWith('https://www.exemple.fr/article\nhttps://www.autre.fr/page')
    await waitFor(() => expect(screen.getByRole('status').textContent).toBe('2 liens copiés'))
  })

  it('downloads a file on a click and marks it « Déjà enregistré »', async () => {
    const file = message(7, { kind: 'file', media_id: 'f7', file: { name: 'rapport.pdf', size: 1_234_567, mime: 'application/pdf' } })
    const { savedMedia } = setup({ files: [[file]] })
    await fireEvent.click(screen.getByTestId('shared-tab.files'))
    await waitFor(() => expect(items()).toHaveLength(1))
    const row = items()[0] as HTMLAnchorElement
    expect([row.getAttribute('href'), row.download]).toEqual(['/media/f7', 'rapport.pdf'])
    expect(row.textContent).toContain('PDF · 1,2 Mo')
    row.addEventListener('click', (e) => e.preventDefault())
    await fireEvent.click(row)
    expect(savedMedia.has('f7')).toBe(true)
    expect(items()[0].querySelector('[data-testid="saved-badge"]')!.getAttribute('aria-label')).toBe('Déjà enregistré')
  })

  it('Escape leaves the selection before the panel', async () => {
    setup({ media: [[photo(1)]] })
    await waitFor(() => expect(items()).toHaveLength(1))
    await fireEvent.click(screen.getByTestId('shared-select'))
    let reachedPanel = false
    const panel = () => (reachedPanel = true)
    window.addEventListener('keydown', panel)
    await fireEvent.keyDown(window, { key: 'Escape' })
    window.removeEventListener('keydown', panel)
    expect(screen.queryByTestId('shared-selection')).toBeNull()
    expect(reachedPanel).toBe(false)
  })
})
