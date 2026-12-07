// Port of ios/BijeKit/Sources/BijeKit/Presentation/Mentions.swift.
// `@Name` mentions, same rule as the server (`server/src/mentions.rs`): `@` at the start or after a
// non-word character, a member's display name (case-insensitive), then the end, a non-word character
// or a sentence-ending `.`; the longest name wins where several match at one `@`.
import { graphemes, graphemesAt, isLetterOrNumber, isNewline } from './chars'

export const BOT_ID = '00000000-0000-4000-8000-000000000001'
export const BOT_NAME = 'ia'

/** UTF-16 offsets into the JS string, end exclusive, `@` included. */
export interface MentionRange { start: number; end: number }

const isWordChar = (char: string): boolean => isLetterOrNumber(char) || char === '_'
const lower = (text: string): string => text.toLocaleLowerCase('fr')

/** Ranges of the mentions of `names` in `text`. */
export function mentionRanges(text: string, names: string[]): MentionRange[] {
  const candidates = names.filter((n) => n !== '').map(graphemes).sort((a, b) => b.length - a.length)
  const chars = graphemesAt(text)
  const result: MentionRange[] = []
  const offset = (i: number) => (i < chars.length ? chars[i].index : text.length)
  let i = 0
  while (i < chars.length) {
    const at = i
    i += 1
    if (chars[at].char !== '@') continue
    if (at > 0 && isWordChar(chars[at - 1].char)) continue
    for (const name of candidates) {
      // Case-insensitive, anchored right after the `@`, Character by Character.
      if (at + 1 + name.length > chars.length) continue
      if (!name.every((c, k) => lower(c) === lower(chars[at + 1 + k].char))) continue
      const end = at + 1 + name.length
      if (!endsAtBoundary(chars.slice(end).map((c) => c.char))) continue
      result.push({ start: chars[at].index, end: offset(end) })
      i = end
      break
    }
  }
  return result
}

/** A member as the mentions see it: the real name, and the nickname in this group (#261). */
export interface MentionMember { user_id: string; display_name: string; nickname?: string | null }

/**
 * The names a mention may use (#261): every real name first, then the nicknames. `mentionRanges` sorts them by
 * length with a stable sort, so a real name wins a tie with a nickname.
 */
export function mentionNamesOf(members: MentionMember[]): string[] {
  const names = [...members.map((m) => m.display_name), ...members.map((m) => m.nickname ?? '')].filter((n) => n !== '')
  return [...new Set(names)]
}

/** Who `text` mentions, each person once, in order; a real name wins a tie with someone else's nickname. */
export function mentionedUserIds(text: string, members: MentionMember[]): string[] {
  const same = (a: string, b: string) => lower(a) === lower(b)
  const ids: string[] = []
  for (const range of mentionRanges(text, mentionNamesOf(members))) {
    const name = text.slice(range.start + 1, range.end)
    const who = members.find((m) => same(m.display_name, name)) ?? members.find((m) => !!m.nickname && same(m.nickname, name))
    if (who && !ids.includes(who.user_id)) ids.push(who.user_id)
  }
  return ids
}

function endsAtBoundary(after: string[]): boolean {
  if (after.length === 0) return true
  if (after[0] === '.') return after.length < 2 || !isWordChar(after[1])
  return !isWordChar(after[0])
}

// The « @ » list of the composer. The caret is assumed at the end of the text, where one types a mention.

/** Rows the « @ » list shows before it scrolls; every matching name is listed. */
export const VISIBLE_SUGGESTIONS = 5

/** Index (in Characters) of the last `@`, -1 if none. */
function lastAt(chars: string[]): number {
  return chars.lastIndexOf('@')
}

/**
 * What follows the last `@` that can start a mention (not inside a word such as an e-mail address,
 * no line break, at most 40 characters); null when no mention is being typed.
 */
export function mentionQuery(text: string): string | null {
  const chars = graphemes(text)
  const at = lastAt(chars)
  if (at < 0) return null
  if (at > 0 && isWordChar(chars[at - 1])) return null
  const query = chars.slice(at + 1)
  if (query.some(isNewline) || query.length > 40) return null
  return query.join('')
}

/** Case- and accent-insensitive form (Swift `folding(options: [.caseInsensitive, .diacriticInsensitive])`). */
function fold(text: string): string {
  return text.toLocaleLowerCase('fr').normalize('NFD').replace(/\p{M}/gu, '').normalize('NFC')
}

