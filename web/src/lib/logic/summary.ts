// « Résumer ce que j'ai raté »: the private AI summary of my unread messages (port of BijeKit's and Android's
// SummaryGate, iPhone SummarySheet). Contract: `POST /conversations/{id}/ai/summary`.

import { ApiError } from '../api/client'
import { AI_NOT_ALLOWED, isAiNotAllowed } from './aiConsent'

/** From this many unread messages at the opening, the conversation offers the summary. */
export const SUMMARY_THRESHOLD = 10

/** `screenLeft`: the conversation went away (another one, the list…), rule F3 of the apps. */
export type SummaryRelease = 'summaryClosed' | 'messageSent' | 'pillDismissed' | 'screenLeft'

/**
 * Read-position hold of the conversation (ruling R1 of the apps). Reading up to the newest message would zero the
 * unread count: the pill would vanish and the summary would get 400. So when the conversation opens with at least
 * 10 unread, that count is frozen for the pill and the panel, and nothing is read until the panel closes, I send a
 * message or I dismiss the pill. Below the threshold, reads go as soon as the count is known, but a later value at
 * or above it (the sync brought a backlog) still starts the hold (R1b). Only a user event releases, for good.
 * Leaving the conversation is one (F3): the newest message shown during the visit is then read, so reading a busy
 * group and going elsewhere clears its unread count, but not past what came on screen.
 */
export class SummaryGate {
  private state: { kind: 'undecided' } | { kind: 'open' } | { kind: 'holding'; unread: number } | { kind: 'released' } = { kind: 'undecided' }
  /** Highest seq that was the newest message while it was on screen. */
  private newestShownSeq: number | null = null

  /** Every value of the conversation's unread count. */
  observed(unread: number): void {
    if (this.state.kind === 'undecided' || this.state.kind === 'open') {
      this.state = unread >= SUMMARY_THRESHOLD ? { kind: 'holding', unread } : { kind: 'open' }
    }
  }

  release(_event: SummaryRelease): void {
    this.state = { kind: 'released' }
  }

  /** The newest message (`seq`) is on screen. */
  newestShown(seq: number): void {
    this.newestShownSeq = Math.max(this.newestShownSeq ?? seq, seq)
  }

  /** The seq to read when the conversation is left: the newest message shown during the visit, once released. */
  get seqToMarkOnLeave(): number | null {
    return this.allowsMarkingSeen ? this.newestShownSeq : null
  }

  get allowsMarkingSeen(): boolean {
    return this.state.kind === 'open' || this.state.kind === 'released'
  }

  /** The unread count frozen at the opening while the pill is offered; null without a pill. */
  get pillUnreadCount(): number | null {
    return this.state.kind === 'holding' ? this.state.unread : null
  }
}

export const SUMMARY_TEXT = {
  pill: 'Résumer ce que j’ai raté',
  dismiss: 'Masquer le résumé',
  title: 'Ce que tu as raté',
  waitingSubtitle: 'Ça peut prendre jusqu’à une minute.',
  footnote: 'Visible uniquement par toi.',
  retry: 'Réessayer',
} as const

export function summaryWaiting(unread: number): string {
  return `Résumé de ${unread} messages non lus…`
}

export function summaryCount(unread: number): string {
  return `${unread} message${unread > 1 ? 's' : ''} non lu${unread > 1 ? 's' : ''}`
}

export interface SummaryProblem {
  title: string
  message: string
  retry: boolean
}

/** What the panel says when the summary fails, as the apps do. */
export function summaryProblem(error: unknown): SummaryProblem {
  if (error instanceof ApiError) {
    if (error.status === 400) return { title: 'Rien à résumer', message: 'Tu as tout lu.', retry: false }
    if (isAiNotAllowed(error)) return { title: 'L’IA n’est pas autorisée ici', message: AI_NOT_ALLOWED, retry: false }
    if (error.code === 'ai_unavailable') return { title: 'L’IA est hors ligne', message: 'La messagerie fonctionne, réessaie le résumé plus tard.', retry: true }
    if (error.code === 'ai_timeout') return { title: 'L’IA a mis trop de temps', message: 'Le modèle est peut-être en train de démarrer.', retry: true }
    if (error.status === 0) return failed('Pas de connexion au serveur.')
    if (error.code === 'not_member') return failed('Tu ne fais plus partie de cette conversation.')
  }
  return failed('Une erreur est survenue. Réessaie.')
}

function failed(message: string): SummaryProblem {
  return { title: 'Résumé impossible', message, retry: true }
}
