// The GIF panel's search (#13): the trends without text; a search 400 ms after the last key; any newer
// request aborts the one under way and an outdated answer is dropped; pages follow near the grid's end,
// never while a new query's first page is pending.
import type { GifItem, GifPage } from '../api/types'
import { GIF_TEXT } from './animated'

export const GIF_DEBOUNCE_MS = 400
export const GIF_LAST_PAGE = 20
export const GIF_PREFETCH = 6
export const GIF_QUERY_MAX = 100

export type GifLoader = (query: string, page: number, signal: AbortSignal) => Promise<GifPage>
export type GifPhase = 'loading' | 'results' | 'empty' | 'unavailable'
export interface GifSearchState {
  query: string
  items: GifItem[]
  phase: GifPhase
  hasNext: boolean
}

/** Trimmed, at most 100 characters (the server's limit). */
export function normalizeGifQuery(text: string): string {
  return [...text.trim()].slice(0, GIF_QUERY_MAX).join('')
}

export function gifCellLabel(gif: GifItem): string {
  return gif.title.trim() || GIF_TEXT.badge
}

/** The items not yet known, each id once (the provider may repeat a GIF inside a page or across pages). */
function uniqueGifs(items: GifItem[], known = new Set<string>()): GifItem[] {
  return items.filter((g) => !known.has(g.id) && known.add(g.id))
}

export class GifSearch {
  state: GifSearchState = { query: '', items: [], phase: 'loading', hasNext: false }
  private page = 0
  private generation = 0
  private timer: ReturnType<typeof setTimeout> | null = null
  private controller: AbortController | null = null
  private loadingMore = false

  constructor(private load: GifLoader, private onChange: (state: GifSearchState) => void, private debounceMs = GIF_DEBOUNCE_MS) {}

  /** The trends, at once (the panel just opened). */
  start(): void {
    this.restart('', false)
  }

  search(text: string): void {
    const query = normalizeGifQuery(text)
    if (query === this.state.query) return
    this.restart(query, true)
  }

  loadMore(item: GifItem): void {
    const index = this.state.items.findIndex((g) => g.id === item.id)
    // Only on settled results: while a first page is pending, the items on screen are the previous query's.
    if (this.state.phase !== 'results' || !this.state.hasNext || this.loadingMore || this.page >= GIF_LAST_PAGE || index < this.state.items.length - GIF_PREFETCH) return
    this.loadingMore = true
    const mine = this.generation
    const next = this.page + 1
    const controller = new AbortController()
    this.controller = controller
    this.load(this.state.query, next, controller.signal).then(
      (more) => {
        if (mine !== this.generation) return
        this.loadingMore = false
        this.page = next
        this.set({ items: [...this.state.items, ...uniqueGifs(more.items, new Set(this.state.items.map((g) => g.id)))], hasNext: more.has_next })
      },
      () => {
        if (mine !== this.generation) return
        this.loadingMore = false
        this.set({ hasNext: false })
      },
    )
  }

  /** The panel closed: nothing more arrives. */
  stop(): void {
    this.generation += 1
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    this.controller?.abort()
    this.controller = null
  }

  private set(patch: Partial<GifSearchState>): void {
    this.state = { ...this.state, ...patch }
    this.onChange(this.state)
  }

  private restart(query: string, wait: boolean): void {
    this.stop()
    this.loadingMore = false
    this.set({ query, phase: 'loading', hasNext: false })
    const mine = this.generation
    const go = () => {
      this.timer = null
      const controller = new AbortController()
      this.controller = controller
      this.load(query, 1, controller.signal).then(
        (first) => {
          if (mine !== this.generation) return
          this.page = 1
          this.set({ items: uniqueGifs(first.items), hasNext: first.has_next, phase: first.items.length ? 'results' : 'empty' })
        },
        () => {
          if (mine !== this.generation) return
          this.set({ items: [], hasNext: false, phase: 'unavailable' })
        },
      )
    }
    if (wait) this.timer = setTimeout(go, this.debounceMs)
    else go()
  }
}
