// Reporting a message and accepting the terms of use (#3, docs/superpowers/specs/2026-12-26-report-block-design.md).

import { ApiError } from '../api/client'

/** The server's limit on a report's reason, in characters. */
export const MAX_REPORT_REASON = 500

export const REPORT_TEXT = {
  menu: 'Signaler',
  title: 'Signaler le message',
  intro: 'Le message est transmis à l’exploitant du serveur, qui l’examine sous 24 h.',
  reason: 'Raison (facultatif)',
  placeholder: 'Ce qui ne va pas dans ce message',
  send: 'Signaler',
  cancel: 'Annuler',
  done: 'Merci, le message a été signalé.',
} as const

export const alsoBlockLabel = (name: string) => `Bloquer aussi ${name}`

export const TERMS_TEXT = {
  title: 'Conditions d’utilisation',
  summary: 'Pour utiliser Bije, tu acceptes ses conditions d’utilisation : pas de haine, de harcèlement, de menaces, de contenus sexuels non consentis ou impliquant des mineurs, de contenus illégaux ni de spam. Aucune tolérance : un message signalé est examiné sous 24 h, retiré s’il enfreint les règles, et son auteur peut être exclu. Tu peux signaler un message et bloquer une personne depuis le menu d’un message.',
  read: 'Lire les conditions d’utilisation',
  accept: 'J’accepte',
  checkbox: 'J’accepte les',
  checkboxLink: 'conditions d’utilisation',
  url: '/conditions.html',
} as const

/** Characters as the server counts them (Unicode scalar values), after trimming. */
export function reasonLength(text: string): number {
  return [...text.trim()].length
}

/** The reason sent: trimmed, null when blank. */
export function reportReason(text: string): string | null {
  const trimmed = text.trim()
  return trimmed === '' ? null : trimmed
}

export function reportError(error: unknown): string {
  if (error instanceof ApiError) {
    if (error.status === 0) return 'Signalement impossible. Vérifie ta connexion internet.'
    if (error.code === 'not_found') return 'Ce message n’existe plus.'
    if (error.code === 'not_member') return 'Tu ne fais plus partie de cette conversation.'
    if (error.status === 400) return 'Ce message ne peut pas être signalé.'
  }
  return 'Signalement impossible. Réessaie.'
}

/** The terms are to be accepted: only when the server says so (not loaded yet, or older than the terms: no). */
export function needsTerms(settings: { terms_accepted?: boolean } | null): boolean {
  return settings?.terms_accepted === false
}
