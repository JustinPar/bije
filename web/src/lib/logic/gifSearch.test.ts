import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { GifPage } from '../api/types'
import { gifCellLabel, GifSearch, type GifSearchState, normalizeGifQuery } from './gifSearch'

const page = (ids: string[], has_next = false): GifPage => ({ items: ids.map((id) => ({ id, title: id, width: 1, height: 1 })), has_next })

describe('GifSearch', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('shows the trends at once, then searches 400 ms after the last key', async () => {
    const calls: string[] = []
    let state!: GifSearchState
    const search = new GifSearch(async (q, p) => { calls.push(`${q}:${p}`); return page([q || 'trend']) }, (s) => (state = s))
    search.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items.map((g) => g.id)).toEqual(['trend'])
    search.search('c')
    search.search('ch')
    search.search('  chat ')
    expect(state.phase).toBe('loading')
    await vi.advanceTimersByTimeAsync(399)
    expect(calls).toEqual([':1'])
    await vi.advanceTimersByTimeAsync(1)
    expect(calls).toEqual([':1', 'chat:1'])
    expect(state.items.map((g) => g.id)).toEqual(['chat'])
    search.search('chat ')
    await vi.advanceTimersByTimeAsync(500)
    expect(calls).toHaveLength(2)
    search.search('')
    await vi.advanceTimersByTimeAsync(400)
    expect(state.items.map((g) => g.id)).toEqual(['trend'])
  })

  it('cancels the request under way, and an outdated answer never wins', async () => {
    const signals: AbortSignal[] = []
    const answers: ((p: GifPage) => void)[] = []
    let state!: GifSearchState
    const search = new GifSearch((_q, _p, signal) => { signals.push(signal); return new Promise((resolve) => answers.push(resolve)) }, (s) => (state = s))
    search.search('lent')
    await vi.advanceTimersByTimeAsync(400)
    search.search('vite')
    expect(signals[0].aborted).toBe(true)
    await vi.advanceTimersByTimeAsync(400)
    answers[1](page(['vite']))
    await vi.advanceTimersByTimeAsync(0)
    answers[0](page(['lent']))
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items.map((g) => g.id)).toEqual(['vite'])
  })

  it('says empty or unavailable', async () => {
    let state!: GifSearchState
    const search = new GifSearch(async (q) => { if (q === 'panne') throw new Error('503'); return page([]) }, (s) => (state = s))
    search.search('rien')
    await vi.advanceTimersByTimeAsync(400)
    expect(state.phase).toBe('empty')
    search.search('panne')
    await vi.advanceTimersByTimeAsync(400)
    expect(state.phase).toBe('unavailable')
    expect(state.items).toEqual([])
  })

  it('loads the next page near the end, one at a time, and keeps the list when it fails', async () => {
    const calls: number[] = []
    let state!: GifSearchState
    const search = new GifSearch(async (_q, p) => {
      calls.push(p)
      if (p === 3) throw new Error('offline')
      return page(Array.from({ length: 24 }, (_, i) => `p${p}-${i}`), true)
    }, (s) => (state = s))
    search.start()
    await vi.advanceTimersByTimeAsync(0)
    search.loadMore(state.items[10])
    search.loadMore(state.items[20])
    search.loadMore(state.items[21])
    await vi.advanceTimersByTimeAsync(0)
    expect(calls).toEqual([1, 2])
    expect(state.items).toHaveLength(48)
    search.loadMore(state.items[47])
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items).toHaveLength(48)
    expect(state.hasNext).toBe(false)
    expect(state.phase).toBe('results')
  })

  it('drops duplicate ids inside a page and across pages', async () => {
    let state!: GifSearchState
    const search = new GifSearch(async (_q, p) => (p === 1 ? page(['a', 'b', 'a', 'c', 'c', ...Array.from({ length: 20 }, (_, i) => `x${i}`)], true) : page(['c', 'n1', 'n1', 'a', 'n2'])), (s) => (state = s))
    search.start()
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items.slice(0, 3).map((g) => g.id)).toEqual(['a', 'b', 'c'])
    expect(state.items).toHaveLength(23)
    search.loadMore(state.items[22])
    await vi.advanceTimersByTimeAsync(0)
    expect(state.items.map((g) => g.id).slice(23)).toEqual(['n1', 'n2'])
  })

  it('never loads more while a new query\'s first page is pending', async () => {
    const calls: string[] = []
    const answers: ((p: GifPage) => void)[] = []
    let state!: GifSearchState
    const search = new GifSearch((q, p) => { calls.push(`${q}:${p}`); return new Promise((resolve) => answers.push(resolve)) }, (s) => (state = s))
    search.start()
    answers[0](page(Array.from({ length: 24 }, (_, i) => `t${i}`), true))
    await vi.advanceTimersByTimeAsync(0)
    const old = state.items[23]
    search.search('chat')
    search.loadMore(old)
    await vi.advanceTimersByTimeAsync(400)
    search.loadMore(old)
    expect(calls).toEqual([':1', 'chat:1'])
    answers[1](page(Array.from({ length: 24 }, (_, i) => `c${i}`), true))
    await vi.advanceTimersByTimeAsync(0)
    search.loadMore(state.items[23])
    expect(calls).toEqual([':1', 'chat:1', 'chat:2'])
  })
})

describe('normalizeGifQuery and gifCellLabel', () => {
  it('trims to 100 characters, and labels a cell with its title or « GIF »', () => {
    expect(normalizeGifQuery('  chat  ')).toBe('chat')
    expect(normalizeGifQuery('é'.repeat(120))).toBe('é'.repeat(100))
    expect(gifCellLabel({ id: 'a', title: ' ', width: 1, height: 1 })).toBe('GIF')
    expect(gifCellLabel({ id: 'a', title: 'Bravo', width: 1, height: 1 })).toBe('Bravo')
  })
})
