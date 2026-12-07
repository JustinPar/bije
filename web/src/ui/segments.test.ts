import { describe, expect, it } from 'vitest'
import { parseInline } from '../lib/logic/markdown'
import { withMentions } from './segments'

const names = ['Léa', 'Tom']

describe('withMentions', () => {
  it('marks the mentions inside the Markdown runs, keeping their style', () => {
    const parts = withMentions(parseInline('Salut **@Léa et** toi'), names)
    expect(parts.map((p) => [p.text, p.bold, p.mention])).toEqual([
      ['Salut ', false, false],
      ['@Léa', true, true],
      [' et', true, false],
      [' toi', false, false],
    ])
  })

  it('skips a mention that overlaps code', () => {
    const parts = withMentions(parseInline('tape `@Tom` ici'), names)
    expect(parts.some((p) => p.mention)).toBe(false)
  })

  it('without mentions the spans are unchanged', () => {
    const spans = parseInline('rien *ici*')
    expect(withMentions(spans, names).map((p) => p.text)).toEqual(spans.map((s) => s.text))
  })
})
