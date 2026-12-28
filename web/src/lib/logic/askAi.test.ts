import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { AskAnswer, Message } from '../api/types'
import { AskAi, askFailure, askQuestion, askShown, ASK_TEXT, canRetry, failureText, searchedLine, sourceLine, type AskLoader, type AskState, type AskSupport } from './askAi'
import { AI_NOT_ALLOWED } from './aiConsent'

const message = (fields: Partial<Message> = {}): Message => ({
  id: 'm1', conversation_id: 'c1', seq: 13, author_id: 'u1', kind: 'text', body: 'On fait ça le 12 chez Tom', media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-09-30T16:27:00Z', edited_at: null, deleted_at: null, ...fields,
})
const answer = (text = 'Le 12 novembre, chez Tom.'): AskAnswer => ({ answer: text, sources: [message()], queries: ['anniv', 'anniversaire Léa'], model: 'm' })

/** Every question, answered by hand. */
function harness(support: AskSupport = { search: true, ask: true }) {
  const calls: { question: string; signal: AbortSignal; resolve: (a: AskAnswer) => void; reject: (e: unknown) => void }[] = []
  const load: AskLoader = (question, signal) => new Promise((resolve, reject) => calls.push({ question, signal, resolve, reject }))
  const changes: AskState[] = []
  const asker = new AskAi(load, (state) => changes.push(state), () => (support.ask = false))
  return { calls, asker, support, state: () => changes.at(-1) ?? asker.state }
}
const settled = () => new Promise((resolve) => setTimeout(resolve, 0))

describe('« Demander à l’IA »: the texts', () => {
  it('the question sent: trimmed, 2 characters at least (else none), cut at 300', () => {
    expect(askQuestion(' a ')).toBeNull()
    expect(askQuestion('  le code ? ')).toBe('le code ?')
    expect(askQuestion('x'.repeat(320))).toBe('x'.repeat(300))
    expect(askQuestion(`${'x'.repeat(299)}😀😀`)).toBe(`${'x'.repeat(299)}😀`)
  })

  it('« Cherché : » the searches, separated by « · »', () => {
    expect(searchedLine(['anniv', 'anniversaire Léa'])).toBe('Cherché : anniv · anniversaire Léa')
    expect(searchedLine(['portail'])).toBe('Cherché : portail')
    expect(searchedLine([])).toBeNull()
  })

  it.each([
    [new ApiError(403, 'ai_cloud_disabled', ''), 'notAllowed', AI_NOT_ALLOWED, false],
    [new ApiError(503, 'ai_unavailable', ''), 'unavailable', 'L’IA est indisponible pour le moment.', true],
    [new ApiError(504, 'ai_timeout', ''), 'timeout', 'L’IA met trop de temps, réessaie plus tard.', true],
    // The browser gave up first (300 s and more): too long as well.
    [new ApiError(0, 'timeout', ''), 'timeout', 'L’IA met trop de temps, réessaie plus tard.', true],
    [new ApiError(429, 'rate_limited', ''), 'rateLimited', 'Trop de questions à l’IA, réessaie plus tard.', false],
    [new ApiError(404, 'not_found', ''), 'unsupported', 'L’IA n’est pas disponible sur ce serveur.', false],
    [new ApiError(0, 'network', ''), 'error', 'Impossible de joindre l’IA.', true],
    [new ApiError(500, 'internal', ''), 'error', 'Impossible de joindre l’IA.', true],
    [new Error('boom'), 'error', 'Impossible de joindre l’IA.', true],
  ] as const)('%s → %s', (error, failure, text, retry) => {
    expect(askFailure(error)).toBe(failure)
    expect(failureText(failure)).toBe(text)
    expect(canRetry(failure)).toBe(retry)
  })

  it('a source shows its result line, without bold; a photo or a voice message without text, its preview', () => {
    expect(sourceLine(message())).toEqual({ text: 'On fait ça le 12 chez Tom', highlights: [], sign: '' })
    expect(sourceLine(message({ body: 'Voilà\nla facture', kind: 'file', file: { name: 'f.pdf', size: 1, mime: 'application/pdf' } })))
      .toEqual({ text: 'Voilà la facture', highlights: [], sign: '📎' })
    expect(sourceLine(message({ kind: 'image', body: '' }))).toEqual({ text: '📷 Photo', highlights: [], sign: '' })
    expect(sourceLine(message({ kind: 'voice', body: '', voice: { duration_ms: 42_000, status: 'pending', transcript: null, summary: null, audio_expired: false } })).text)
      .toBe('🎤 Message vocal (0:42)')
  })
})

describe('« Demander à l’IA »: where the row shows', () => {
  const row: AskState = { question: 'le code ?', card: { kind: 'row' } }
  const support = { search: true, ask: true }

  it('from 2 characters, even when the words found nothing', () => {
    expect(askShown(row, support, 'ready')).toBe(true)
    expect(askShown(row, support, 'loading')).toBe(true)
    expect(askShown({ question: '', card: { kind: 'row' } }, support, 'idle')).toBe(false)
  })

  it('not when the message search answered 404, now or earlier in the session', () => {
    expect(askShown(row, support, 'unavailable')).toBe(false)
    expect(askShown(row, { search: false, ask: true }, 'loading')).toBe(false)
  })

  it('not after a 404 of /search/ask; the card that said so stays', () => {
    expect(askShown(row, { search: true, ask: false }, 'ready')).toBe(false)
    expect(askShown({ question: 'le code ?', card: { kind: 'failed', failure: 'unsupported' } }, { search: true, ask: false }, 'ready')).toBe(true)
  })
})

