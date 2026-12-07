// Message search (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md): the fold, the words, the
// match and the line a result shows (shared cases: contract/cases/message_search.json), the pages of results, the
// navigation from one result to the next inside a conversation, and the walk back through the history to a message
// the browser does not hold yet.

import { ApiError } from '../api/client'
import type { Message, SearchPage, Uuid } from '../api/types'

export const SEARCH_TEXT = {
  section: 'Messages',
  searching: 'Recherche dans les messages…',
  none: 'Aucun message',
  noneHere: 'Aucun message trouvé',
  error: 'Impossible de chercher dans les messages.',
  rateLimited: 'Trop de recherches, réessaie dans un instant.',
  unavailableHere: 'La recherche n’est pas disponible sur ce serveur.',
  retry: 'Réessayer',
  /** The magnifier of the header, and the field it opens. */
  open: 'Rechercher dans la conversation',
  close: 'Fermer',
  older: 'Plus ancien',
  newer: 'Plus récent',
  results: 'Résultats',
  jumping: 'Chargement du message…',
  tooOld: 'Ce message est trop ancien pour être affiché.',
} as const

/** Below this many characters (spaces trimmed), nothing is asked. */
export const SEARCH_MIN_CHARS = 2
export const SEARCH_MAX_CHARS = 100
export const SEARCH_DEBOUNCE_MS = 300
export const SEARCH_PAGE_SIZE = 30
const MAX_TERMS = 10
/** The excerpt starts near its first word found once that one starts past this index… */
const CUT_AFTER = 30
/** …at the word holding the character this far before it. */
const CUT_BACK = 20

// MARK: Rule

const MARK = /\p{M}/u

/** One character folded on its own: lowercase, NFD, marks U+0300–U+036F dropped, apostrophes, œ æ ß spelt out. */
function foldChar(c: string): string {
  if (c < '\u0080') return c.toLowerCase()
  return c.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[’‘ʼ]/g, "'").replace(/œ/g, 'oe').replace(/æ/g, 'ae').replace(/ß/g, 'ss')
}

/** Case, accents, typographic apostrophes and œ/æ/ß ignored (the server's `bije_fold`). */
export function fold(text: string): string {
  let out = ''
  for (const c of text) out += foldChar(c)
  return out
}

/** The folded text, and for each of its UTF-16 units the original character it comes from (start and end). */
function foldedWithMap(text: string): { folded: string; starts: number[]; ends: number[] } {
  let folded = ''
  const starts: number[] = []
  const ends: number[] = []
  let at = 0
  for (const c of text) {
    const f = foldChar(c)
    folded += f
    for (let k = 0; k < f.length; k++) {
      starts.push(at)
      ends.push(at + c.length)
    }
    at += c.length
  }
  return { folded, starts, ends }
}

/** The query's words: split on whitespace, repeats dropped (before folding), the first 10 kept. */
export function terms(query: string): string[] {
  const words: string[] = []
  for (const word of query.split(/\s+/u)) {
    if (words.length === MAX_TERMS) break
    if (word !== '' && !words.includes(word)) words.push(word)
  }
  return words
}

/** The text holds every word, anywhere, in any order (an empty folded word matches anything). */
export function matches(text: string, query: string): boolean {
  const folded = fold(text)
  return terms(query).every((t) => folded.includes(fold(t)))
}

/** The query sent: trimmed, 2 characters at least (else null), cut at 100. */
export function searchQuery(text: string): string | null {
  const chars = [...text.trim()]
  if (chars.length < SEARCH_MIN_CHARS) return null
  return chars.slice(0, SEARCH_MAX_CHARS).join('').trim()
}

/** Ranges [start, end) of `text` in UTF-16 units: leftmost, the longest word at a position, no overlap, whole
 * characters and the combining marks after the last one. */
function ranges(text: string, folded: string[]): [number, number][] {
  const words = folded.filter((t) => t !== '')
  if (!words.length) return []
  const map = foldedWithMap(text)
  const found: [number, number][] = []
  let i = 0
  while (i < map.folded.length) {
    let best = ''
    for (const t of words) if (t.length > best.length && map.folded.startsWith(t, i)) best = t
    if (!best) {
      i++
      continue
    }
    const start = map.starts[i]
    let end = map.ends[i + best.length - 1]
    while (end < text.length) {
      const next = String.fromCodePoint(text.codePointAt(end)!)
      if (!MARK.test(next)) break
      end += next.length
    }
    found.push([start, end])
    i += best.length
    while (i < map.folded.length && map.starts[i] < end) i++
  }
  return found
}

export interface Excerpt {
  text: string
  /** The words found, in bold: [start, end) in UTF-16 units of `text`. */
  highlights: [number, number][]
}

/**
 * The line a result shows: the first text (body, transcript, file name) that holds a word, else the first that is not
 * empty; whitespace runs made one space; cut before a far first word, at a word, behind « … ».
 */
