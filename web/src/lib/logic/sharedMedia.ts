// « Médias, liens et fichiers » of a conversation (docs/superpowers/specs/2026-10-20-media-links-files-design.md):
// the tabs, the texts of the selection bar, and the link a row of « Liens » shows.

import type { Message, SharedPage, SharedTab } from '../api/types'
import { listTimestamp } from './dates'
import { isWebUrl } from './linkPreview'
import { parseMarkdown } from './markdown'

export const SHARED_TEXT = {
  row: 'Médias, liens et fichiers',
  select: 'Sélectionner',
  cancel: 'Annuler',
  save: 'Enregistrer',
  copy: 'Copier',
  saving: 'Enregistrement…',
  retry: 'Réessayer',
  error: 'Impossible de charger. Vérifie ta connexion.',
  copyFailed: 'Copie impossible.',
  /** The mark of a photo (or GIF) already saved in this browser. */
  savedPhoto: 'Déjà enregistrée',
  savedFile: 'Déjà enregistré',
} as const

export const SHARED_TABS: readonly { tab: SharedTab; title: string; empty: string }[] = [
  { tab: 'media', title: 'Médias', empty: 'Aucun média' },
  { tab: 'links', title: 'Liens', empty: 'Aucun lien' },
  { tab: 'files', title: 'Fichiers', empty: 'Aucun fichier' },
]

/** Messages asked per page. */
export const SHARED_PAGE_SIZE = 50

/** The `before` of the page after `page`, null at the end. The server says (`next_before`: a page of « Liens » may
 * come back short, even empty, with more to come); without it, an older server, a full page has more. */
export function nextBefore(page: SharedPage, pageSize: number): number | null {
  if (page.next_before !== undefined) return page.next_before
  return page.messages.length < pageSize ? null : (page.messages.at(-1)?.seq ?? null)
}

/** A browser drops downloads started all at once: one item every this many ms. */
export const SAVE_INTERVAL_MS = 200

/** The first link of a text, by the bubbles' rules (contract/cases/links.json): code left out, schemeless links in. */
export function firstLink(text: string): string | null {
  for (const block of parseMarkdown(text).blocks) {
    if (block.kind === 'codeBlock') continue
    for (const span of block.spans) if (span.link !== null) return span.link
  }
  return null
}

/** The link a row of « Liens » shows and opens: its card's, else the text's first; null without a web link. */
export function sharedLink(message: Message): string | null {
  const card = message.link_preview?.url
  return card && isWebUrl(card) ? card : firstLink(message.body)
}

/** « exemple.fr » for `https://www.exemple.fr/page`: the row's title when the card has none (as on the card). */
export function linkHost(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, '')
  } catch {
    return url
  }
}

/** Under an item: « Léa · Hier », « Toi · 28/09/2026 » (the conversation list's dates). */
export function byline(author: string, date: Date, now: Date, timeZone?: string): string {
  return `${author} · ${listTimestamp(date, now, timeZone)}`
}

/** The selection bar: « 0 sélectionné », « 1 sélectionné », « 3 sélectionnés ». */
export function selectionText(count: number): string {
  return `${count} sélectionné${count > 1 ? 's' : ''}`
}

/**
 * After « Enregistrer »: « 3 photos enregistrées », « 2 vidéos enregistrées », « 3 médias enregistrés » (a mix, #357),
 * « 1 fichier enregistré »; « 2 sur 3 enregistrées » when some failed (« enregistrés » for a mix or files).
 * `videos`: how many of the `total` chosen in « Médias » are videos.
 */
export function savedText(tab: 'media' | 'files', saved: number, total: number, videos = 0): string {
  const mixed = tab === 'media' && videos > 0 && videos < total
  const ending = tab === 'media' && !mixed ? 'e' : ''
  const plural = (n: number) => (n > 1 ? 's' : '')
  if (saved < total) return `${saved} sur ${total} enregistré${ending}${plural(saved)}`
  const noun = tab === 'files' ? 'fichier' : mixed ? 'média' : videos > 0 ? 'vidéo' : 'photo'
  return `${saved} ${noun}${plural(saved)} enregistré${ending}${plural(saved)}`
}

/** After « Copier »: « 1 lien copié », « 3 liens copiés ». */
export function copiedText(count: number): string {
  const s = count > 1 ? 's' : ''
  return `${count} lien${s} copié${s}`
}
