// Voice messages (#14), port of BijeKit `Voice`: length, previews, where the transcript stands.

import type { Voice } from '../api/types'

/** The recording stops by itself at 5:00. */
export const VOICE_MAX_MS = 300_000
/** Shorter takes are not sent. */
export const VOICE_MIN_MS = 1_000

export function isSendable(durationMs: number): boolean {
  return durationMs >= VOICE_MIN_MS
}

/** « 0:42 », « 5:00 »: rounded to the nearest second. */
export function formatDuration(ms: number): string {
  const seconds = Math.max(0, Math.floor((ms + 500) / 1000))
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, '0')}`
}

/** List preview, quote, notification. */
export function voicePreview(durationMs: number | null | undefined): string {
  return durationMs == null ? '🎤 Message vocal' : `🎤 Message vocal (${formatDuration(durationMs)})`
}

export type TranscriptState =
  | { kind: 'pending' }
  | { kind: 'unavailable' }
  | { kind: 'noSpeech' }
  | { kind: 'text'; text: string }
  | { kind: 'summary'; summary: string; full: string }

/** `expired`: the page learnt from a 410 that the audio is gone (then never the summary). */
export function transcriptState(voice: Voice | null | undefined, expired = false): TranscriptState {
  if (!voice) return { kind: 'pending' }
  if (voice.status === 'failed') return { kind: 'unavailable' }
  if (voice.status !== 'done') return { kind: 'pending' }
  const text = (voice.transcript ?? '').trim()
  if (!text) return { kind: 'noSpeech' }
  const summary = (voice.summary ?? '').trim()
  if (!summary || expired || voice.audio_expired) return { kind: 'text', text }
  return { kind: 'summary', summary, full: text }
}

export function transcriptLine(state: TranscriptState): string {
  switch (state.kind) {
    case 'pending':
      return 'Transcription…'
    case 'unavailable':
      return 'Transcription indisponible'
    case 'noSpeech':
      return '(aucune parole détectée)'
    case 'text':
      return state.text
    case 'summary':
      return `✨ Résumé : ${state.summary}`
  }
}

/** Where a click at `x` on a bar `width` wide falls, 0…1. */
export function seekFraction(x: number, width: number): number {
  return width > 0 ? Math.min(1, Math.max(0, x / width)) : 0
}
