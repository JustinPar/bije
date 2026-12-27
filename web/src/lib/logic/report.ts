// Reporting a message and accepting the terms of use (#3, docs/superpowers/specs/2026-12-26-report-block-design.md).

import { ApiError } from '../api/client'

/** The server's limit on a report's reason, in characters. */
export const MAX_REPORT_REASON = 500

export const REPORT_TEXT = {
  menu: 'Signaler',
  title: 'Signaler ce message',
  intro: "Le message est transmis à l'exploitant du serveur, qui l'examine sous 24 h.",
  reason: 'Raison (facultatif)',
  placeholder: 'Ce qui ne va pas dans ce message',
  send: 'Signaler',
  cancel: 'Annuler',
  done: 'Merci, le message a été signalé.',
} as const

export const alsoBlockLabel = (name: string) => `Bloquer aussi ${name}`

export const TERMS_TEXT = {
  /** The terms' name, as a link label elsewhere (sign-up, blocked people). */
  title: "Conditions d'utilisation",
  /** The sheet shown until the terms are accepted. */
  welcome: 'Bienvenue sur Bije',
  subtitle: "Avant de commencer, trois règles pour que chacun s'y sente bien.",
  rules: [
    { icon: 'people', title: 'Respecte les autres', detail: 'Pas de haine, de harcèlement ni de menaces.' },
    { icon: 'forbidden', title: "Rien d'illégal ni de choquant", detail: 'Aucun contenu sexuel non consenti, violent ou illégal.' },
    { icon: 'flag', title: 'Signale, bloque', detail: 'Un message signalé est examiné sous 24 h, et son auteur peut être exclu.' },
  ],
  read: "Lire les conditions d'utilisation",
  accept: "J'accepte et je continue",
  checkbox: "J'accepte les",
  checkboxLink: "conditions d'utilisation",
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
