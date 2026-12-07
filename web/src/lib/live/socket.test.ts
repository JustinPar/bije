import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { LiveSocket, type SocketLike } from './socket'
import type { ServerFrame } from '../api/types'

class FakeSocket implements SocketLike {
  static all: FakeSocket[] = []
  sent: string[] = []
  onopen: (() => void) | null = null
  onmessage: ((event: { data: unknown }) => void) | null = null
  onclose: (() => void) | null = null
  closed = false
  constructor(public url: string) { FakeSocket.all.push(this) }
  send(text: string) { this.sent.push(text) }
  // Like a real WebSocket, `onclose` comes later, not during `close()`.
  close() { this.closed = true; setTimeout(() => this.onclose?.(), 0) }
  open() { this.onopen?.() }
  receive(frame: unknown) { this.onmessage?.({ data: JSON.stringify(frame) }) }
  drop() { this.onclose?.() }
}

function make() {
  const frames: ServerFrame[] = []
  let connected = 0
  const live = new LiveSocket({
    url: 'wss://bije.example/ws',
    create: (url) => new FakeSocket(url),
    onConnected: () => { connected++ },
    onFrame: (frame) => frames.push(frame),
  })
  return { live, frames, connected: () => connected }
}

beforeEach(() => { vi.useFakeTimers(); FakeSocket.all = [] })
afterEach(() => vi.useRealTimers())

describe('LiveSocket', () => {
  it('reports the connection and the frames, ignoring malformed ones', () => {
    const { live, frames, connected } = make()
    live.start()
    const socket = FakeSocket.all[0]
    socket.open()
    expect(connected()).toBe(1)
    socket.receive({ type: 'poke' })
    socket.onmessage?.({ data: 'not json' })
    socket.receive({ type: 'presence', user_id: 'u', online: true })
    expect(frames).toEqual([{ type: 'poke' }, { type: 'presence', user_id: 'u', online: true }])
  })

  it('pings every 30 s while open', () => {
    const { live } = make()
    live.start()
    FakeSocket.all[0].open()
    vi.advanceTimersByTime(30_000)
    FakeSocket.all[0].receive({ type: 'pong' })
    vi.advanceTimersByTime(30_000)
    expect(FakeSocket.all[0].sent.filter((s) => s === '{"type":"ping"}')).toHaveLength(2)
  })

  it('reconnects after a drop, waiting longer each time, and resets after a success', () => {
    const { live, connected } = make()
    live.start()
    FakeSocket.all[0].drop()
    vi.advanceTimersByTime(999)
    expect(FakeSocket.all).toHaveLength(1)
    vi.advanceTimersByTime(1)
    expect(FakeSocket.all).toHaveLength(2)
    FakeSocket.all[1].drop()
    vi.advanceTimersByTime(1_999)
    expect(FakeSocket.all).toHaveLength(2)
    vi.advanceTimersByTime(1)
    expect(FakeSocket.all).toHaveLength(3)
    FakeSocket.all[2].open()
    expect(connected()).toBe(1)
    FakeSocket.all[2].drop()
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all).toHaveLength(4)
  })

  it('stop closes and never reconnects', () => {
    const { live } = make()
    live.start()
    FakeSocket.all[0].open()
    live.stop()
    expect(FakeSocket.all[0].closed).toBe(true)
    vi.advanceTimersByTime(60_000)
    expect(FakeSocket.all).toHaveLength(1)
  })

  it('sends typing only while open', () => {
    const { live } = make()
    live.start()
    live.typing('g')
    FakeSocket.all[0].open()
    live.typing('g')
    expect(FakeSocket.all[0].sent).toEqual(['{"type":"typing","conversation_id":"g"}'])
  })
})

describe('LiveSocket stop', () => {
  it('stops pinging once stopped, and a restart pings once', () => {
    const { live } = make()
    live.start()
    FakeSocket.all[0].open()
    live.stop()
    live.start()
    FakeSocket.all[1].open()
    vi.advanceTimersByTime(30_000)
    expect(FakeSocket.all[0].sent).toEqual([])
    expect(FakeSocket.all[1].sent).toEqual(['{"type":"ping"}'])
  })
})

