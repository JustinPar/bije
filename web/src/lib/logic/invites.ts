// Réglages → « Inviter quelqu'un » (docs/superpowers/specs/2026-12-27-one-click-server-design.md §4): a link for one
// person or several, valid 7 days, and my invitations still running, each with « Copier » and « Retirer ».
// The texts are the iPhone's and Android's, to the character.

import { ApiError } from '../api/client'
import type { Invite } from '../api/types'
import { calendarDay } from './dates'

export const INVITE_TEXT = {
  title: "Inviter quelqu'un",
  help: "Le lien est valable 7 jours. Toute personne qui l'a peut créer un compte sur ce serveur.",
  create: 'Créer le lien',
  copied: 'Lien copié',
  running: 'Invitations en cours',
  copy: 'Copier',
  revoke: 'Retirer',
  none: 'Aucune invitation en cours.',
  tooMany: 'Tu as déjà 20 invitations en cours. Retires-en une.',
  unsupported: 'Ton serveur ne propose pas encore les invitations.',
  failed: 'Action impossible. Vérifie ta connexion internet.',
  copyFailed: 'Copie impossible. Sélectionne le lien pour le copier.',
} as const

/** « Une personne » = 1 sign-up, « Plusieurs personnes » = 10; the server's default of 7 days for both. */
export const INVITE_CHOICES = [
  { label: 'Une personne', uses: 1 },
  { label: 'Plusieurs personnes', uses: 10 },
] as const

const shortDates = new Map<string, Intl.DateTimeFormat>()

function shortDateFormat(withYear: boolean, timeZone?: string): Intl.DateTimeFormat {
  const key = `${withYear ? 'y' : ''}|${timeZone ?? ''}`
  let format = shortDates.get(key)
  if (!format) {
    format = new Intl.DateTimeFormat('fr-FR', { day: 'numeric', month: 'long', ...(withYear ? { year: 'numeric' } : {}), timeZone })
    shortDates.set(key, format)
  }
  return format
}

/** "3 janvier", or "3 janvier 2027" when the year is not the current one: the iPhone's and Android's rule. */
function shortDate(date: Date, now: Date, timeZone?: string): string {
  const withYear = calendarDay(date, timeZone).year !== calendarDay(now, timeZone).year
  return shortDateFormat(withYear, timeZone).format(date)
}

/** "10 inscriptions restantes · jusqu'au 3 janvier" */
export function inviteLine(invite: Invite, now: Date = new Date(), timeZone?: string): string {
  const n = invite.uses_left
  const left = n > 1 ? `${n} inscriptions restantes` : `${n} inscription restante`
  return `${left} · jusqu'au ${shortDate(new Date(invite.expires_at), now, timeZone)}`
}

/** The new invitation first, as the server lists them (most recent first). */
export function withInvite(list: readonly Invite[], invite: Invite): Invite[] {
  return [invite, ...list.filter((i) => i.code !== invite.code)]
}

export function withoutInvite(list: readonly Invite[], code: string): Invite[] {
  return list.filter((i) => i.code !== code)
}

/** What went wrong listing or creating: the 20-invitation limit, a server older than invitations (404), else the network. */
export function inviteError(error: unknown): string {
  if (error instanceof ApiError) {
    if (error.code === 'bad_request' && /too many/i.test(error.message)) return INVITE_TEXT.tooMany
    if (error.status === 404) return INVITE_TEXT.unsupported
  }
  return INVITE_TEXT.failed
}
