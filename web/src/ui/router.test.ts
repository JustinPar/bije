import { describe, expect, it } from 'vitest'

// parse() is pure; the Router class needs a browser and is covered by the end-to-end tests.
describe('routes', async () => {
  globalThis.location ??= { pathname: '/' } as Location
  globalThis.addEventListener ??= () => {}
  const { parse } = await import('./router.svelte')
  it('reads the three addresses', () => {
    expect(parse('/')).toEqual({ name: 'home' })
    expect(parse('/c/7C3A1D0E-0000-4000-8000-000000000000')).toEqual({ name: 'conversation', id: '7c3a1d0e-0000-4000-8000-000000000000' })
    expect(parse('/invite/9f86d081884c7d65')).toEqual({ name: 'invite', code: '9f86d081884c7d65' })
    expect(parse('/c/pas-un-id')).toEqual({ name: 'home' })
  })
  it('reads the Bijoux and a Bijou', () => {
    expect(parse('/b')).toEqual({ name: 'bijoux' })
    expect(parse('/b/')).toEqual({ name: 'bijoux' })
    expect(parse('/b/0f1e2d3c-4b5a-4968-8776-655443322110')).toEqual({ name: 'bijou', id: '0f1e2d3c-4b5a-4968-8776-655443322110' })
    expect(parse('/b/0F1E2D3C-4B5A-4968-8776-655443322110')).toEqual({ name: 'bijou', id: '0f1e2d3c-4b5a-4968-8776-655443322110' })
    expect(parse('/b/pas-un-id')).toEqual({ name: 'home' })
    expect(parse('/bijoux')).toEqual({ name: 'home' })
  })
  it('a badly encoded invite link opens the sign-up instead of a blank page (#311)', () => {
    expect(parse('/invite/%E0')).toEqual({ name: 'invite', code: '%E0' })
    expect(parse('/invite/abc%2')).toEqual({ name: 'invite', code: 'abc%2' })
    expect(parse('/invite/a%20b')).toEqual({ name: 'invite', code: 'a b' })
  })
})
