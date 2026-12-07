// The live connection (contract §6): a ping every 30 s (the server closes after 90 s of silence, and answers each
// ping), reconnection with a growing wait (1 s, 2 s, 4 s… up to 30 s), and the frames handed over. A connection
// whose ping goes unanswered, or that does not open within 15 s, is redone, and so is a closed or stuck one as soon
// as the page is back online or in the foreground (#310).
// The browser sends the session cookie with the upgrade; the server checks the Origin.

import type { ServerFrame, Uuid } from '../api/types'

export interface SocketLike {
  send(text: string): void
  close(): void
  onopen: (() => void) | null
  onmessage: ((event: { data: unknown }) => void) | null
  onclose: (() => void) | null
}

export interface LiveOptions {
  url: string
  create?: (url: string) => SocketLike
  /** Each (re)connection: the caller syncs, since no poke is replayed for what happened meanwhile. */
  onConnected: () => void
  onFrame: (frame: ServerFrame) => void
  onDisconnected?: () => void
  /** Back online or in the foreground (#310): the caller syncs, whether the connection held or not. */
  onWake?: () => void
  /** Where `online` and `visibilitychange` come from; the page's own by default (tests pass their own). */
  wakeEvents?: { window: EventTarget; document: EventTarget & { visibilityState: DocumentVisibilityState } }
}

const PING_EVERY_MS = 30_000
/**
 * The server answers each ping with a pong (ws.rs): this long without anything back, and a ping unanswered for a
 * whole interval, the connection is dead. A dead connection is then caught 90 s after its last pong at most.
 */
const SILENCE_MS = 1.5 * PING_EVERY_MS
/** A ping this old counts as unanswered: one interval, less a margin for a timer firing a little early. */
const PING_ANSWER_MS = PING_EVERY_MS - 1_000
/** A connection not open after this long (a network that swallows the handshake) is given up. */
const OPEN_TIMEOUT_MS = 15_000
const FIRST_RETRY_MS = 1_000
const MAX_RETRY_MS = 30_000

export function liveUrl(location: { protocol: string; host: string }): string {
  return `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws`
}

export class LiveSocket {
  private socket: SocketLike | null = null
  private open = false
  private stopped = true
  private retryMs = FIRST_RETRY_MS
  private ping: ReturnType<typeof setInterval> | null = null
  private retry: ReturnType<typeof setTimeout> | null = null
  private opening: ReturnType<typeof setTimeout> | null = null
  /** When the current connection started opening. */
  private openingSince = 0
  /**
   * When the current connection last brought anything, whether a ping sent since is still unanswered, and when the
   * oldest unanswered one left.
   */
  private lastHeard = 0
  private pingUnanswered = false
  private pingSentAt = 0
  private unlisten: (() => void) | null = null

  constructor(private options: LiveOptions) {}

  start(): void {
    this.stopped = false
    this.listen()
    this.connect()
  }

  stop(): void {
    this.stopped = true
    this.unlisten?.()
    this.unlisten = null
    if (this.retry) clearTimeout(this.retry)
    this.retry = null
    // The socket's own onclose comes later and is ignored (it is no longer `this.socket`): clean up here.
    this.socket?.close()
    this.socket = null
    this.open = false
    this.stopOpening()
    this.stopPinging()
  }

  typing(conversationId: Uuid): void {
    if (this.open) this.socket?.send(JSON.stringify({ type: 'typing', conversation_id: conversationId }))
  }

  /**
   * Back online or in the foreground: a connection waiting for its retry, or one opening for longer than the open
   * timeout (it is stuck, its timer slowed down by a sleep or a background tab), is made again at once (the wait may
   * have grown to 30 s), an open one is checked with a ping (it may have died during a sleep), and the caller syncs.
   * A handshake started moments ago is left to finish, or to its open timeout. The growing wait is kept: only a
   * connection that opens resets it, so tab switches with the server down do not hammer it every second.
   */
  private wake(): void {
    if (this.stopped) return
    if (this.open) this.sendPing()
    else if (!this.socket || Date.now() - this.openingSince >= OPEN_TIMEOUT_MS) {
      const stuck = this.socket
      this.socket = null
      this.stopOpening()
      stuck?.close()
      if (this.retry) clearTimeout(this.retry)
      this.retry = null
      this.connect()
    }
    this.options.onWake?.()
  }

