// @vitest-environment jsdom
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import ServerAi from './ServerAi.svelte'
import type { AiSettings, AiSettingsRequest, AiTest } from '../lib/api/types'
import type { Session } from '../lib/session.svelte'

afterEach(() => cleanup())

const MISTRAL: AiSettings = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../../contract/fixtures/server_ai.json'), 'utf8'))
const ENV: AiSettings = { ...MISTRAL, saved: false, provider: 'ollama', model: 'gemma4:31b', base_url: 'https://ollama.example.org', service: null, last_failure: null, has_key: false }
const OK: AiTest = { ok: true, kind: null, status: null, detail: null, duration_ms: 900, web: true, code: true }

async function setup(settings: AiSettings | null, test: AiTest = OK) {
  const setServerAi = vi.fn(async (request: AiSettingsRequest | null): Promise<AiSettings> =>
    request ? { ...MISTRAL, last_failure: null, provider: request.provider, model: request.model ?? '' } : ENV)
  const testServerAi = vi.fn(async () => test)
  render(ServerAi, { props: { session: { serverAi: async () => settings, setServerAi, testServerAi } as unknown as Session } })
  if (settings) await screen.findByTestId('server-ai')
  return { setServerAi, testServerAi }
}
const type = (id: string, value: string) => fireEvent.input(screen.getByTestId(id), { target: { value } })
const pick = (id: string) => fireEvent.change(screen.getByTestId('server-ai-provider'), { target: { value: id } })
const click = (id: string) => fireEvent.click(screen.getByTestId(id))

describe('« L’IA du serveur »', () => {
  it('tries, then saves: the key goes once, and never comes back to the page', async () => {
    const { setServerAi, testServerAi } = await setup(ENV)
    expect(screen.getByTestId('server-ai').textContent).toContain('variables AI_')
    await pick('mistral')
    expect((screen.getByTestId('server-ai-model') as HTMLInputElement).value).toBe('mistral-medium-latest')
    await click('server-ai-save')
    expect(screen.getByRole('alert').textContent).toBe('Colle la clé de ce fournisseur.')
    expect(testServerAi).not.toHaveBeenCalled()

    await type('server-ai-key', 'sk-1')
    await click('server-ai-save')
    const sent = { provider: 'mistral', model: 'mistral-medium-latest', api_key: 'sk-1', web: true, code: true }
    await waitFor(() => expect(setServerAi).toHaveBeenCalledWith(sent))
    expect(testServerAi).toHaveBeenCalledWith(sent)
    await screen.findByTestId('server-ai-saved')
    const key = screen.getByTestId('server-ai-key') as HTMLInputElement
    expect([key.value, key.type]).toEqual(['', 'password'])
    expect((screen.getByTestId('server-ai-save') as HTMLButtonElement).disabled).toBe(true)
  })

  it('a failed try says why and saves nothing, unless asked', async () => {
    const { setServerAi } = await setup(ENV, { ...OK, ok: false, kind: 'quota', status: 402, detail: 'Insufficient credits' })
    await pick('mistral')
    await type('server-ai-key', 'sk-1')
    await click('server-ai-save')
    const result = await screen.findByTestId('server-ai-result')
    expect(result.textContent).toContain('Plus de crédit')
    expect(result.textContent).toContain('Insufficient credits')
    expect(setServerAi).not.toHaveBeenCalled()
    await click('server-ai-save-anyway')
    await waitFor(() => expect(setServerAi).toHaveBeenCalledTimes(1))
  })

  it('« Tester » saves nothing', async () => {
    const { setServerAi, testServerAi } = await setup(MISTRAL)
    expect(screen.getByTestId('server-ai-failure').textContent).toContain('Plus de crédit')
    await click('server-ai-test')
    await waitFor(() => expect(screen.getByTestId('server-ai-result').textContent).toContain('Le modèle répond'))
    expect(testServerAi).toHaveBeenCalledWith({ provider: 'mistral', model: 'mistral-medium-latest', web: true, code: true })
    expect(setServerAi).not.toHaveBeenCalled()
  })

  it('says who will be read before an outside service is saved, an address typed by hand included', async () => {
    const compatible = { ...ENV.providers.find((p) => p.id === 'ollama')!, id: 'openai-compatible', name: 'Compatible OpenAI' }
    await setup({ ...ENV, providers: [...ENV.providers, compatible] })
    expect(screen.queryByTestId('server-ai-note')).toBeNull()
    await pick('openai-compatible')
    expect(screen.getByTestId('server-ai-note').textContent).toContain('jamais les discussions à deux')
  })

  it('« Aucune IA » is saved without a try; back to the server’s variables after a question', async () => {
    const { setServerAi, testServerAi } = await setup(MISTRAL)
    await pick('none')
    await click('server-ai-save')
    await waitFor(() => expect(setServerAi).toHaveBeenCalledWith({ provider: 'none', web: true, code: true }))
    expect(testServerAi).not.toHaveBeenCalled()
    await screen.findByTestId('server-ai-saved')
    await click('server-ai-reset')
    expect(setServerAi).toHaveBeenCalledTimes(1)
    await click('server-ai-reset-confirm')
    await waitFor(() => expect(setServerAi).toHaveBeenLastCalledWith(null))
  })

  it('is not there on an older server', async () => {
    await setup(null)
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(screen.queryByTestId('server-ai')).toBeNull()
  })
})
