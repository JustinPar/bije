import { describe, expect, it } from 'vitest'
import { INSTRUCTIONS, type SuggestionLine } from '../logic/replySuggestion'
import { SuggestionCenter } from './center.svelte'

const other = (id: string, body: string): SuggestionLine =>
  ({ id, authorName: 'Ana', authorKind: 'human', isMine: false, kind: 'text', body, isDeleted: false })

/** A suggester whose replies the test releases by hand. */
function fake() {
  const calls: {
    instructions: string; prompt: string; signal: AbortSignal; resolve: (s: string) => void; reject: (e: unknown) => void
  }[] = []
  const suggester = (instructions: string, prompt: string, signal: AbortSignal) =>
    new Promise<string>((resolve, reject) => { calls.push({ instructions, prompt, signal, resolve, reject }) })
  return { calls, suggester }
}

const ask = (c: SuggestionCenter, lines: SuggestionLine[], opts: { empty?: boolean; enabled?: boolean } = {}) =>
  c.update('c', 'T', lines, null, opts.empty ?? true, opts.enabled ?? true)

describe('SuggestionCenter', () => {
  it('passes the instructions and rejects a copied « Moi » line', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    ask(c, [{ ...other('m', 'On mange où ?'), isMine: true }, other('a', 'Chez Paul')])
    expect(f.calls[0].instructions).toBe(INSTRUCTIONS)
    expect(f.calls[0].prompt.startsWith('Contexte (conversation « T ») :\nMoi : On mange où ?')).toBe(true)
    f.calls[0].resolve('On mange où ?')
    await c.settle()
    expect(c.text('c')).toBeNull()
  })

  it('leave drops the request under way and asks again on return', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    c.leave('c')
    expect(f.calls[0].signal.aborted).toBe(true)
    f.calls[0].resolve('trop tard')
    await c.settle()
    expect(c.text('c')).toBeNull()
    ask(c, lines)
    expect(f.calls).toHaveLength(2)
    f.calls[1].resolve('Yo')
    await c.settle()
    expect(c.text('c')).toBe('Yo')
  })

  it('leave keeps a shown suggestion and a dismissal', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    f.calls[0].resolve('Yo')
    await c.settle()
    c.leave('c')
    ask(c, lines)
    expect(c.text('c')).toBe('Yo')
    c.dismiss('c')
    c.leave('c')
    ask(c, lines)
    expect(c.text('c')).toBeNull()
    expect(f.calls).toHaveLength(1)
  })

  it('shows the cleaned reply for an empty draft', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    ask(c, [other('a', 'Salut')])
    expect(c.text('c')).toBeNull()
    f.calls[0].resolve('« Salut ! »')
    await c.settle()
    expect(c.text('c')).toBe('Salut !')
  })

  it('drops the reply of an earlier anchor', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    ask(c, [other('a', 'Un')])
    ask(c, [other('a', 'Un'), other('b', 'Deux')])
    expect(f.calls[0].signal.aborted).toBe(true)
    f.calls[0].resolve('Réponse un'); f.calls[1].resolve('Réponse deux')
    await c.settle()
    expect(c.text('c')).toBe('Réponse deux')
  })

  it('shows nothing when the draft is no longer empty', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    ask(c, lines, { empty: false })
    f.calls[0].resolve('Yo')
    await c.settle()
    expect(c.text('c')).toBeNull()
  })

  it('shows nothing on failure', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    ask(c, [other('a', 'Salut')])
    f.calls[0].reject(new Error('boom'))
    await c.settle()
    expect(c.text('c')).toBeNull()
  })

  it('dismiss hides it until a new anchor', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Un')]
    ask(c, lines)
    f.calls[0].resolve('Oui')
    await c.settle()
    expect(c.text('c')).toBe('Oui')
    c.dismiss('c')
    expect(c.text('c')).toBeNull()
    ask(c, lines)
    await c.settle()
    expect(f.calls.length).toBe(1)
    expect(c.text('c')).toBeNull()
    ask(c, [...lines, other('b', 'Deux')])
    f.calls[1].resolve('Non')
    await c.settle()
    expect(c.text('c')).toBe('Non')
  })

  it('asks once per anchor', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    f.calls[0].resolve('Yo')
    await c.settle()
    ask(c, lines)
    await c.settle()
    expect(f.calls.length).toBe(1)
    expect(c.text('c')).toBe('Yo')
  })

  it('never asks when disabled, and disabling clears', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    ask(c, [other('a', 'Salut')], { enabled: false })
    await c.settle()
    expect(f.calls.length).toBe(0)
    ask(c, [other('a', 'Salut')])
    f.calls[0].resolve('Yo')
    await c.settle()
    ask(c, [other('a', 'Salut')], { enabled: false })
    expect(c.text('c')).toBeNull()
    ask(c, [other('a', 'Salut')])
    expect(f.calls.length).toBe(2)
  })

  it('times out even if the model ignores the signal', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester, { timeoutMs: 5 })
    ask(c, [other('a', 'Salut')])
    await c.settle()
    expect(c.text('c')).toBeNull()
    expect(f.calls[0].signal.aborted).toBe(true)
    f.calls[0].resolve('trop tard')
    await c.settle()
    expect(c.text('c')).toBeNull()
  })

  it('empty rows keep a dismissal and hide the suggestion', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    f.calls[0].resolve('Yo')
    await c.settle()
    c.dismiss('c')
    ask(c, [])
    expect(c.text('c')).toBeNull()
    ask(c, lines)
    await c.settle()
    expect(f.calls.length).toBe(1)
    expect(c.text('c')).toBeNull()
  })

  it('empty rows hide a live suggestion until the lines come back', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    f.calls[0].resolve('Yo')
    await c.settle()
    ask(c, [])
    expect(c.text('c')).toBeNull()
    ask(c, lines)
    expect(c.text('c')).toBe('Yo')
    expect(f.calls.length).toBe(1)
  })

  it('empty rows abort a pending request, which is asked again when the lines return', async () => {
    const f = fake(); const c = new SuggestionCenter(f.suggester)
    const lines = [other('a', 'Salut')]
    ask(c, lines)
    ask(c, [])
    expect(f.calls[0].signal.aborted).toBe(true)
    f.calls[0].resolve('Yo')
    await c.settle()
    ask(c, lines)
    expect(f.calls.length).toBe(2)
    f.calls[1].resolve('Ok')
    await c.settle()
    expect(c.text('c')).toBe('Ok')
  })
})
