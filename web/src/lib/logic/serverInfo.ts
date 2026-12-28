import { ApiError } from '../api/client'
import type { ServerInfo } from '../api/types'

// The server's appearance (docs/superpowers/specs/2026-12-27-multi-server-design.md, « La pastille d'un serveur »):
// its name, short name, colour and icon, from `GET /server/info`. The web is served by its own server: one server,
// no account list; its administrator changes them in « Mon serveur ».

/** The palette, the same on the server and in every app (contract: `GET /server/info`). */
export const SERVER_PALETTE = [
  { hex: '#2450ff', name: 'Bleu' },
  { hex: '#0f9f6e', name: 'Vert' },
  { hex: '#e8710a', name: 'Orange' },
  { hex: '#7c3aed', name: 'Violet' },
  { hex: '#db2777', name: 'Rose' },
  { hex: '#0891b2', name: 'Turquoise' },
  { hex: '#ca8a04', name: 'Moutarde' },
  { hex: '#475569', name: 'Ardoise' },
] as const

export const NAME_MAX = 60
export const SHORT_NAME_MAX = 12

export const MY_SERVER_TEXT = {
  title: 'Mon serveur',
  logo: 'Logo',
  choosePhoto: 'Choisir une photo',
  removePhoto: 'Retirer',
  name: 'Nom',
  shortName: 'Nom court',
  shortNameHint: 'Dans les filtres et les notifications des apps.',
  color: 'Couleur',
  noColor: 'Aucune',
  preview: 'Chez les membres',
  visibleToAll: 'Ces réglages sont visibles par tous ses membres.',
  save: 'Enregistrer',
  nameEmpty: 'Choisis un nom pour le serveur.',
  nameTooLong: `${NAME_MAX} caractères maximum pour le nom.`,
  shortNameEmpty: 'Choisis un nom court.',
  shortNameTooLong: `${SHORT_NAME_MAX} caractères maximum pour le nom court.`,
  invalidCharacter: 'Le nom contient un caractère invalide.',
  invalid: `Ces réglages ne sont pas valables : un nom de 1 à ${NAME_MAX} caractères, un nom court de 1 à ${SHORT_NAME_MAX}, une couleur de la palette.`,
  forbidden: 'Seul l’administrateur du serveur peut changer ces réglages.',
  unsupported: 'Le serveur ne gère pas encore ces réglages. Réessaie après sa mise à jour.',
} as const

/** The palette colour's French name (the round buttons' `aria-label`), any case; null outside the palette. */
export function paletteColorName(hex: string | null): string | null {
  if (!hex) return null
  return SERVER_PALETTE.find((c) => c.hex === hex.toLowerCase())?.name ?? null
}

/**
 * The server's canonical address (multi-server rule 6, `canonical` of contract/cases/server_color.json): scheme and
 * host in lower case, no path nor final `/`, the port dropped when it is the default one (443 in https, 80 in http).
 * Anything else than an http(s) address is only lower-cased, without its final `/`.
 */
export function canonicalServerAddress(address: string): string {
  try {
    const url = new URL(address.trim())
    if (url.protocol === 'https:' || url.protocol === 'http:') return url.origin
  } catch {
    // Not an address: kept as it is, below.
  }
  return address.trim().toLowerCase().replace(/\/+$/, '')
}

/**
 * A server without a colour gets one from its address: FNV-1a 32-bit of the UTF-8 bytes of its canonical address,
 * modulo 8, in the palette's order (contract/cases/server_color.json).
 */
export function derivedServerColor(address: string): string {
  let hash = 2166136261
  for (const byte of new TextEncoder().encode(canonicalServerAddress(address))) {
    hash ^= byte
    hash = Math.imul(hash, 16777619) >>> 0
  }
  return SERVER_PALETTE[hash % SERVER_PALETTE.length].hex
}

/**
 * The icon as the page shows it: the page allows only its own images (`img-src 'self'`), so an absolute address on
 * another origin (the server knows itself under another name: a proxy, `PUBLIC_URL`) becomes its path on this one.
 */
export function displayedIconUrl(iconUrl: string, pageOrigin: string): string {
  try {
    const url = new URL(iconUrl, pageOrigin)
    if (url.origin !== new URL(pageOrigin).origin) return url.pathname + url.search
  } catch {
    // Not an address: kept as it is.
  }
  return iconUrl
}

export type ServerBadge = { kind: 'image'; url: string } | { kind: 'letter'; letter: string; color: string }

