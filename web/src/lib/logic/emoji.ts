// The composer's « :nom » emoji menu (#160): the trigger, the search and the completion, plus the
// choices counted on this device. Spec: docs/superpowers/specs/2026-10-15-composer-autocomplete-design.md,
// « Émojis (#160) ». Shared cases: contract/cases/emoji.json.
import { BUILT_IN_QUICK_REACTIONS } from './quick'

/** One line of emoji.json: the emoji, its Slack codes, then its French name and keywords. */
export interface EmojiEntry {
  e: string
  n: string[]
  k: string[]
}

/** A row of the menu: the emoji as in the file, and the code shown next to it (without colons). */
export interface EmojiSuggestion {
  emoji: string
  code: string
}

/** How many times this device chose each emoji in the menu, keyed by the emoji without U+FE0F. */
export type EmojiUsage = Record<string, number>

export const MAX_EMOJI_SUGGESTIONS = 8

const TRIGGER = /(?:^|\s):([\p{L}\p{N}][\p{L}\p{N}_+-]{0,29})$/u

/** The query after a `:` typed at the end of the text, null when no menu should open. */
export function emojiQuery(text: string): string | null {
  return TRIGGER.exec(text)?.[1] ?? null
}

/** `:requête` at the end of the text replaced by the emoji and a space. */
export function completeEmoji(text: string, emoji: string): string {
  const query = emojiQuery(text)
  if (query === null) return text
  return text.slice(0, text.length - query.length - 1) + emoji + ' '
}

/** Lower case, no accents, `œ` → `oe`, `æ` → `ae`. */
export function fold(text: string): string {
  return text.toLowerCase().normalize('NFD').replace(/\p{M}/gu, '').replace(/œ/g, 'oe').replace(/æ/g, 'ae')
}

/** The emoji compared without U+FE0F (counters, default reactions). */
export function emojiKey(emoji: string): string {
  return emoji.replace(/️/g, '')
}

interface Indexed {
  entry: EmojiEntry
  order: number
  codes: string[]
  codeWords: string[][]
  name: string
  nameLength: number
  keywords: string[]
  frenchWords: string[]
}

function index(entries: EmojiEntry[]): Indexed[] {
  return entries.map((entry, order) => {
    const codes = entry.n.map(fold)
    const keywords = entry.k.map(fold)
    const name = keywords[0] ?? ''
    return {
      entry, order, codes, name, keywords,
      codeWords: codes.map((code) => code.split(/[_-]/)),
      nameLength: [...name].length,
      frenchWords: keywords.flatMap((keyword) => keyword.split(/[ \-'’]/)),
    }
  })
}

/** The best score of an emoji for a folded query (0 is best), and the code to show; null: not offered. */
function score(item: Indexed, query: string): { score: number; code: string } | null {
  const codeTests = [
    (at: number) => item.codes[at] === query,
    (at: number) => item.codes[at].startsWith(query),
    (at: number) => item.codeWords[at].some((word) => word.startsWith(query)),
  ]
  for (const [rank, test] of codeTests.entries()) {
    const at = item.codes.findIndex((_, i) => test(i))
    if (at >= 0) return { score: rank, code: item.entry.n[at] }
  }
  const first = item.entry.n[0]
  if (item.name.startsWith(query)) return { score: 3, code: first }
  if (item.keywords.includes(query)) return { score: 4, code: first }
  if (item.frenchWords.some((w) => w.startsWith(query))) return { score: 5, code: first }
  return null
}

const QUICK = BUILT_IN_QUICK_REACTIONS.map(emojiKey)

let loaded: Indexed[] | null = null
let loading: Promise<Indexed[]> | null = null

/**
 * The list, loaded once on the first `:` typed so that the first page load stays light. Resolves to
 * the same list on each call.
 */
export function loadEmojis(): Promise<EmojiEntry[]> {
  loading ??= import('./emoji.json').then((module) => (loaded = index(module.default as EmojiEntry[])))
  return loading.then((list) => list.map((item) => item.entry))
}

/** Whether `loadEmojis` finished: until then `emojiSuggestions` offers nothing. */
export function emojisLoaded(): boolean {
  return loaded !== null
}

/** At most 8 rows for a query (see the spec's « Recherche et classement »). Empty until the list is loaded. */
export function emojiSuggestions(query: string, usage: EmojiUsage = {}): EmojiSuggestion[] {
  if (!loaded) return []
  const folded = fold(query)
  if (!folded) return []
  const counts = new Map(Object.entries(usage).map(([emoji, count]) => [emojiKey(emoji), count]))
  const found: { item: Indexed; score: number; code: string; uses: number; quick: number }[] = []
  for (const item of loaded) {
    const match = score(item, folded)
    if (!match) continue
    const key = emojiKey(item.entry.e)
    const quick = QUICK.indexOf(key)
    found.push({ item, ...match, uses: counts.get(key) ?? 0, quick: quick < 0 ? 0 : 1 })
  }
  found.sort((a, b) =>
    a.score - b.score
    || b.uses - a.uses
    || b.quick - a.quick
    || (a.score === 3 ? a.item.nameLength - b.item.nameLength : 0)
    || a.item.order - b.item.order)
  return found.slice(0, MAX_EMOJI_SUGGESTIONS).map((f) => ({ emoji: f.item.entry.e, code: f.code }))
}

const USAGE_KEY = 'bije.emojiUsage'

/** The choices counted on this device; empty when the storage is blocked or holds something else. */
export function emojiUsage(): EmojiUsage {
  try {
    const stored: unknown = JSON.parse(localStorage.getItem(USAGE_KEY) ?? '{}')
    if (!stored || typeof stored !== 'object' || Array.isArray(stored)) return {}
    return Object.fromEntries(Object.entries(stored).filter(([, n]) => typeof n === 'number' && n > 0))
  } catch {
    return {}
  }
}

/** One more choice of this emoji in the menu; returns the new counters. */
export function countEmojiChoice(emoji: string): EmojiUsage {
  const usage = emojiUsage()
  const key = emojiKey(emoji)
  usage[key] = (usage[key] ?? 0) + 1
  try {
    localStorage.setItem(USAGE_KEY, JSON.stringify(usage))
  } catch {
    // Storage blocked: the menu keeps its order for this page only.
  }
  return usage
}
