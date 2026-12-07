import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { API_PATHS } from './proxyPaths'

describe('API_PATHS', () => {
  // Only literal paths (`'/x…'` or `` `/x…` ``) are seen, which is how client.ts writes all of them.
  it('relays every top-level path the API client calls', () => {
    const source = readFileSync(new URL('./client.ts', import.meta.url), 'utf8')
    const called = new Set([...source.matchAll(/[`'"](\/[a-z0-9._-]+)/g)].map((m) => m[1]))
    expect(called.size).toBeGreaterThan(5)
    for (const path of called) expect(API_PATHS, `${path} is missing from the Vite proxy`).toContain(path)
  })
})
