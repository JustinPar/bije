// Holds the suggestion of each conversation (#217). One request per anchor message; a newer anchor, a typed
// draft, or a dismissal drops the answer. Nothing is shown unless the draft is empty.
import {
  anchor as anchorOf, clean, context, INSTRUCTIONS, prompt as promptOf, type SuggestionLine, type Suggester,
} from '../logic/replySuggestion'

export const DEFAULT_TIMEOUT_MS = 10_000

interface State {
  anchorId: string
  text: string | null
  dismissed: boolean
  asked: boolean
}

interface Pending {
  controller: AbortController
  done: Promise<void>
}

export class SuggestionCenter {
  private states = $state<Record<string, State>>({})
  private noAnchor = $state<Record<string, boolean>>({})
  private pending = new Map<string, Pending>()
  private draftIsEmpty = new Map<string, boolean>()
  private timeoutMs: number

  constructor(private suggester: Suggester, options: { timeoutMs?: number } = {}) {
    this.timeoutMs = options.timeoutMs ?? DEFAULT_TIMEOUT_MS
  }

  update(conversationId: string, title: string, lines: SuggestionLine[], quoted: SuggestionLine | null,
         draftIsEmpty: boolean, enabled: boolean): void {
    this.draftIsEmpty.set(conversationId, draftIsEmpty)
    if (!enabled) {
      this.cancel(conversationId)
      delete this.states[conversationId]
      delete this.noAnchor[conversationId]
      return
    }
    const anchor = anchorOf(lines, quoted)
    if (!anchor) {
      // Rows may be briefly empty: keep the state (a dismissal stays), hide, and drop the pending request.
      const state = this.states[conversationId]
      if (this.pending.has(conversationId) && state && state.text === null) state.asked = false
      this.cancel(conversationId)
      this.noAnchor[conversationId] = true
      return
    }
    delete this.noAnchor[conversationId]
    if (this.states[conversationId]?.anchorId !== anchor.id) {
      this.cancel(conversationId)
      this.states[conversationId] = { anchorId: anchor.id, text: null, dismissed: false, asked: false }
    }
    const state = this.states[conversationId]
    if (state.asked || state.dismissed || !draftIsEmpty) return
    state.asked = true
    const mine = context(lines, quoted).filter((l) => l.isMine).map((l) => l.body)
    this.ask(conversationId, anchor, mine, promptOf(title, lines, quoted))
  }

  /** The conversation is left: its request under way is dropped, and asked again on return. A suggestion
   *  already shown and a dismissal stay. */
  leave(conversationId: string): void {
    const state = this.states[conversationId]
    if (this.pending.has(conversationId) && state && state.text === null) state.asked = false
    this.cancel(conversationId)
  }

  dismiss(conversationId: string): void {
    const state = this.states[conversationId]
    if (!state || (state.dismissed && state.text === null)) return
    state.dismissed = true
    state.text = null
  }

  text(conversationId: string): string | null {
    const state = this.states[conversationId]
    if (!state || state.dismissed || this.noAnchor[conversationId]) return null
    return state.text
  }

  /** Waits for the requests under way (tests). */
  async settle(): Promise<void> {
    while (this.pending.size > 0) await Promise.all([...this.pending.values()].map((p) => p.done))
  }

  private cancel(conversationId: string): void {
    this.pending.get(conversationId)?.controller.abort()
    this.pending.delete(conversationId)
  }

  private ask(conversationId: string, anchor: SuggestionLine, mine: string[], prompt: string): void {
    const controller = new AbortController()
    const entry: Pending = {
      controller,
      done: this.race(prompt, controller).then((raw) => {
        if (this.pending.get(conversationId) === entry) this.pending.delete(conversationId)
        if (controller.signal.aborted && raw === null) return
        if (raw !== null && !controller.signal.aborted) this.finish(conversationId, anchor, mine, raw)
      }),
    }
    this.pending.set(conversationId, entry)
  }

  /** Races the model against the timeout and the cancellation, without waiting for a model that ignores them. */
  private race(prompt: string, controller: AbortController): Promise<string | null> {
    return new Promise((resolve) => {
      const timer = setTimeout(() => { controller.abort(); resolve(null) }, this.timeoutMs)
      const end = (value: string | null) => { clearTimeout(timer); resolve(value) }
      controller.signal.addEventListener('abort', () => end(null), { once: true })
      try {
        this.suggester(INSTRUCTIONS, prompt, controller.signal).then(end, () => end(null))
      } catch {
        end(null)
      }
    })
  }

  private finish(conversationId: string, anchor: SuggestionLine, mine: string[], raw: string): void {
    // Only on the same anchor, with an empty draft.
    const state = this.states[conversationId]
    if (!state || state.anchorId !== anchor.id || this.draftIsEmpty.get(conversationId) !== true) return
    const text = clean(raw, anchor, mine)
    if (text !== null) state.text = text
  }
}
