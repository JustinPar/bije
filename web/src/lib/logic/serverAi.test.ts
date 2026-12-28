import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { AiSettings } from '../api/types'
import {
  SERVER_AI_TEXT as T, aiFailureText, aiTestLine, aiUsageLine, keepsKey, serverAiChanged, serverAiError, serverAiForm, serverAiProblem, serverAiRequest, withProvider,
} from './serverAi'

/** Mistral with a key; Ollama offered too. */
const SAVED: AiSettings = JSON.parse(readFileSync(new URL('../../../../contract/fixtures/server_ai.json', import.meta.url), 'utf8'))
const OLLAMA: AiSettings = { ...SAVED, provider: 'ollama', model: 'gemma4:31b', base_url: 'https://ollama.example.org', service: null }

describe('the key', () => {
  it('is kept, unsaid, for the same provider and address', () => {
    const form = { ...serverAiForm(SAVED), model: ' mistral-small-latest ' }
    expect(serverAiProblem(form, SAVED)).toBeNull()
    expect(serverAiRequest(form, SAVED)).toEqual({ provider: 'mistral', model: 'mistral-small-latest', web: true, code: true })
    expect(keepsKey({ ...serverAiForm(OLLAMA), base_url: 'https://ollama.example.org/' }, OLLAMA)).toBe(true)
  })
  it('is asked again elsewhere, never sent by surprise', () => {
    const moved = withProvider(serverAiForm(OLLAMA), OLLAMA, 'mistral')
    expect(serverAiProblem(moved, OLLAMA)).toBe(T.keyMissing)
    const other = { ...serverAiForm(OLLAMA), base_url: 'http://192.168.1.20:11434' }
    expect(serverAiProblem(other, OLLAMA)).toBeNull()
    expect(serverAiRequest(other, OLLAMA)).toMatchObject({ base_url: 'http://192.168.1.20:11434', api_key: null })
  })
  it('typed, replaces the saved one', () => {
    expect(serverAiRequest({ ...serverAiForm(SAVED), api_key: ' sk-2 ' }, SAVED).api_key).toBe('sk-2')
    expect(serverAiProblem({ ...serverAiForm(SAVED), api_key: 'sk 2' }, SAVED)).toBe(T.keyInvalid)
  })
  it('lost, is asked for', () => {
    const lost = { ...SAVED, has_key: false, key_lost: true }
    expect(serverAiProblem(serverAiForm(lost), lost)).toBe(T.keyLost)
  })
})

describe('the form', () => {
  it('changes model with the provider, and finds the saved one back', () => {
    const ollama = withProvider({ ...serverAiForm(SAVED), api_key: 'sk-mistral' }, SAVED, 'ollama')
    expect(ollama).toMatchObject({ provider: 'ollama', model: '', base_url: '', api_key: '' })
    expect(serverAiProblem(ollama, SAVED)).toBe(T.addressMissing)
    expect(serverAiProblem({ ...ollama, base_url: 'localhost:11434' }, SAVED)).toBe(T.addressInvalid)
    expect(serverAiProblem({ ...ollama, base_url: 'http://localhost:11434' }, SAVED)).toBe(T.modelMissing)
    expect(withProvider(ollama, SAVED, 'mistral')).toEqual(serverAiForm(SAVED))
  })
  it('« Aucune IA » needs nothing', () => {
    const none = withProvider(serverAiForm(SAVED), SAVED, 'none')
    expect(serverAiProblem(none, SAVED)).toBeNull()
    expect(serverAiRequest(none, SAVED)).toEqual({ provider: 'none', web: true, code: true })
    expect(serverAiChanged(none, SAVED)).toBe(true)
  })
  it('knows when nothing changed', () => {
    expect(serverAiChanged(serverAiForm(SAVED), SAVED)).toBe(false)
    expect(serverAiChanged({ ...serverAiForm(SAVED), api_key: 'x' }, SAVED)).toBe(true)
    expect(serverAiChanged({ ...serverAiForm(SAVED), web: false }, SAVED)).toBe(true)
  })
})

describe('the texts', () => {
  const ok = { ok: true, kind: null, status: null, detail: null, duration_ms: 1240, web: true, code: true }
  it('a try that worked, and what the model does without', () => {
    expect(aiTestLine(ok, { web: true, code: true }).text).toBe('Le modèle répond (1,2 s).')
    expect(aiTestLine({ ...ok, web: false, code: false }, { web: true, code: true }).text).toBe('Le modèle répond (1,2 s). Mais il fonctionne sans : internet, exécution de code.')
    expect(aiTestLine({ ...ok, web: false }, { web: false, code: true }).text).toBe('Le modèle répond (1,2 s).')
  })
  it('a try that failed, with the provider’s own words', () => {
    const failed = { ...ok, ok: false, kind: 'quota' as const, status: 402, detail: 'Insufficient credits' }
    expect(aiTestLine(failed, { web: true, code: true })).toEqual({ ok: false, text: aiFailureText('quota'), detail: 'Insufficient credits' })
    expect(aiFailureText('something_new')).toBe('L’IA ne répond pas.')
  })
  it('the use, only of an outside service', () => {
    const line = aiUsageLine(SAVED.usage)!.replace(/[\u202f\u00a0]/g, ' ')
    expect(line).toBe('Aujourd’hui : 42 appels sur 1 000. 30 derniers jours : 873 appels, 2 412 000 tokens envoyés, 181 000 reçus.')
    expect(aiUsageLine({ ...SAVED.usage, today: 0, month: 1, daily_limit: null })).toContain('Aujourd’hui : 0 appel. 30 derniers jours : 1 appel,')
    expect(aiUsageLine({ today: 0, daily_limit: 1000, month: 0, month_input_tokens: 0, month_output_tokens: 0 })).toBeNull()
  })
  it('the server’s refusals', () => {
    const refused = (message: string) => serverAiError(new ApiError(400, 'bad_request', message))
    expect(refused('base_url must use https outside a private network')).toBe(T.addressInvalid)
    expect(refused('api_key is required for this provider')).toBe(T.keyAgain)
    expect(refused('unknown provider')).toBe(T.invalid)
    expect(serverAiError(new ApiError(0, 'timeout', ''))).toBe(T.timeout)
    expect(serverAiError(new ApiError(403, 'forbidden', ''))).toBe(T.forbidden)
  })
})
