import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { Message } from '../api/types'
import { keepsTranslation, languageName, offersTranslation, translatedText, translationError, TRANSLATION_TEXT } from './privateTranslation'
import { AI_NOT_ALLOWED } from './aiConsent'

const base: Message = {
  id: 'm1', conversation_id: 'c1', seq: 1, author_id: 'u1', kind: 'text', body: 'See you Saturday?', media_id: null,
  reply_to_id: null, client_id: null, created_at: '2026-11-07T10:00:00Z', edited_at: null, deleted_at: null,
}
const voice = (status: 'pending' | 'done' | 'failed', transcript: string | null): Message => ({
  ...base, kind: 'voice', body: '', media_id: 'v1', voice: { duration_ms: 3000, status, transcript, summary: null, audio_expired: false },
})
const languages = [{ code: 'fr', name: 'français' }, { code: 'en', name: 'anglais' }, { code: 'es', name: 'espagnol' }]

describe('offersTranslation', () => {
  it('offers a text, a captioned photo or file, a transcribed voice message, mine included', () => {
    expect(offersTranslation(base)).toBe(true)
    expect(offersTranslation({ ...base, kind: 'image', media_id: 'p1', body: 'Look' })).toBe(true)
    expect(offersTranslation({ ...base, kind: 'file', media_id: 'f1', body: 'The plan' })).toBe(true)
    expect(offersTranslation(voice('done', 'Hello there'))).toBe(true)
  })

  it('leaves out what has nothing to translate', () => {
    expect(offersTranslation({ ...base, body: '  ' })).toBe(false)
    expect(offersTranslation({ ...base, kind: 'image', media_id: 'p1', body: '' })).toBe(false)
    expect(offersTranslation({ ...base, kind: 'file', media_id: 'f1', body: '' })).toBe(false)
    expect(offersTranslation(voice('pending', null))).toBe(false)
    expect(offersTranslation(voice('failed', null))).toBe(false)
    expect(offersTranslation(voice('done', ''))).toBe(false)
    expect(offersTranslation({ ...base, deleted_at: '2026-11-07T11:00:00Z' })).toBe(false)
    expect(offersTranslation({ ...base, kind: 'poll', body: 'Pizza?' })).toBe(false)
    expect(offersTranslation({ ...base, kind: 'bijou', body: '💎 Bijou : Dîner' })).toBe(false)
    expect(offersTranslation({ ...base, kind: 'system', body: 'Alice a rejoint le groupe' })).toBe(false)
  })
})

describe('keepsTranslation', () => {
  it('keeps it while the message is the same', () => {
    expect(keepsTranslation(base, { ...base, link_preview: null })).toBe(true)
    expect(keepsTranslation(voice('done', 'Hi'), voice('done', 'Hi'))).toBe(true)
  })

  it('forgets it once the message is edited or deleted', () => {
    expect(keepsTranslation(base, { ...base, body: 'See you Sunday?', edited_at: '2026-11-07T10:05:00Z' })).toBe(false)
    expect(keepsTranslation(base, { ...base, edited_at: '2026-11-07T10:05:00Z' })).toBe(false)
    expect(keepsTranslation(base, { ...base, body: 'Other' })).toBe(false)
    expect(keepsTranslation(base, { ...base, body: '', deleted_at: '2026-11-07T10:05:00Z' })).toBe(false)
  })
})

describe('translatedText', () => {
  it('shows the translation, or the original when asked', () => {
    const t = { to: 'fr', from: 'en', label: '🌐 Traduit de l\'anglais', text: 'On se voit samedi ?' }
    expect(translatedText(t, false)).toBe('On se voit samedi ?')
    expect(translatedText(t, true)).toBeNull()
    expect(translatedText(null, false)).toBeNull()
  })
})

describe('languageName', () => {
  it('names a code from the list', () => {
    expect(languageName('en', languages)).toBe('anglais')
    expect(languageName('xx', languages)).toBeNull()
    expect(languageName('en', null)).toBeNull()
  })
})

describe('translationError', () => {
  it('says the AI is unavailable on 503 and 504', () => {
    expect(translationError(new ApiError(403, 'ai_cloud_disabled', 'not allowed'), languages)).toBe(AI_NOT_ALLOWED)
    expect(translationError(new ApiError(503, 'ai_unavailable', 'ai unavailable'), languages)).toBe(TRANSLATION_TEXT.unavailable)
    expect(translationError(new ApiError(504, 'ai_timeout', 'ai timeout'), languages)).toBe('Traduction impossible pour l’instant, réessaie plus tard')
  })

  it('reads the refusals of the server', () => {
    expect(translationError(new ApiError(400, 'bad_request', 'nothing to translate in this message'), languages)).toBe('Rien à traduire dans ce message')
    expect(translationError(new ApiError(400, 'bad_request', 'this message is already in en'), languages)).toBe('Ce message est déjà en anglais')
    expect(translationError(new ApiError(400, 'bad_request', 'this message is already in xx'), languages)).toBe('Ce message est déjà dans cette langue')
    expect(translationError(new ApiError(400, 'bad_request', 'this message is already in en'), null)).toBe('Ce message est déjà dans cette langue')
    expect(translationError(new ApiError(400, 'bad_request', 'unknown language'), languages)).toBe('Langue inconnue')
  })

  it('says offline, or a plain failure otherwise', () => {
    expect(translationError(new ApiError(0, 'network', 'network unreachable'), languages)).toBe('Hors ligne')
    expect(translationError(new ApiError(0, 'timeout', 'request timed out'), languages)).toBe(TRANSLATION_TEXT.unavailable)
    expect(translationError(new ApiError(403, 'not_member', 'not a member'), languages)).toBe('Traduction impossible')
    expect(translationError(new Error('boom'), languages)).toBe('Traduction impossible')
  })
})