export function excerpt(query: string, sources: { body: string; transcript: string | null; fileName: string | null }): Excerpt {
  const folded = terms(query).map(fold)
  const candidates = [sources.body, sources.transcript, sources.fileName].filter((t): t is string => !!t)
  const holds = (text: string) => {
    const f = fold(text)
    return folded.some((t) => t !== '' && f.includes(t))
  }
  const source = candidates.find(holds) ?? candidates[0] ?? ''
  let text = source.replace(/\s+/gu, ' ').trim()
  let highlights = ranges(text, folded)
  if (highlights.length && highlights[0][0] > CUT_AFTER) {
    const space = text.lastIndexOf(' ', highlights[0][0] - CUT_BACK)
    if (space >= 0) {
      text = `…${text.slice(space + 1)}`
      highlights = ranges(text, folded)
    }
  }
  return { text, highlights }
}

// MARK: Result rows

const SIGNS: Partial<Record<Message['kind'], string>> = { image: '📷', voice: '🎤', file: '📎', poll: '📊', bijou: '💎', video: '🎬' }

export interface ResultLine extends Excerpt {
  /** The kind's sign before the line, as in the conversation list's preview; '' for a text, or when the line
   * starts with it already (a poll's or a Bijou card's fallback text). */
  sign: string
}

export function resultLine(query: string, message: Pick<Message, 'kind' | 'body' | 'voice' | 'file'>): ResultLine {
  const line = excerpt(query, { body: message.body, transcript: message.voice?.transcript ?? null, fileName: message.file?.name ?? null })
  const sign = SIGNS[message.kind] ?? ''
  return { ...line, sign: sign && !line.text.startsWith(sign) ? sign : '' }
}

/** The line cut into plain and bold parts. */
export function lineParts(line: Excerpt): { text: string; bold: boolean }[] {
  const parts: { text: string; bold: boolean }[] = []
  let at = 0
  for (const [start, end] of line.highlights) {
    if (start > at) parts.push({ text: line.text.slice(at, start), bold: false })
    parts.push({ text: line.text.slice(start, end), bold: true })
    at = end
  }
  if (at < line.text.length) parts.push({ text: line.text.slice(at), bold: false })
  return parts
}

/** Above a result inside a conversation: « Toi », or the name the conversation shows (nickname included). */
export function resultAuthor(isMine: boolean, authorName: string): string {
  return isMine ? 'Toi' : authorName
}

/** Before the line in the list's « Messages »: « Toi : » for mine, « Léa : » in a group, nothing else. */
export function resultPrefix(opts: { isMine: boolean; authorName: string; isGroup: boolean }): string {
  if (opts.isMine) return 'Toi : '
  return opts.isGroup ? `${opts.authorName} : ` : ''
}

// MARK: Pages of results

/** One page: newest first, `before` the previous page's `next_before` (null for the first). */
export type SearchLoader = (query: string, before: Uuid | null, signal: AbortSignal) => Promise<SearchPage>

/** `loading`: a page is on its way (the first while `messages` is empty); a failure is the last page's. */
export type SearchPhase = 'idle' | 'loading' | 'ready' | 'error' | 'rateLimited' | 'unavailable'

export interface MessageSearchState {
  /** The query searched; '' under 2 characters (`idle`). */
  query: string
  messages: Message[]
  phase: SearchPhase
  /** The `before` of the next page; null at the end. */
  next: Uuid | null
}

const IDLE: MessageSearchState = { query: '', messages: [], phase: 'idle', next: null }

function failurePhase(error: unknown): SearchPhase {
  if (error instanceof ApiError && error.status === 404) return 'unavailable'
  if (error instanceof ApiError && error.status === 429) return 'rateLimited'
  return 'error'
}

export function failed(phase: SearchPhase): boolean {
  return phase === 'error' || phase === 'rateLimited' || phase === 'unavailable'
}

/**
 * The search of one field: from 2 characters, 300 ms after the last key, the first page; the next ones on demand.
 * A new query aborts the request under way and drops its answer.
 */
export class MessageSearch {
  state: MessageSearchState = IDLE
  private generation = 0
  private timer: ReturnType<typeof setTimeout> | null = null
  private controller: AbortController | null = null
  /** The next page under way. */
  private more: Promise<boolean> | null = null

  constructor(private load: SearchLoader, private onChange: (state: MessageSearchState) => void, private debounceMs = SEARCH_DEBOUNCE_MS) {}

  /** The field's text changed. */
  search(text: string): void {
    const query = searchQuery(text) ?? ''
    if (query === this.state.query) return
    this.stop()
    if (query === '') {
      this.set(IDLE)
      return
    }
    this.set({ query, messages: [], phase: 'loading', next: null })
    this.timer = setTimeout(() => {
      this.timer = null
      void this.fetch(null)
    }, this.debounceMs)
  }

  /**
   * The next page (the end of the list came into view, or ↑ on the last result): true when results were added. After
   * a next page that failed (error, 429), it is asked again: ↑ must not go dead behind the hidden list.
   */
  loadMore(): Promise<boolean> {
    if (this.more) return this.more
    const { phase, next, messages } = this.state
    const again = (phase === 'error' || phase === 'rateLimited') && messages.length > 0
    if ((phase !== 'ready' && !again) || next === null) return Promise.resolve(false)
    return this.nextPage(next)
  }

