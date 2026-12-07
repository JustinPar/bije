// @vitest-environment jsdom
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { beforeAll, beforeEach, describe, expect, it } from 'vitest'
import {
  completeEmoji, countEmojiChoice, emojiKey, emojiQuery, emojiSuggestions, emojiUsage, fold, loadEmojis,
  type EmojiUsage,
} from './emoji'

const root = join(dirname(fileURLToPath(import.meta.url)), '../../../..')
const readRoot = (path: string) => readFileSync(join(root, path), 'utf8')

// Shared with the other clients: contract/cases/emoji.json.
const cases = JSON.parse(readRoot('contract/cases/emoji.json')) as {
  queries: { text: string; query: string | null }[]
  search: { query: string; usage?: EmojiUsage; emojis: string[]; code: string | null }[]
}

beforeAll(async () => {
  await loadEmojis()
})

describe('emoji menu: shared cases', () => {
  it.each(cases.queries)('query of $text', ({ text, query }) => {
    expect(emojiQuery(text)).toBe(query)
  })

  it.each(cases.search)('search $query', ({ query, usage, emojis, code }) => {
    const found = emojiSuggestions(query, usage)
    expect(found.slice(0, emojis.length).map((s) => s.emoji)).toEqual(emojis)
    if (emojis.length === 0) expect(found).toEqual([])
    expect(found[0]?.code ?? null).toBe(code)
  })
})

describe('emoji menu: search', () => {
  it('offers at most 8 rows', () => {
    expect(emojiSuggestions('a')).toHaveLength(8)
  })

  it('folds case, accents and ligatures', () => {
    expect(fold('Cœur ÉTÉ Æsir')).toBe('coeur ete aesir')
  })
})

describe('emoji menu: completion', () => {
  it('replaces the query by the emoji and a space', () => {
    expect(completeEmoji('salut :jo', '😂')).toBe('salut 😂 ')
    expect(completeEmoji(':j', '😂')).toBe('😂 ')
    expect(completeEmoji('a\n:fe', '🔥')).toBe('a\n🔥 ')
  })

  it('leaves a text without a trigger alone', () => {
    expect(completeEmoji('10:30', '😂')).toBe('10:30')
  })
})

describe('emoji menu: counters', () => {
  beforeEach(() => localStorage.clear())

  it('counts each choice, keyed without U+FE0F', () => {
    expect(emojiUsage()).toEqual({})
    countEmojiChoice('❤️')
    countEmojiChoice('❤')
    countEmojiChoice('😂')
    expect(emojiUsage()).toEqual({ '❤': 2, '😂': 1 })
  })

  it('ignores what it cannot read', () => {
    localStorage.setItem('bije.emojiUsage', 'pas du json')
    expect(emojiUsage()).toEqual({})
    localStorage.setItem('bije.emojiUsage', '{"😂":"x","🔥":3}')
    expect(emojiUsage()).toEqual({ '🔥': 3 })
  })

  it('compares emojis without U+FE0F', () => {
    expect(emojiKey('👍️')).toBe('👍')
    // 👍️ is in the file with U+FE0F; a counter without it still moves it up.
    const before = emojiSuggestions('t').map((s) => s.emoji)
    expect(before[0]).toBe('👍️')
    const after = emojiSuggestions('t', { '🤔': 3, '👍': 4 }).map((s) => s.emoji)
    expect(after.slice(0, 2)).toEqual(['👍️', '🤔'])
    expect(emojiSuggestions('t', { '🤔': 5, '👍️': 4 })[0].emoji).toBe('🤔')
  })
})

describe('emoji.json', () => {
  it('is what tools/emoji/build.mjs makes, in every client', async () => {
    const pkg = 'emoji-picker-element-data'
    const installed = JSON.parse(readRoot(`web/node_modules/${pkg}/package.json`)).version as string
    const locked = JSON.parse(readRoot('web/package-lock.json')).packages[`node_modules/${pkg}`].version as string
    expect(installed, `${pkg} ${installed} is installed but package-lock.json wants ${locked}: run npm ci in web/`)
      .toBe(locked)
    // Through a glob so that the type check does not take the tool in (plain JS, untyped).
    const [load] = Object.values(import.meta.glob('../../../../tools/emoji/build.mjs'))
    const { build, OUTPUTS } = (await load()) as { build: () => string; OUTPUTS: string[] }
    const expected = build()
    for (const output of OUTPUTS) {
      expect(readRoot(output) === expected,
        `${output} is not what build() makes from ${pkg} ${installed}: run node tools/emoji/build.mjs (or the file was edited by hand)`)
        .toBe(true)
    }
  })
})