/** ≈ `localizedStandardCompare`. */
const collator = new Intl.Collator('fr', { numeric: true, sensitivity: 'base' })

/**
 * Names that start with `query`, or have a later word that does (case and accents ignored), sorted:
 * « ia » first whenever it matches, then the other AI personas (`botNames`), then people;
 * `nicknames` (real name → nickname in this group) are searched too, and people sort by the name shown; every match (the list scrolls past VISIBLE_SUGGESTIONS rows).
 */
export function mentionSuggestions(query: string, names: string[], botNames: string[] = [], nicknames: Record<string, string> = {}): string[] {
  const wanted = fold(query)
  const bot = fold(BOT_NAME)
  const bots = new Set(botNames.map(fold))
  const rank = (name: string): number => {
    const folded = fold(name)
    return folded === bot ? 0 : bots.has(folded) ? 1 : 2
  }
  const matches = (name: string): boolean => {
    const folded = fold(name)
    return wanted === '' || folded.startsWith(wanted)
      || folded.split(' ').some((word) => word !== '' && word.startsWith(wanted))
  }
  // A nickname (#261) is searched too and leads the row, but the real name is what gets written.
  const shown = (name: string): string => nicknames[name] ?? name
  return names
    .filter((name) => matches(name) || (nicknames[name] !== undefined && matches(nicknames[name])))
    .sort((lhs, rhs) => rank(lhs) - rank(rhs) || collator.compare(shown(lhs), shown(rhs)))
}

/** What the « @ » list shows: `rows` first, then `folded` under one « IA (n) » row the user unfolds. */
export interface MentionMenu {
  rows: string[]
  folded: string[]
}

/**
 * With no letter typed: people first, the AI personas folded under one row (« ia » first among them).
 * With a letter: every match flat, in `mentionSuggestions` order, nothing folded.
 */
export function mentionMenu(query: string, names: string[], botNames: string[] = [], nicknames: Record<string, string> = {}): MentionMenu {
  const all = mentionSuggestions(query, names, botNames, nicknames)
  if (query !== '') return { rows: all, folded: [] }
  const bots = new Set([BOT_NAME, ...botNames].map(fold))
  return { rows: all.filter((n) => !bots.has(fold(n))), folded: all.filter((n) => bots.has(fold(n))) }
}

/** The names the « @ » list may offer: a deleted account (#86) and the system account (#213) never are. */
export function mentionCandidates(users: { display_name: string; kind?: string; deleted?: boolean }[]): string[] {
  return users.filter((u) => !u.deleted && u.kind !== 'system').map((u) => u.display_name)
}

/** The AI personas among `users` (`kind == "bot"`), listed after « ia » in the « @ » list. */
export function mentionBotNames(users: { display_name: string; kind?: string; deleted?: boolean }[]): string[] {
  return users.filter((u) => !u.deleted && u.kind === 'bot').map((u) => u.display_name)
}

/** Replaces the mention being typed with `@<name> `. */
export function completeMention(text: string, name: string): string {
  if (mentionQuery(text) === null) return text
  const chars = graphemes(text)
  return chars.slice(0, lastAt(chars)).join('') + '@' + name + ' '
}

/** A row of the « @ » list: a name to mention, or the « IA (n) » row that folds the AI personas. */
export type MentionRow =
  | { kind: 'name'; name: string; ai: boolean }
  | { kind: 'fold'; count: number; unfolded: boolean }

/** The rows shown for `menu`: people, then the « IA (n) » row, then the AI personas once unfolded. */
export function mentionRows(menu: MentionMenu, unfolded: boolean): MentionRow[] {
  const rows: MentionRow[] = menu.rows.map((name) => ({ kind: 'name', name, ai: false }))
  if (menu.folded.length === 0) return rows
  rows.push({ kind: 'fold', count: menu.folded.length, unfolded })
  if (unfolded) rows.push(...menu.folded.map((name): MentionRow => ({ kind: 'name', name, ai: true })))
  return rows
}

/** The row's id for the keyboard selection: no name can be the fold row's (a name's id starts with `@`). */
export function mentionRowId(row: MentionRow): string {
  return row.kind === 'fold' ? 'ia-fold' : `@${row.name}`
}