  /** « Réessayer »: the page that failed, again. */
  retry(): void {
    if (!failed(this.state.phase)) return
    if (this.state.messages.length && this.state.next !== null) void this.nextPage(this.state.next)
    else void this.fetch(null)
  }

  /** Nothing arrives any more (the field closed, the screen went). */
  stop(): void {
    this.generation += 1
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    this.controller?.abort()
    this.controller = null
    this.more = null
  }

  private nextPage(before: Uuid): Promise<boolean> {
    const more = this.fetch(before).finally(() => {
      if (this.more === more) this.more = null
    })
    this.more = more
    return more
  }

  private set(patch: Partial<MessageSearchState>): void {
    this.state = { ...this.state, ...patch }
    this.onChange(this.state)
  }

  private async fetch(before: Uuid | null): Promise<boolean> {
    const mine = this.generation
    const controller = new AbortController()
    this.controller = controller
    this.set({ phase: 'loading' })
    try {
      const page = await this.load(this.state.query, before, controller.signal)
      if (mine !== this.generation) return false
      const known = new Set(this.state.messages.map((m) => m.id))
      const added = page.messages.filter((m) => !known.has(m.id))
      this.set({ messages: [...this.state.messages, ...added], phase: 'ready', next: page.next_before ?? null })
      return added.length > 0
    } catch (error) {
      if (mine !== this.generation) return false
      this.set({ phase: failurePhase(error) })
      return false
    } finally {
      if (this.controller === controller) this.controller = null
    }
  }
}

// MARK: Navigation inside a conversation (results newest first: index 0 is the newest)

/** « 3 sur 12 », « 3 sur 12+ » while pages are left. */
export function positionLabel(index: number, count: number, hasMore: boolean): string {
  return `${index + 1} sur ${count}${hasMore ? '+' : ''}`
}

/** ↑ « Plus ancien »: off on the last result only (the last loaded one with a page left loads it). */
export function canGoOlder(index: number, count: number, hasMore: boolean): boolean {
  return index < count - 1 || hasMore
}

/** ↓ « Plus récent »: off on the first result. */
export function canGoNewer(index: number): boolean {
  return index > 0
}

// MARK: Results from the Bijoux of the conversation (spec docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md)

/** A result of the discussion of a Bijou born here: listed, but ↑/↓ and « 3 sur 12 » leave it out. */
export function isElsewhere(message: Pick<Message, 'conversation_id'>, conversationId: Uuid): boolean {
  return message.conversation_id !== conversationId
}

/** Above such a result: « 💎 Pique-nique · Toi ». */
export function elsewhereAuthor(discussionTitle: string, author: string): string {
  return `💎 ${discussionTitle} · ${author}`
}

/** ↑: the next result of this conversation older than `index` (a higher index) among those loaded, else null. */
export function olderHere(messages: Pick<Message, 'conversation_id'>[], conversationId: Uuid, index: number): number | null {
  for (let i = index + 1; i < messages.length; i++) if (!isElsewhere(messages[i], conversationId)) return i
  return null
}

/** ↓: the next result of this conversation newer than `index`, else null. */
export function newerHere(messages: Pick<Message, 'conversation_id'>[], conversationId: Uuid, index: number): number | null {
  for (let i = index - 1; i >= 0; i--) if (!isElsewhere(messages[i], conversationId)) return i
  return null
}

/** The result at `index` among this conversation's loaded ones, and how many they are (for « 3 sur 12 »). */
export function positionHere(messages: Pick<Message, 'conversation_id'>[], conversationId: Uuid, index: number): { index: number; count: number } {
  let before = 0
  let count = 0
  messages.forEach((m, i) => {
    if (isElsewhere(m, conversationId)) return
    if (i < index) before += 1
    count += 1
  })
  return { index: before, count }
}

/**
 * ↑ on the last result of this conversation loaded: the next pages of results until one of its own comes; null when
 * none is left (or a page brought nothing, failed included).
 */
export async function olderHereLoading(
  messages: () => Pick<Message, 'conversation_id'>[],
  conversationId: Uuid,
  index: number,
  loadMore: () => Promise<boolean>,
): Promise<number | null> {
  for (;;) {
    const older = olderHere(messages(), conversationId, index)
    if (older !== null) return older
    if (!(await loadMore())) return null
  }
}

// MARK: Going to an old message

/** History pages asked to reach a message, and how many at most (3,000 messages). */
export const JUMP_PAGE_SIZE = 100
export const JUMP_MAX_PAGES = 30

/**
 * Older pages until `found()`, 30 at most. `older()` loads one and says whether anything older is left. With the
 * message's seq known, stops once the oldest message held is at it or before. A failed page throws.
 */
export async function pageBackUntil(
  found: () => boolean,
  older: () => Promise<boolean>,
  options: { oldestSeq: () => number | null; targetSeq?: number | null },
): Promise<boolean> {
  for (let page = 0; ; page++) {
    if (found()) return true
    if (page >= JUMP_MAX_PAGES) return false
    const oldest = options.oldestSeq()
    if (options.targetSeq != null && oldest !== null && oldest <= options.targetSeq) return false
    if (!(await older())) return found()
  }
}
