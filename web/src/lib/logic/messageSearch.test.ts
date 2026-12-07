import { readFileSync } from 'node:fs'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { ApiError } from '../api/client'
import type { Message, SearchPage } from '../api/types'
import {
  canGoNewer, canGoOlder, elsewhereAuthor, excerpt, fold, isElsewhere, JUMP_MAX_PAGES, lineParts, matches, MessageSearch, newerHere, olderHere, olderHereLoading, pageBackUntil,
  positionHere, positionLabel, resultAuthor, resultLine, resultPrefix, searchQuery, terms,
  type MessageSearchState, type SearchLoader,
} from './messageSearch'

// Shared with the server and the other clients: contract/cases/message_search.json.
const cases: {
  fold: { text: string; folded: string }[]
  matches: { name: string; query: string; text: string; matches: boolean }[]
  excerpt: { name: string; query: string; body: string; transcript?: string; file_name?: string; excerpt: string; highlights: string[] }[]
} = JSON.parse(readFileSync(new URL('../../../../contract/cases/message_search.json', import.meta.url), 'utf8'))

describe('message search, shared cases', () => {
  it.each(cases.fold.map((c) => [c.text, c] as const))('fold %s', (_, c) => {
    expect(fold(c.text)).toBe(c.folded)
  })

  it.each(cases.matches.map((c) => [c.name, c] as const))('matches: %s', (_, c) => {
    expect(matches(c.text, c.query)).toBe(c.matches)
  })

  it.each(cases.excerpt.map((c) => [c.name, c] as const))('excerpt: %s', (_, c) => {
    const line = excerpt(c.query, { body: c.body, transcript: c.transcript ?? null, fileName: c.file_name ?? null })
    expect(line.text).toBe(c.excerpt)
    expect(line.highlights.map(([start, end]) => line.text.slice(start, end))).toEqual(c.highlights)
  })
})

