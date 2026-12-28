// « Demander à l'IA » in the search (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md): a row at the top
// of the search results, then a card in its place: the wait, the answer with the messages it rests on, or what went
// wrong. The answer is for me alone, from my own messages.

import { ApiError } from '../api/client'
import { AI_NOT_ALLOWED, isAiNotAllowed } from './aiConsent'
import type { AskAnswer, Message } from '../api/types'
import { resultLine, type ResultLine, type SearchPhase } from './messageSearch'
import { messagePreview } from './text'

export const ASK_TEXT = {
  row: 'Demander à l’IA',
  waiting: 'L’IA cherche dans tes messages…',
  sources: 'Sources',
  privacy: 'Réponse privée, d’après tes messages : l’IA peut se tromper.',
  partial: 'Cherché seulement dans les groupes que l’IA peut lire.',
  retry: 'Réessayer',
} as const

/** Below this many characters (spaces trimmed) there is no row, as for the message search. */
export const ASK_MIN_CHARS = 2
/** The server's limit. */
export const ASK_MAX_CHARS = 300

/** The question sent: trimmed, 2 characters at least (else null), cut at 300. */
export function askQuestion(text: string): string | null {
  const chars = [...text.trim()]
  if (chars.length < ASK_MIN_CHARS) return null
  return chars.slice(0, ASK_MAX_CHARS).join('').trim()
}

/** 403 `ai_cloud_disabled`, 503, 504 (or the browser giving up), 429, 404, anything else. */
export type AskFailure = 'notAllowed' | 'unavailable' | 'timeout' | 'rateLimited' | 'unsupported' | 'error'

const FAILURE_TEXT: Record<AskFailure, string> = {
  notAllowed: AI_NOT_ALLOWED,
  unavailable: 'L’IA est indisponible pour le moment.',
  timeout: 'L’IA met trop de temps, réessaie plus tard.',
  rateLimited: 'Trop de questions à l’IA, réessaie plus tard.',
  unsupported: 'L’IA n’est pas disponible sur ce serveur.',
  error: 'Impossible de joindre l’IA.',
}

export function askFailure(error: unknown): AskFailure {
  if (!(error instanceof ApiError)) return 'error'
  if (isAiNotAllowed(error)) return 'notAllowed'
  if (error.status === 404) return 'unsupported'
  if (error.status === 429) return 'rateLimited'
  if (error.status === 503) return 'unavailable'
  if (error.status === 504 || error.code === 'timeout') return 'timeout'
  return 'error'
}

export function failureText(failure: AskFailure): string {
  return FAILURE_TEXT[failure]
}

/** « Réessayer », except after 403, 429 and 404. */
export function canRetry(failure: AskFailure): boolean {
  return failure !== 'notAllowed' && failure !== 'rateLimited' && failure !== 'unsupported'
}

/** « Cherché : anniv · anniversaire Léa »; null without searches. */
export function searchedLine(queries: string[]): string | null {
  return queries.length ? `Cherché : ${queries.join(' · ')}` : null
}

/**
 * A source as a result line without bold (no words were searched). A message with no text (a photo without caption, a
 * voice message not transcribed) shows its preview, as in the conversation list.
 */
export function sourceLine(message: Message): ResultLine {
  const line = resultLine('', message)
  if (line.text !== '') return line
  return { text: messagePreview(message), highlights: [], sign: '' }
}

// MARK: The card

export type AskCard =
  | { kind: 'row' }
  | { kind: 'loading' }
  | { kind: 'answer'; answer: AskAnswer }
  | { kind: 'failed'; failure: AskFailure }

export interface AskState {
  /** The question the row offers; '' under 2 characters (no row). */
  question: string
  card: AskCard
}

/**
 * What the server lacks, learnt from a 404 and kept for the app's session (the session's object, shared by the list
 * and the conversations): `search` for the message search, `ask` for « Demander à l'IA ».
 */
export interface AskSupport {
  search: boolean
  ask: boolean
}

/**
 * The row from 2 characters, even when the words found nothing; never once the message search or the AI answered 404.
 * A card already opened stays (it says why).
 */
export function askShown(state: AskState, support: AskSupport, searchPhase: SearchPhase): boolean {
  if (state.question === '') return false
  if (state.card.kind !== 'row') return true
  return support.ask && support.search && searchPhase !== 'unavailable'
}

export type AskLoader = (question: string, signal: AbortSignal) => Promise<AskAnswer>

const ROW: AskCard = { kind: 'row' }

/** The row and the card of one search field. */
export class AskAi {
  state: AskState = { question: '', card: ROW }
  private generation = 0
  private controller: AbortController | null = null

  /** `onUnsupported`: a 404, to be remembered for the app's session (`AskSupport.ask`). */
  constructor(private load: AskLoader, private onChange: (state: AskState) => void, private onUnsupported: () => void) {}

  /** The field's text changed: the row for the new question. An answer awaited for the old one is dropped; an empty
   * field forgets the card. */
  edit(text: string): void {
    const question = askQuestion(text) ?? ''
    if (question === this.state.question) return
    this.stop()
    this.set({ question, card: ROW })
  }

  /** The row touched, or « Réessayer » (none after 429 or 404). */
  ask(): void {
    const { question, card } = this.state
    if (question === '' || card.kind === 'loading' || card.kind === 'answer') return
    if (card.kind === 'failed' && !canRetry(card.failure)) return
    this.stop()
    const mine = this.generation
    const controller = new AbortController()
    this.controller = controller
    this.set({ card: { kind: 'loading' } })
    this.load(question, controller.signal).then(
      (answer) => {
        if (mine === this.generation) this.set({ card: { kind: 'answer', answer } })
      },
      (error) => {
        if (mine !== this.generation) return
        const failure = askFailure(error)
        if (failure === 'unsupported') this.onUnsupported()
        this.set({ card: { kind: 'failed', failure } })
      },
    ).finally(() => {
      if (this.controller === controller) this.controller = null
    })
  }

  /** Nothing arrives any more (the screen went). */
  stop(): void {
    this.generation += 1
    this.controller?.abort()
    this.controller = null
  }

  private set(patch: Partial<AskState>): void {
    this.state = { ...this.state, ...patch }
    this.onChange(this.state)
  }
}