describe('AskAi', () => {
  it('the row for the text, then the wait, then the answer', async () => {
    const { calls, asker, state } = harness()
    asker.edit('  le code du portail ? ')
    expect(state()).toEqual({ question: 'le code du portail ?', card: { kind: 'row' } })
    expect(calls).toHaveLength(0)
    asker.ask()
    expect(state().card).toEqual({ kind: 'loading' })
    // Touched twice: asked once.
    asker.ask()
    expect(calls.map((c) => c.question)).toEqual(['le code du portail ?'])
    calls[0].resolve(answer())
    await settled()
    expect(state().card).toEqual({ kind: 'answer', answer: answer() })
  })

  it('under 2 characters: no row, nothing asked', () => {
    const { calls, asker, state } = harness()
    asker.edit('a')
    asker.ask()
    expect(state().question).toBe('')
    expect(calls).toHaveLength(0)
  })

  it('editing the question brings the row back and drops the answer awaited for the old one', async () => {
    const { calls, asker, state } = harness()
    asker.edit('anniv')
    asker.ask()
    asker.edit('anniv de Léa')
    expect(calls[0].signal.aborted).toBe(true)
    expect(state()).toEqual({ question: 'anniv de Léa', card: { kind: 'row' } })
    calls[0].resolve(answer('trop tard'))
    await settled()
    expect(state().card).toEqual({ kind: 'row' })
    // Spaces around it are not an edit.
    asker.ask()
    asker.edit(' anniv de Léa  ')
    expect(state().card).toEqual({ kind: 'loading' })
  })

  it('an answer comes back as the row once the question was edited back to it', async () => {
    const { calls, asker, state } = harness()
    asker.edit('anniv')
    asker.ask()
    calls[0].resolve(answer())
    await settled()
    asker.edit('annive')
    asker.edit('anniv')
    expect(state().card).toEqual({ kind: 'row' })
  })

  it('emptying the field (or closing the search) forgets the card', async () => {
    const { calls, asker, state } = harness()
    asker.edit('anniv')
    asker.ask()
    asker.edit('')
    expect(calls[0].signal.aborted).toBe(true)
    expect(state()).toEqual({ question: '', card: { kind: 'row' } })
    calls[0].reject(new ApiError(503, 'ai_unavailable', ''))
    await settled()
    expect(state()).toEqual({ question: '', card: { kind: 'row' } })
  })

  it('« Réessayer » asks again after 503, 504 or a network failure', async () => {
    const { calls, asker, state } = harness()
    asker.edit('anniv')
    asker.ask()
    calls[0].reject(new ApiError(503, 'ai_unavailable', ''))
    await settled()
    expect(state().card).toEqual({ kind: 'failed', failure: 'unavailable' })
    asker.ask()
    expect(state().card).toEqual({ kind: 'loading' })
    calls[1].resolve(answer())
    await settled()
    expect(state().card.kind).toBe('answer')
  })

  it('no « Réessayer » after 429', async () => {
    const { calls, asker, state } = harness()
    asker.edit('anniv')
    asker.ask()
    calls[0].reject(new ApiError(429, 'rate_limited', ''))
    await settled()
    asker.ask()
    expect(calls).toHaveLength(1)
    expect(state().card).toEqual({ kind: 'failed', failure: 'rateLimited' })
  })

  it('a 404 says so, then hides the row for the rest of the session, here and elsewhere', async () => {
    const { calls, asker, support, state } = harness()
    asker.edit('anniv')
    asker.ask()
    calls[0].reject(new ApiError(404, 'not_found', ''))
    await settled()
    expect(state().card).toEqual({ kind: 'failed', failure: 'unsupported' })
    expect(support.ask).toBe(false)
    expect(askShown(state(), support, 'ready')).toBe(true)
    asker.ask()
    expect(calls).toHaveLength(1)
    asker.edit('anniversaire')
    expect(askShown(state(), support, 'ready')).toBe(false)
    // Another place sharing the session's support.
    const elsewhere = harness(support)
    elsewhere.asker.edit('portail')
    expect(askShown(elsewhere.state(), support, 'ready')).toBe(false)
  })

  it('stop: nothing arrives any more', async () => {
    const { calls, asker, state } = harness()
    asker.edit('anniv')
    asker.ask()
    asker.stop()
    expect(calls[0].signal.aborted).toBe(true)
    calls[0].resolve(answer())
    await settled()
    expect(state().card).toEqual({ kind: 'loading' })
  })

  it('the texts of the card', () => {
    expect(ASK_TEXT).toMatchObject({
      row: 'Demander à l’IA',
      waiting: 'L’IA cherche dans tes messages…',
      sources: 'Sources',
      privacy: 'Réponse privée, d’après tes messages : l’IA peut se tromper.',
      retry: 'Réessayer',
    })
  })
})