  private listen(): void {
    if (this.unlisten) return
    const events = this.options.wakeEvents ?? (typeof window !== 'undefined' && typeof document !== 'undefined' ? { window, document } : null)
    if (!events) return
    const online = () => this.wake()
    const visible = () => {
      if (events.document.visibilityState === 'visible') this.wake()
    }
    events.window.addEventListener('online', online)
    events.document.addEventListener('visibilitychange', visible)
    this.unlisten = () => {
      events.window.removeEventListener('online', online)
      events.document.removeEventListener('visibilitychange', visible)
    }
  }

  private connect(): void {
    this.retry = null
    const create = this.options.create ?? ((url) => new WebSocket(url) as unknown as SocketLike)
    let socket: SocketLike
    try {
      socket = create(this.options.url)
    } catch {
      // A refused address or a blocked socket: try again later, like a drop.
      this.scheduleRetry()
      return
    }
    this.socket = socket
    this.openingSince = Date.now()
    this.opening = setTimeout(() => {
      this.opening = null
      if (this.socket !== socket || this.open) return
      this.dropped()
      socket.close()
    }, OPEN_TIMEOUT_MS)
    socket.onopen = () => {
      if (this.socket !== socket) return
      this.stopOpening()
      this.open = true
      this.retryMs = FIRST_RETRY_MS
      this.heard()
      this.ping = setInterval(() => this.tick(), PING_EVERY_MS)
      this.options.onConnected()
    }
    socket.onmessage = (event) => {
      // A connection given up (silent, stuck) may still deliver: only the current one counts.
      if (this.socket !== socket) return
      this.heard()
      let frame: ServerFrame
      try {
        frame = JSON.parse(String(event.data))
      } catch {
        return
      }
      if (frame && typeof frame === 'object' && typeof frame.type === 'string') this.options.onFrame(frame)
    }
    socket.onclose = () => {
      if (this.socket === socket) this.dropped()
    }
  }

  /**
   * The watchdog: a ping left unanswered for a whole interval, and nothing heard for 1.5 intervals, means a dead
   * connection (a sleep, a network change), whose close may never come. Both are needed: a background tab's timers
   * may tick late, so the time alone would drop a healthy connection, and a tick coming right after the wake-up
   * ping must leave its pong time to arrive.
   */
  private tick(): void {
    const now = Date.now()
    if (this.pingUnanswered && now - this.pingSentAt >= PING_ANSWER_MS && now - this.lastHeard >= SILENCE_MS) {
      const dead = this.socket
      this.dropped()
      dead?.close()
      return
    }
    this.sendPing()
  }

  private sendPing(): void {
    this.socket?.send('{"type":"ping"}')
    if (!this.pingUnanswered) this.pingSentAt = Date.now()
    this.pingUnanswered = true
  }

  private heard(): void {
    this.lastHeard = Date.now()
    this.pingUnanswered = false
  }

  /** The current connection is over: tell the caller and come back later. */
  private dropped(): void {
    this.open = false
    this.stopOpening()
    this.stopPinging()
    this.socket = null
    this.options.onDisconnected?.()
    this.scheduleRetry()
  }

  private scheduleRetry(): void {
    if (this.stopped) return
    const wait = this.retryMs
    this.retryMs = Math.min(this.retryMs * 2, MAX_RETRY_MS)
    this.retry = setTimeout(() => this.connect(), wait)
  }

  private stopOpening(): void {
    if (this.opening) clearTimeout(this.opening)
    this.opening = null
  }

  private stopPinging(): void {
    if (this.ping) clearInterval(this.ping)
    this.ping = null
  }
}
