// The private translation of a message (docs/superpowers/specs/2026-11-04-translate-command-design.md, « Traduction
// privée »): asked from the message's menu, shown to me alone in place of its text, kept in this browser only and
// forgotten once the message is edited or deleted.

import { ApiError } from '../api/client'
import { AI_NOT_ALLOWED, isAiNotAllowed } from './aiConsent'
import type { Message, PrivateTranslation, TranslationLanguage } from '../api/types'

export const TRANSLATION_TEXT = {
  translate: '🌐 Traduire',
  translateTo: '🌐 Traduire en…',
  hide: 'Masquer la traduction',
  pending: '🌐 Traduction…',
  showOriginal: 'Voir l’original',
  showTranslation: 'Voir la traduction',
  chooseTitle: 'Traduire en…',
  unavailable: 'Traduction impossible pour l’instant, réessaie plus tard',
  nothing: 'Rien à traduire dans ce message',
  unknownLanguage: 'Langue inconnue',
  failed: 'Traduction impossible',
  offline: 'Hors ligne',
} as const

/** A text with words, a photo or a file with a caption, a voice message with its transcript; never a deleted message,
 * a poll, a Bijou or a system line. Mine too. */
export function offersTranslation(message: Message): boolean {
  if (message.deleted_at) return false
  switch (message.kind) {
    case 'text':
    case 'image':
    case 'file':
      return message.body.trim().length > 0
    case 'voice':
      return message.voice?.status === 'done' && (message.voice.transcript ?? '').trim().length > 0
    default:
      return false
  }
}

/** The translation still says what the message says: not once it is edited (another body or `edited_at`) or deleted. */
export function keepsTranslation(known: Message, next: Message): boolean {
  return !next.deleted_at && next.body === known.body && next.edited_at === known.edited_at
}

/** The text shown in place of the message's (or caption, or transcript): null shows the original. */
export function translatedText(translation: PrivateTranslation | null | undefined, originalShown: boolean): string | null {
  return translation && !originalShown ? translation.text : null
}

export function languageName(code: string, languages: TranslationLanguage[] | null): string | null {
  return languages?.find((l) => l.code === code)?.name ?? null
}

/** What to tell when the translation failed (the bubble stays as it was). */
export function translationError(error: unknown, languages: TranslationLanguage[] | null): string {
  if (!(error instanceof ApiError)) return TRANSLATION_TEXT.failed
  if (isAiNotAllowed(error)) return AI_NOT_ALLOWED
  if (error.status === 503 || error.status === 504 || (error.status === 0 && error.code === 'timeout')) return TRANSLATION_TEXT.unavailable
  if (error.status === 0) return TRANSLATION_TEXT.offline
  if (error.status === 400) {
    if (error.message === 'nothing to translate in this message') return TRANSLATION_TEXT.nothing
    if (error.message === 'unknown language') return TRANSLATION_TEXT.unknownLanguage
    const already = /^this message is already in (\S+)$/.exec(error.message)
    if (already) {
      const name = languageName(already[1], languages)
      return name ? `Ce message est déjà en ${name}` : 'Ce message est déjà dans cette langue'
    }
  }
  return TRANSLATION_TEXT.failed
}