describe('message search, rules', () => {
  it('words: split on whitespace, repeats dropped before folding, the first 10 kept', () => {
    expect(terms('  Gare   lyon gare Gare ')).toEqual(['Gare', 'lyon', 'gare'])
    expect(terms('a b c d e f g h i j k l')).toEqual(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j'])
    expect(terms('a a b c d e f g h i j k')).toHaveLength(10)
  })

  it('the query sent: trimmed, 2 characters at least, 100 at most', () => {
    expect(searchQuery(' a ')).toBeNull()
    expect(searchQuery('  ab ')).toBe('ab')
    expect(searchQuery('x'.repeat(120))).toBe('x'.repeat(100))
    // Characters, not UTF-16 units: an emoji counts once and is never cut in half.
    expect(searchQuery('😀')).toBeNull()
    expect(searchQuery(`${'x'.repeat(99)}😀😀`)).toBe(`${'x'.repeat(99)}😀`)
  })

  it('highlights are UTF-16 offsets, emoji before them included', () => {
    const line = excerpt('gare', { body: '😀 la gare', transcript: null, fileName: null })
    expect(line.highlights).toEqual([[6, 10]])
  })

  it('a far match after an emoji still cuts at a word', () => {
    const line = excerpt('gare', { body: `😀 ${'mot '.repeat(10)}la gare`, transcript: null, fileName: null })
    expect(line.text).toBe('…mot mot mot mot la gare')
    expect(line.highlights.map(([a, b]) => line.text.slice(a, b))).toEqual(['gare'])
  })

  it('a kind sign before the line, as in the conversation list', () => {
    const m = (kind: Message['kind'], body: string, extra: Partial<Message> = {}) => ({ kind, body, voice: null, file: null, ...extra })
    expect(resultLine('salut', m('text', 'Salut'))).toEqual({ text: 'Salut', highlights: [[0, 5]], sign: '' })
    expect(resultLine('plage', m('image', 'Plage')).sign).toBe('📷')
    const voice = { duration_ms: 1000, status: 'done' as const, transcript: 'à samedi', summary: null, audio_expired: false }
    expect(resultLine('samedi', m('voice', '', { voice }))).toMatchObject({ text: 'à samedi', sign: '🎤' })
    expect(resultLine('facture', m('file', 'Voilà', { file: { name: 'Facture.pdf', size: 1, mime: 'application/pdf' } })))
      .toMatchObject({ text: 'Facture.pdf', sign: '📎' })
    expect(resultLine('jules', m('video', 'Le premier pas de Jules'))).toMatchObject({ text: 'Le premier pas de Jules', sign: '🎬' })
    // The fallback text of a poll or a Bijou card starts with its sign already.
    expect(resultLine('quand', m('poll', '📊 Sondage : Quand ?')).sign).toBe('')
    expect(resultLine('apero', m('bijou', '💎 Bijou : Apéro')).sign).toBe('')
  })

  it('the line in plain and bold parts', () => {
    expect(lineParts({ text: 'La salle', highlights: [[0, 2], [6, 8]] })).toEqual([
      { text: 'La', bold: true }, { text: ' sal', bold: false }, { text: 'le', bold: true },
    ])
  })

  it('the author above a result in a conversation: « Toi » for me, the name the conversation shows otherwise', () => {
    expect(resultAuthor(true, 'Léa')).toBe('Toi')
    expect(resultAuthor(false, 'Le Baron @Rob')).toBe('Le Baron @Rob')
  })

  it('before the line in the list: « Nom : » in a group, « Toi : » for mine, bare otherwise', () => {
    expect(resultPrefix({ isMine: true, authorName: 'Léa', isGroup: false })).toBe('Toi : ')
    expect(resultPrefix({ isMine: true, authorName: 'Léa', isGroup: true })).toBe('Toi : ')
    expect(resultPrefix({ isMine: false, authorName: 'Léa', isGroup: true })).toBe('Léa : ')
    expect(resultPrefix({ isMine: false, authorName: 'Léa', isGroup: false })).toBe('')
  })
})

describe('in-conversation navigation', () => {
  it('« 3 sur 12 », « 3 sur 12+ » while pages are left', () => {
    expect(positionLabel(2, 12, false)).toBe('3 sur 12')
    expect(positionLabel(2, 12, true)).toBe('3 sur 12+')
  })

  it('↑ (older) is off on the last result only, ↓ (newer) on the first', () => {
    expect(canGoOlder(0, 3, false)).toBe(true)
    expect(canGoOlder(2, 3, false)).toBe(false)
    // The last loaded result with a page left: ↑ loads it.
    expect(canGoOlder(2, 3, true)).toBe(true)
    expect(canGoNewer(0)).toBe(false)
    expect(canGoNewer(1)).toBe(true)
  })
})

// The Bijoux of a conversation in its search (spec 2026-11-20): results of their discussions are listed, but ↑/↓ and
// « 3 sur 12 » count the open conversation's only.
describe('results from a Bijou’s discussion', () => {
  const here = (id: string) => ({ id, conversation_id: 'c' })
  const bijou = (id: string) => ({ id, conversation_id: 'b' })
  // Newest first: index 1 and 3 come from the Bijou's discussion.
  const list = [here('m0'), bijou('m1'), here('m2'), bijou('m3'), here('m4')]

  it('tells them apart by their conversation', () => {
    expect(isElsewhere(here('m'), 'c')).toBe(false)
    expect(isElsewhere(bijou('m'), 'c')).toBe(true)
  })

  it('« 💎 <discussion> · <author> » above their line', () => {
    expect(elsewhereAuthor('Pique-nique', 'Toi')).toBe('💎 Pique-nique · Toi')
    expect(elsewhereAuthor('Les 30 ans de Rob', 'Le Baron @Rob')).toBe('💎 Les 30 ans de Rob · Le Baron @Rob')
  })

  it('↑ and ↓ skip them', () => {
    expect(olderHere(list, 'c', 0)).toBe(2)
    expect(olderHere(list, 'c', 2)).toBe(4)
    expect(olderHere(list, 'c', 4)).toBeNull()
    expect(newerHere(list, 'c', 4)).toBe(2)
    expect(newerHere(list, 'c', 2)).toBe(0)
    expect(newerHere(list, 'c', 0)).toBeNull()
    // Nothing of this conversation after a Bijou's results.
    expect(olderHere([here('m0'), bijou('m1')], 'c', 0)).toBeNull()
  })

  it('the count leaves them out', () => {
    expect(positionHere(list, 'c', 0)).toEqual({ index: 0, count: 3 })
    expect(positionHere(list, 'c', 2)).toEqual({ index: 1, count: 3 })
    expect(positionHere(list, 'c', 4)).toEqual({ index: 2, count: 3 })
    const { index, count } = positionHere(list, 'c', 2)
    expect(positionLabel(index, count, true)).toBe('2 sur 3+')
    expect(canGoOlder(2, 3, false)).toBe(false)
  })

  it('↑ on the last result of this conversation loads pages until one of its own comes', async () => {
    const messages = [here('m0'), bijou('m1')]
    const pages = [[bijou('m2'), bijou('m3')], [here('m4')]]
    const loadMore = vi.fn(async () => {
      const page = pages.shift()
      if (!page) return false
      messages.push(...page)
      return true
    })
    expect(await olderHereLoading(() => messages, 'c', 0, loadMore)).toBe(4)
    expect(loadMore).toHaveBeenCalledTimes(2)
    // Held already: nothing loaded.
    expect(await olderHereLoading(() => messages, 'c', 0, loadMore)).toBe(4)
    expect(loadMore).toHaveBeenCalledTimes(2)
    // No page left (or one that failed): null.
    expect(await olderHereLoading(() => messages, 'c', 4, loadMore)).toBeNull()
    expect(loadMore).toHaveBeenCalledTimes(3)
  })
})

describe('MessageSearch', () => {
  const message = (id: string): Message => ({
    id, conversation_id: 'c1', seq: 1, author_id: 'u1', kind: 'text', body: id, media_id: null, reply_to_id: null, client_id: null,
    created_at: '2026-11-05T10:00:00Z', edited_at: null, deleted_at: null,
  })
  const page = (ids: string[], next: string | null = null): SearchPage => ({ messages: ids.map(message), next_before: next })

  /** Every call, answered by hand. */
  function harness() {
    const calls: { query: string; before: string | null; signal: AbortSignal; resolve: (p: SearchPage) => void; reject: (e: unknown) => void }[] = []
    const load: SearchLoader = (query, before, signal) => new Promise((resolve, reject) => calls.push({ query, before, signal, resolve, reject }))
    const changes: MessageSearchState[] = []
    const search = new MessageSearch(load, (s) => changes.push(s))
    // What the screen was last told, else the search's own state (nothing changed yet).
    return { calls, search, state: () => changes.at(-1) ?? search.state }
  }

  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('waits 300 ms without typing, from 2 characters', async () => {
    const { calls, search, state } = harness()
    search.search('a')
    vi.advanceTimersByTime(1000)
    expect(calls).toHaveLength(0)
    expect(state().phase).toBe('idle')
    search.search('ca')
    vi.advanceTimersByTime(200)
    search.search('caf')
    vi.advanceTimersByTime(299)
    expect(calls).toHaveLength(0)
    expect(state()).toMatchObject({ query: 'caf', phase: 'loading', messages: [] })
    vi.advanceTimersByTime(1)
    expect(calls.map((c) => [c.query, c.before])).toEqual([['caf', null]])
  })

  it('follows next_before page after page, then stops', async () => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    calls[0].resolve(page(['m1', 'm2'], 'm2'))
    await vi.runAllTimersAsync()
    expect(state()).toMatchObject({ phase: 'ready', next: 'm2' })
    expect(state().messages.map((m) => m.id)).toEqual(['m1', 'm2'])
    const more = search.loadMore()
    // Asked once, however often the end comes into view.
    void search.loadMore()
    expect(calls.map((c) => c.before)).toEqual([null, 'm2'])
    calls[1].resolve(page(['m3']))
    expect(await more).toBe(true)
    expect(state().messages.map((m) => m.id)).toEqual(['m1', 'm2', 'm3'])
    expect(state().next).toBeNull()
    expect(await search.loadMore()).toBe(false)
    expect(calls).toHaveLength(2)
  })

  it('an answer for another query is dropped, and its request aborted', async () => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    search.search('gare de lyon')
    expect(calls[0].signal.aborted).toBe(true)
    calls[0].resolve(page(['old']))
    await vi.runAllTimersAsync()
    expect(state()).toMatchObject({ query: 'gare de lyon', phase: 'loading', messages: [] })
    calls[1].resolve(page(['new']))
    await vi.runAllTimersAsync()
    expect(state().messages.map((m) => m.id)).toEqual(['new'])
  })

  it('the same query again (spaces aside) asks nothing', () => {
    const { calls, search } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    search.search(' gare ')
    vi.advanceTimersByTime(300)
    expect(calls).toHaveLength(1)
  })

  it('back under 2 characters: idle, nothing arrives any more', async () => {
    const { calls, search, state } = harness()
    search.search('ga')
    vi.advanceTimersByTime(300)
    search.search('g')
    calls[0].resolve(page(['m1']))
    await vi.runAllTimersAsync()
    expect(state()).toMatchObject({ query: '', phase: 'idle', messages: [] })
  })

  it.each([
    [new ApiError(404, 'not_found', ''), 'unavailable'],
    [new ApiError(429, 'rate_limited', ''), 'rateLimited'],
    [new ApiError(0, 'network', ''), 'error'],
    [new ApiError(500, 'internal', ''), 'error'],
  ] as const)('a failure: %s → %s, then « Réessayer » asks again', async (failure, phase) => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    calls[0].reject(failure)
    await vi.runAllTimersAsync()
    expect(state().phase).toBe(phase)
    search.retry()
    expect(state().phase).toBe('loading')
    expect(calls.map((c) => [c.query, c.before])).toEqual([['gare', null], ['gare', null]])
  })

  it('a next page that fails keeps the results; « Réessayer » asks for that page again', async () => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    calls[0].resolve(page(['m1'], 'm1'))
    await vi.runAllTimersAsync()
    const more = search.loadMore()
    calls[1].reject(new ApiError(0, 'network', ''))
    expect(await more).toBe(false)
    expect(state()).toMatchObject({ phase: 'error', next: 'm1' })
    expect(state().messages).toHaveLength(1)
    search.retry()
    expect(calls.map((c) => c.before)).toEqual([null, 'm1', 'm1'])
  })

  it('↑ after a next page that failed asks for it again (loadMore), not a dead button', async () => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    calls[0].resolve(page(['m1'], 'm1'))
    await vi.runAllTimersAsync()
    const first = search.loadMore()
    calls[1].reject(new ApiError(429, 'rate_limited', ''))
    expect(await first).toBe(false)
    expect(state().phase).toBe('rateLimited')
    const again = search.loadMore()
    calls[2].resolve(page(['m2']))
    expect(await again).toBe(true)
    expect(state().messages.map((m) => m.id)).toEqual(['m1', 'm2'])
    expect(calls.map((c) => c.before)).toEqual([null, 'm1', 'm1'])
  })

  it('a page repeating a result keeps it once', async () => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    calls[0].resolve(page(['m1', 'm2'], 'm2'))
    await vi.runAllTimersAsync()
    void search.loadMore()
    calls[1].resolve(page(['m2', 'm3']))
    await vi.runAllTimersAsync()
    expect(state().messages.map((m) => m.id)).toEqual(['m1', 'm2', 'm3'])
  })

  it('stop: nothing arrives any more', async () => {
    const { calls, search, state } = harness()
    search.search('gare')
    vi.advanceTimersByTime(300)
    search.stop()
    expect(calls[0].signal.aborted).toBe(true)
    calls[0].resolve(page(['m1']))
    await vi.runAllTimersAsync()
    expect(state().messages).toEqual([])
  })
})