describe('LiveSocket resilience (#310)', () => {
  it('keeps trying when creating the socket throws', () => {
    let fails = 1
    const live = new LiveSocket({
      url: 'wss://bije.example/ws',
      create: (url) => {
        if (fails-- > 0) throw new Error('blocked')
        return new FakeSocket(url)
      },
      onConnected: () => {},
      onFrame: () => {},
    })
    live.start()
    expect(FakeSocket.all).toHaveLength(0)
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all).toHaveLength(1)
  })

  it('a silent connection is dropped and redone after 2 pings without anything back', () => {
    let disconnected = 0
    const live = new LiveSocket({
      url: 'wss://bije.example/ws',
      create: (url) => new FakeSocket(url),
      onConnected: () => {},
      onFrame: () => {},
      onDisconnected: () => { disconnected++ },
    })
    live.start()
    FakeSocket.all[0].open()
    vi.advanceTimersByTime(59_999)
    expect(FakeSocket.all).toHaveLength(1)
    vi.advanceTimersByTime(1)
    expect(FakeSocket.all[0].closed).toBe(true)
    // Without waiting for its close, which may never come for a dead connection.
    expect(disconnected).toBe(1)
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all).toHaveLength(2)
    expect(disconnected).toBe(1)
  })

  it('a connection that answers its pings stays', () => {
    const { live } = make()
    live.start()
    const socket = FakeSocket.all[0]
    socket.open()
    for (let i = 0; i < 10; i++) {
      vi.advanceTimersByTime(30_000)
      socket.receive({ type: 'pong' })
    }
    expect(FakeSocket.all).toHaveLength(1)
    expect(socket.closed).toBe(false)
  })

  it('pings slowed down by a background tab are not mistaken for silence', () => {
    const { live } = make()
    live.start()
    const socket = FakeSocket.all[0]
    socket.open()
    vi.advanceTimersByTime(30_000)
    socket.receive({ type: 'pong' })
    // The next tick comes late (timers throttled): what matters is whether the last ping got an answer.
    vi.setSystemTime(Date.now() + 120_000)
    vi.advanceTimersByTime(30_000)
    expect(FakeSocket.all).toHaveLength(1)
  })
})

describe('LiveSocket review fixes (#310)', () => {
  it('a connection that never opens is given up after 15 s and redone', () => {
    let disconnected = 0
    const live = new LiveSocket({
      url: 'wss://bije.example/ws',
      create: (url) => new FakeSocket(url),
      onConnected: () => {},
      onFrame: () => {},
      onDisconnected: () => { disconnected++ },
    })
    live.start()
    vi.advanceTimersByTime(14_999)
    expect(FakeSocket.all[0].closed).toBe(false)
    vi.advanceTimersByTime(1)
    expect(FakeSocket.all[0].closed).toBe(true)
    expect(disconnected).toBe(1)
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all).toHaveLength(2)
  })

  it('an opened connection is not hit by the open timeout', () => {
    const { live } = make()
    live.start()
    FakeSocket.all[0].open()
    vi.advanceTimersByTime(15_000)
    expect(FakeSocket.all[0].closed).toBe(false)
  })

  it('a dead connection is caught 90 s after its last pong at most', () => {
    const { live } = make()
    live.start()
    const socket = FakeSocket.all[0]
    socket.open()
    vi.advanceTimersByTime(30_010)
    socket.receive({ type: 'pong' })
    // The network dies here: the ping of 60 s goes unanswered, the tick of 90 s gives up.
    vi.advanceTimersByTime(59_989)
    expect(socket.closed).toBe(false)
    vi.advanceTimersByTime(1)
    expect(socket.closed).toBe(true)
  })

  it('frames of an abandoned connection are ignored', () => {
    const { live, frames } = make()
    live.start()
    const old = FakeSocket.all[0]
    old.open()
    old.drop()
    old.receive({ type: 'poke' })
    expect(frames).toEqual([])
  })
})

