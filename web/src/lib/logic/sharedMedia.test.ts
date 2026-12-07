import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import type { LinkPreview, Message } from '../api/types'
import { byline, copiedText, firstLink, linkHost, nextBefore, savedText, selectionText, sharedLink } from './sharedMedia'

const message = (fields: Partial<Message>): Message => ({
  id: 'm', conversation_id: 'c', seq: 1, author_id: 'tom', kind: 'text', body: '', media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-10-20T10:00:00Z', edited_at: null, deleted_at: null, ...fields,
})

const card = (url: string): LinkPreview =>
  ({ url, site_name: null, title: null, description: null, image_media_id: null, image_width: null, image_height: null })

describe('firstLink', () => {
  // Shared with the other clients: contract/cases/links.json (the first link found, none when it lists none).
  it('is the first link of the shared cases', () => {
    const cases: { input: string; links: { text: string; url: string }[] }[] =
      JSON.parse(readFileSync(new URL('../../../../contract/cases/links.json', import.meta.url), 'utf8'))
    expect(cases.some((c) => c.links.length === 0)).toBe(true)
    for (const { input, links } of cases) expect(firstLink(input), input).toBe(links[0]?.url ?? null)
  })

  it('skips code, in a block or a span', () => {
    expect(firstLink('```\nhttps://code.fr\n```\npuis www.vrai.fr')).toBe('https://www.vrai.fr')
    expect(firstLink('`exemple.fr` et rien')).toBeNull()
  })
})

describe('sharedLink', () => {
  it('is the card’s link, else the first of the text', () => {
    expect(sharedLink(message({ body: 'voir exemple.fr', link_preview: card('https://www.exemple.fr/article') }))).toBe('https://www.exemple.fr/article')
    expect(sharedLink(message({ body: 'voir exemple.fr et autre.fr' }))).toBe('https://exemple.fr')
    expect(sharedLink(message({ body: 'voir exemple.fr', link_preview: null }))).toBe('https://exemple.fr')
  })

  it('never opens a card that is not a web link', () => {
    expect(sharedLink(message({ body: 'voir exemple.fr', link_preview: card('javascript:alert(1)') }))).toBe('https://exemple.fr')
    expect(sharedLink(message({ body: 'rien ici' }))).toBeNull()
  })
})

describe('linkHost', () => {
  it('names the site without www, or gives back what is not a URL', () => {
    expect(linkHost('https://www.exemple.fr/page?x=1')).toBe('exemple.fr')
    expect(linkHost('https://sous.exemple.org')).toBe('sous.exemple.org')
    expect(linkHost('pas une adresse')).toBe('pas une adresse')
  })
})

describe('texts', () => {
  it('says who and when, with the dates of the list', () => {
    const now = new Date('2026-10-20T15:00:00Z')
    expect(byline('Léa', new Date('2026-10-20T08:05:00Z'), now, 'Europe/Paris')).toBe('Léa · 10:05')
    expect(byline('Toi', new Date('2026-10-19T08:05:00Z'), now, 'Europe/Paris')).toBe('Toi · Hier')
    expect(byline('Léa', new Date('2026-09-28T08:05:00Z'), now, 'Europe/Paris')).toBe('Léa · 28/09/2026')
  })

  it('counts the selection', () => {
    expect([0, 1, 2, 12].map(selectionText)).toEqual(['0 sélectionné', '1 sélectionné', '2 sélectionnés', '12 sélectionnés'])
  })

  it('says what was saved, and when some failed', () => {
    expect(savedText('media', 3, 3)).toBe('3 photos enregistrées')
    expect(savedText('media', 1, 1)).toBe('1 photo enregistrée')
    expect(savedText('files', 3, 3)).toBe('3 fichiers enregistrés')
    expect(savedText('files', 1, 1)).toBe('1 fichier enregistré')
    expect(savedText('media', 2, 3)).toBe('2 sur 3 enregistrées')
    expect(savedText('files', 1, 3)).toBe('1 sur 3 enregistré')
  })

  // Shared with the other clients: contract/cases/videos.json (#357).
  it('counts the videos among the media saved (shared cases)', () => {
    const cases: { photos: number; videos: number; saved: number; label: string }[] =
      JSON.parse(readFileSync(new URL('../../../../contract/cases/videos.json', import.meta.url), 'utf8')).saved_texts
    for (const { photos, videos, saved, label } of cases) {
      expect(savedText('media', saved, photos + videos, videos), `${photos} + ${videos}, ${saved}`).toBe(label)
    }
  })

  it('says what was copied', () => {
    expect([1, 3].map(copiedText)).toEqual(['1 lien copié', '3 liens copiés'])
  })
})

describe('nextBefore', () => {
  it("follows the server's next_before, even after a short or empty page", () => {
    expect(nextBefore({ messages: [], next_before: 120 }, 50)).toBe(120)
    expect(nextBefore({ messages: [message({ seq: 300 })], next_before: 140 }, 50)).toBe(140)
    expect(nextBefore({ messages: [message({ seq: 300 })], next_before: null }, 50)).toBeNull()
  })

  it('without it (an older server), a full page goes on from its oldest message', () => {
    expect(nextBefore({ messages: [message({ seq: 9 }), message({ seq: 4 })] }, 2)).toBe(4)
    expect(nextBefore({ messages: [message({ seq: 9 })] }, 2)).toBeNull()
  })
})