describe('going to an old message', () => {
  /** A history whose oldest held message is `oldest`, 100 older per page, down to seq 1. */
  function history(oldest: number) {
    const state = { oldest, pages: 0 }
    const older = async () => {
      state.pages++
      state.oldest = Math.max(1, state.oldest - 100)
      return state.oldest > 1
    }
    return { state, older, oldestSeq: () => state.oldest }
  }

  it('pages back until the message is there', async () => {
    const h = history(1000)
    expect(await pageBackUntil(() => h.state.oldest <= 750, h.older, { oldestSeq: h.oldestSeq })).toBe(true)
    expect(h.state.pages).toBe(3)
  })

  it('already there: nothing is loaded', async () => {
    const h = history(1000)
    expect(await pageBackUntil(() => true, h.older, { oldestSeq: h.oldestSeq })).toBe(true)
    expect(h.state.pages).toBe(0)
  })

  it('30 pages at most', async () => {
    const h = history(100_000)
    expect(await pageBackUntil(() => false, h.older, { oldestSeq: h.oldestSeq })).toBe(false)
    expect(h.state.pages).toBe(JUMP_MAX_PAGES)
  })

  it('with its seq known, stops once the oldest message held is at it or before', async () => {
    const h = history(1000)
    expect(await pageBackUntil(() => false, h.older, { oldestSeq: h.oldestSeq, targetSeq: 750 })).toBe(false)
    expect(h.state.pages).toBe(3)
  })

  it('stops at the start of the conversation', async () => {
    const h = history(250)
    expect(await pageBackUntil(() => false, h.older, { oldestSeq: h.oldestSeq })).toBe(false)
    expect(h.state.pages).toBe(3)
  })

  it('a failed page throws', async () => {
    await expect(pageBackUntil(() => false, () => Promise.reject(new Error('offline')), { oldestSeq: () => 500 })).rejects.toThrow('offline')
  })
})
