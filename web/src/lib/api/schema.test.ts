import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { generate, OUTPUT } from '../../../scripts/api-types.mjs'

describe('schema.d.ts', () => {
  it('is the one generated from contract/openapi.json (else: npm run api:types)', async () => {
    expect(readFileSync(OUTPUT, 'utf8') === (await generate()), 'src/lib/api/schema.d.ts is out of date: run `npm run api:types` in web/').toBe(true)
  })
})
