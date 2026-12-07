import { describe, expect, it } from 'vitest'
import { formatDuration, isSendable, seekFraction, transcriptLine, transcriptState, voicePreview, VOICE_MAX_MS } from './voice'
import type { Voice } from '../api/types'

// Port of VoiceTests.swift (#14).
const voice = (v: Partial<Voice>): Voice => ({ duration_ms: 42_000, status: 'pending', transcript: null, summary: null, audio_expired: false, ...v })

describe('voice texts', () => {
  it('rounds the length to the second', () => {
    expect(formatDuration(0)).toBe('0:00')
    expect(formatDuration(42_000)).toBe('0:42')
    expect(formatDuration(42_499)).toBe('0:42')
    expect(formatDuration(42_500)).toBe('0:43')
    expect(formatDuration(95_000)).toBe('1:35')
    expect(formatDuration(VOICE_MAX_MS)).toBe('5:00')
    expect(formatDuration(-600)).toBe('0:00')
  })

  it('sends from one second', () => {
    expect(isSendable(999)).toBe(false)
    expect(isSendable(1_000)).toBe(true)
  })

  it('previews', () => {
    expect(voicePreview(42_000)).toBe('🎤 Message vocal (0:42)')
    expect(voicePreview(null)).toBe('🎤 Message vocal')
    expect(voicePreview(undefined)).toBe('🎤 Message vocal')
  })

  it('says where the transcript stands', () => {
    expect(transcriptState(null)).toEqual({ kind: 'pending' })
    expect(transcriptState(voice({}))).toEqual({ kind: 'pending' })
    expect(transcriptState(voice({ status: 'failed' }))).toEqual({ kind: 'unavailable' })
    expect(transcriptState(voice({ status: 'done', transcript: ' \n' }))).toEqual({ kind: 'noSpeech' })
    expect(transcriptState(voice({ status: 'done', transcript: 'Salut' }))).toEqual({ kind: 'text', text: 'Salut' })
    const long = voice({ duration_ms: 95_000, status: 'done', transcript: 'Tout le texte', summary: 'En bref' })
    expect(transcriptState(long)).toEqual({ kind: 'summary', summary: 'En bref', full: 'Tout le texte' })
    expect(transcriptState({ ...long, summary: null })).toEqual({ kind: 'text', text: 'Tout le texte' })
    expect(transcriptState({ ...long, audio_expired: true })).toEqual({ kind: 'text', text: 'Tout le texte' })
    expect(transcriptState(long, true)).toEqual({ kind: 'text', text: 'Tout le texte' })
    expect(transcriptLine({ kind: 'pending' })).toBe('Transcription…')
    expect(transcriptLine({ kind: 'unavailable' })).toBe('Transcription indisponible')
    expect(transcriptLine({ kind: 'noSpeech' })).toBe('(aucune parole détectée)')
    expect(transcriptLine(transcriptState(long))).toBe('✨ Résumé : En bref')
  })

  it('turns a click on the bar into a fraction', () => {
    expect(seekFraction(50, 200)).toBe(0.25)
    expect(seekFraction(-5, 200)).toBe(0)
    expect(seekFraction(300, 200)).toBe(1)
    expect(seekFraction(10, 0)).toBe(0)
  })
})