/** The first character as one sees it (an emoji with its modifiers stays whole). */
function firstGrapheme(text: string): string {
  const trimmed = text.trim()
  if (typeof Intl !== 'undefined' && 'Segmenter' in Intl) {
    const first = new Intl.Segmenter('fr', { granularity: 'grapheme' }).segment(trimmed)[Symbol.iterator]().next()
    if (!first.done) return first.value.segment
  }
  return [...trimmed][0] ?? ''
}

/**
 * The badge: the server's icon (by its path when on another origin than `address`, the page's own), else its short
 * name's first letter on its colour (else the address's).
 */
export function serverBadge(info: ServerInfo, address: string): ServerBadge {
  if (info.icon_url) return { kind: 'image', url: displayedIconUrl(info.icon_url, address) }
  const color = paletteColorName(info.color) ? info.color!.toLowerCase() : derivedServerColor(address)
  return { kind: 'letter', letter: firstGrapheme(info.short_name).toLocaleUpperCase('fr'), color }
}

/**
 * A server older than `/server/info` (404, multi-server rule 7): its host without port as name, the host's first label
 * (before the first `.`, 12 characters at most) as short name, no icon, a derived colour.
 */
export function fallbackServerInfo(address: string): ServerInfo {
  let host = address
  try {
    host = new URL(address).hostname
  } catch {
    // Not an address: kept as it is.
  }
  const label = host.split('.')[0] || host
  return { name: host, short_name: [...label].slice(0, SHORT_NAME_MAX).join(''), color: null, icon_url: null, updated_at: new Date(0).toISOString() }
}

function lengthError(text: string, max: number, empty: string, tooLong: string): string | null {
  const trimmed = text.trim()
  if (trimmed === '') return empty
  if ([...trimmed].length > max) return tooLong
  if (/\p{Cc}/u.test(trimmed)) return MY_SERVER_TEXT.invalidCharacter
  return null
}

/** What is wrong with the server's name (the server's rules: 1 to 60 characters, trimmed), null when fine. */
export function serverNameError(name: string): string | null {
  return lengthError(name, NAME_MAX, MY_SERVER_TEXT.nameEmpty, MY_SERVER_TEXT.nameTooLong)
}

/** Same for the short name: 1 to 12 characters. */
export function serverShortNameError(shortName: string): string | null {
  return lengthError(shortName, SHORT_NAME_MAX, MY_SERVER_TEXT.shortNameEmpty, MY_SERVER_TEXT.shortNameTooLong)
}

export interface ServerForm {
  name: string
  short_name: string
  color: string | null
}

/** The body of `PATCH /server/info`: only what changed since `was`, trimmed. */
export function serverInfoChanges(was: ServerInfo, form: ServerForm): Partial<ServerForm> {
  const changes: Partial<ServerForm> = {}
  if (form.name.trim() !== was.name) changes.name = form.name.trim()
  if (form.short_name.trim() !== was.short_name) changes.short_name = form.short_name.trim()
  const color = form.color?.toLowerCase() ?? null
  if (color !== (was.color?.toLowerCase() ?? null)) changes.color = color
  return changes
}

/** French message for a refused change of « Mon serveur ». */
export function serverSettingsError(e: unknown): string {
  if (e instanceof ApiError) {
    if (e.status === 0) return 'Enregistrement impossible. Vérifie ta connexion internet.'
    if (e.status === 403) return MY_SERVER_TEXT.forbidden
    if (e.status === 404) return MY_SERVER_TEXT.unsupported
    if (e.code === 'media_too_large') return 'Cette image est trop lourde (20 Mo au plus).'
    if (e.code === 'media_invalid' || e.message.includes('media')) return 'Cette image n’est pas prise en charge.'
    if (e.status === 400) return MY_SERVER_TEXT.invalid
  }
  return 'Enregistrement impossible. Réessaie plus tard.'
}

/** The tab's title: the server's name (« Bije » until known), the unread count first. */
export function pageTitle(serverName: string | null, unread: number): string {
  const name = serverName ?? 'Bije'
  return unread > 0 ? `(${unread}) ${name}` : name
}

/**
 * `GET /server/info` through `read`: an older server (404) gets its host as name; any other failure gives null (the
 * caller keeps what it knew, or shows « Bije »).
 */
export async function readServerInfo(read: () => Promise<ServerInfo>, address: string): Promise<ServerInfo | null> {
  try {
    return await read()
  } catch (e) {
    return e instanceof ApiError && e.status === 404 ? fallbackServerInfo(address) : null
  }
}
