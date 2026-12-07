// The on-device model of Chrome (#217): the Prompt API, behind `LanguageModel`. Feature-detected: elsewhere it is
// 'unavailable' and the setting is not offered. Nothing leaves the device.
import type { Suggester } from '../logic/replySuggestion'

export type ModelAvailability = 'unavailable' | 'downloadable' | 'downloading' | 'available'

/** The few parts of the Prompt API used here (no dependency for its types). */
interface ModelSession {
  prompt(input: string, options?: { signal?: AbortSignal; responseConstraint?: object }): Promise<string>
  destroy(): void
}

interface LanguageModelApi {
  availability(options: object): Promise<ModelAvailability>
  create(options: object & {
    initialPrompts?: { role: 'system'; content: string }[]
    monitor?: (monitor: EventTarget) => void
    signal?: AbortSignal
  }): Promise<ModelSession>
}

export const MODEL_OPTIONS = {
  expectedInputs: [{ type: 'text', languages: ['fr', 'en'] }],
  expectedOutputs: [{ type: 'text', languages: ['fr', 'en'] }],
}

const RESPONSE_SCHEMA = { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] }

function api(): LanguageModelApi | null {
  return ((globalThis as { LanguageModel?: LanguageModelApi }).LanguageModel) ?? null
}

export async function availability(): Promise<ModelAvailability> {
  const model = api()
  if (!model) return 'unavailable'
  try {
    return await model.availability(MODEL_OPTIONS)
  } catch {
    return 'unavailable'
  }
}

/** Called on the switch (a user gesture starts the download): resolves once the model is ready. */
export async function prepare(onProgress: (loaded: number) => void): Promise<void> {
  const model = api()
  if (!model) throw new Error('The Prompt API is not available.')
  const session = await model.create({
    ...MODEL_OPTIONS,
    monitor(monitor: EventTarget) {
      monitor.addEventListener('downloadprogress', (event) => onProgress((event as Event & { loaded: number }).loaded))
    },
  })
  session.destroy()
}

/** One session per request, closed after it. The answer is JSON `{ text }`; a plain string is kept as is. */
export const chromeSuggester: Suggester = async (instructions, prompt, signal) => {
  const model = api()
  if (!model) throw new Error('The Prompt API is not available.')
  const session = await model.create({ ...MODEL_OPTIONS, initialPrompts: [{ role: 'system', content: instructions }], signal })
  try {
    const raw = await session.prompt(prompt, { signal, responseConstraint: RESPONSE_SCHEMA })
    try {
      const parsed: unknown = JSON.parse(raw)
      if (parsed && typeof parsed === 'object' && typeof (parsed as { text?: unknown }).text === 'string') {
        return (parsed as { text: string }).text
      }
    } catch {
      // Not JSON: the raw answer.
    }
    return raw
  } finally {
    session.destroy()
  }
}
