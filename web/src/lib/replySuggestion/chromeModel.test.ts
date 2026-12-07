import { afterEach, describe, expect, it, vi } from 'vitest'
import { availability, chromeSuggester, MODEL_OPTIONS, prepare } from './chromeModel'

const global = globalThis as { LanguageModel?: unknown }

afterEach(() => {
  delete global.LanguageModel
})

function fakeModel(answer: string) {
  const session = { prompt: vi.fn(async () => answer), destroy: vi.fn() }
  const model = {
    availability: vi.fn(async () => 'downloadable'),
    create: vi.fn(async (options: { monitor?: (m: EventTarget) => void }) => {
      const monitor = new EventTarget()
      options.monitor?.(monitor)
      const progress = Object.assign(new Event('downloadprogress'), { loaded: 0.5 })
      monitor.dispatchEvent(progress)
      return session
    }),
  }
  global.LanguageModel = model
  return { model, session }
}

describe('chromeModel (#217)', () => {
  it('is unavailable without the Prompt API', async () => {
    expect(await availability()).toBe('unavailable')
  })

  it('asks the browser with the French and English options', async () => {
    const { model } = fakeModel('')
    expect(await availability()).toBe('downloadable')
    expect(model.availability).toHaveBeenCalledWith(MODEL_OPTIONS)
  })

  it('is unavailable when the browser throws', async () => {
    global.LanguageModel = { availability: async () => { throw new Error('no') } }
    expect(await availability()).toBe('unavailable')
  })

  it('reports the download while preparing', async () => {
    fakeModel('')
    const progress = vi.fn()
    await prepare(progress)
    expect(progress).toHaveBeenCalledWith(0.5)
  })

  it('reads the constrained answer, falls back to the raw one, and closes the session', async () => {
    const { model, session } = fakeModel('{"text":"Oui !"}')
    const signal = new AbortController().signal
    expect(await chromeSuggester('consignes', 'prompt', signal)).toBe('Oui !')
    expect(model.create).toHaveBeenCalledWith(expect.objectContaining({
      ...MODEL_OPTIONS, initialPrompts: [{ role: 'system', content: 'consignes' }], signal,
    }))
    expect(session.prompt).toHaveBeenCalledWith('prompt', expect.objectContaining({ signal, responseConstraint: expect.any(Object) }))
    expect(session.destroy).toHaveBeenCalled()
    session.prompt.mockResolvedValueOnce('Oui !')
    expect(await chromeSuggester('consignes', 'prompt', signal)).toBe('Oui !')
  })
})