describe('LiveSocket wake-up (#310)', () => {
  function waking() {
    const win = new EventTarget()
    const doc = Object.assign(new EventTarget(), { visibilityState: 'visible' as DocumentVisibilityState })
    let woken = 0
    const live = new LiveSocket({
      url: 'wss://bije.example/ws',
      create: (url) => new FakeSocket(url),
      onConnected: () => {},
      onFrame: () => {},
      onWake: () => { woken++ },
      wakeEvents: { window: win, document: doc },
    })
    return { live, win, doc, woken: () => woken }
  }

  it('back online, reconnects at once instead of waiting, and asks for a sync', () => {
    const { live, win, woken } = waking()
    live.start()
    FakeSocket.all[0].drop()
    FakeSocket.all.length = 0
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(1)
    expect(woken()).toBe(1)
    // The pending retry does not open a second one.
    FakeSocket.all[0].open()
    vi.advanceTimersByTime(30_000)
    expect(FakeSocket.all).toHaveLength(1)
  })

  it('back in the foreground, reconnects when closed; only when visible', () => {
    const { live, doc, woken } = waking()
    live.start()
    FakeSocket.all[0].drop()
    doc.visibilityState = 'hidden'
    doc.dispatchEvent(new Event('visibilitychange'))
    expect(FakeSocket.all).toHaveLength(1)
    expect(woken()).toBe(0)
    doc.visibilityState = 'visible'
    doc.dispatchEvent(new Event('visibilitychange'))
    expect(FakeSocket.all).toHaveLength(2)
    expect(woken()).toBe(1)
  })

  it('an open connection is kept, checked by a ping, and the sync still runs', () => {
    const { live, win, woken } = waking()
    live.start()
    FakeSocket.all[0].open()
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(1)
    expect(FakeSocket.all[0].sent).toEqual(['{"type":"ping"}'])
    expect(woken()).toBe(1)
  })

  it('a connection opening for longer than the open timeout is redone at once', () => {
    const { live, win } = waking()
    live.start()
    // Asleep: the clock moves past 15 s but the open timeout has not fired yet.
    vi.setSystemTime(Date.now() + 15_000)
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(2)
    expect(FakeSocket.all[0].closed).toBe(true)
    FakeSocket.all[1].open()
    // The stuck one closing late changes nothing.
    vi.advanceTimersByTime(1)
    vi.advanceTimersByTime(30_000)
    expect(FakeSocket.all).toHaveLength(2)
    expect(FakeSocket.all[1].closed).toBe(false)
  })

  it('a handshake started moments ago is left to finish, and the sync still runs', () => {
    const { live, win, woken } = waking()
    live.start()
    vi.advanceTimersByTime(2_000)
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(1)
    expect(FakeSocket.all[0].closed).toBe(false)
    expect(woken()).toBe(1)
    FakeSocket.all[0].open()
    expect(FakeSocket.all[0].closed).toBe(false)
  })

  it('a young handshake that never opens is still given up by the open timeout', () => {
    const { live, win } = waking()
    live.start()
    vi.advanceTimersByTime(14_000)
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(1)
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all[0].closed).toBe(true)
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all).toHaveLength(2)
  })

  it('waking up keeps the growing wait while the server stays down, a success resets it', () => {
    const { live, win } = waking()
    live.start()
    FakeSocket.all[0].drop() // retry in 1 s, the next one in 2 s
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(2)
    FakeSocket.all[1].drop() // still down: the wait goes on growing, 2 s and not 1 s
    vi.advanceTimersByTime(1_999)
    expect(FakeSocket.all).toHaveLength(2)
    vi.advanceTimersByTime(1)
    expect(FakeSocket.all).toHaveLength(3)
    FakeSocket.all[2].open()
    FakeSocket.all[2].drop() // a success resets it: 1 s
    vi.advanceTimersByTime(1_000)
    expect(FakeSocket.all).toHaveLength(4)
  })

  it('a late background tick right after the wake-up ping does not cut a healthy connection', () => {
    const { live, win } = waking()
    live.start()
    const socket = FakeSocket.all[0]
    socket.open()
    vi.advanceTimersByTime(30_000)
    socket.receive({ type: 'pong' })
    // Asleep for 2 minutes: the tick due at 60 s comes 10 ms after the wake-up ping, before its pong.
    vi.advanceTimersByTime(29_990)
    vi.setSystemTime(Date.now() + 120_000)
    win.dispatchEvent(new Event('online'))
    vi.advanceTimersByTime(10)
    expect(socket.closed).toBe(false)
    socket.receive({ type: 'pong' })
    vi.advanceTimersByTime(30_000)
    expect(socket.closed).toBe(false)
    expect(FakeSocket.all).toHaveLength(1)
  })

  it('stopped, it listens no more', () => {
    const { live, win, woken } = waking()
    live.start()
    live.stop()
    win.dispatchEvent(new Event('online'))
    expect(FakeSocket.all).toHaveLength(1)
    expect(woken()).toBe(0)
  })
})
