import { describe, expect, it } from 'vitest'
import { Recorder, canRecordVoice, type RecorderEnv } from './recorder'
import { VOICE_MAX_MS } from '../logic/voice'

/** A MediaRecorder that hands one chunk over when stopped, and a clock and timers under control. */
function fakeEnv(options: { refuse?: boolean; deferred?: boolean } = {}) {
  const pendingMedia: (() => void)[] = []
  let opened = 0
  let now = 0
  const timers: { at: number; fn: () => void }[] = []
  const stopped: string[] = []
  class FakeRecorder {
    state: 'inactive' | 'recording' = 'inactive'
    ondataavailable: ((e: { data: Blob }) => void) | null = null
    onstop: (() => void) | null = null
    start() { this.state = 'recording' }
    stop() {
      this.state = 'inactive'
      this.ondataavailable?.({ data: new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' }) })
      queueMicrotask(() => this.onstop?.())
    }
  }
  const env: RecorderEnv = {
    async getUserMedia() {
      if (options.refuse) throw new DOMException('denied', 'NotAllowedError')
      const stream = { getTracks: () => [{ stop: () => stopped.push('track') }] } as unknown as MediaStream
      opened++
      if (options.deferred) await new Promise<void>((resolve) => pendingMedia.push(resolve))
      return stream
    },
    createRecorder: () => new FakeRecorder() as unknown as MediaRecorder,
    now: () => now,
    setTimeout: (fn, ms) => { const t = { at: now + ms, fn }; timers.push(t); return t },
    clearTimeout: (id) => { const i = timers.indexOf(id as (typeof timers)[number]); if (i >= 0) timers.splice(i, 1) },
  }
  const advance = async (ms: number) => {
    now += ms
    for (const t of timers.filter((t) => t.at <= now)) { timers.splice(timers.indexOf(t), 1); t.fn() }
    await new Promise((r) => setTimeout(r, 0))
  }
  return { env, advance, stopped, pendingMedia, opened: () => opened }
}

describe('Recorder (#14)', () => {
  it('records, pauses into review, then hands the take over', async () => {
    const { env, advance, stopped } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    expect(recorder.phase).toBe('recording')
    await advance(2_400)
    expect(recorder.elapsed()).toBe(2_400)
    await recorder.pause()
    expect(recorder.phase).toBe('review')
    expect(recorder.take?.size).toBe(3)
    expect(stopped).toEqual(['track'])
    const take = await recorder.finish()
    expect(take?.durationMs).toBe(2_400)
    expect(take?.blob.type).toBe('audio/mp4')
    expect(recorder.phase).toBe('idle')
  })

  it('a take under a second is dropped', async () => {
    const { env, advance } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    await advance(600)
    expect(await recorder.finish()).toBeNull()
    expect(recorder.phase).toBe('idle')
  })

  it('stops by itself at 5:00', async () => {
    const { env, advance } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    await advance(VOICE_MAX_MS)
    expect(recorder.phase).toBe('review')
    expect(recorder.elapsed()).toBe(VOICE_MAX_MS)
  })

  it('a refused microphone throws NotAllowedError and stays idle', async () => {
    const { env } = fakeEnv({ refuse: true })
    const recorder = new Recorder(env)
    await expect(recorder.start()).rejects.toMatchObject({ name: 'NotAllowedError' })
    expect(recorder.phase).toBe('idle')
  })

  it('discard drops everything and releases the microphone', async () => {
    const { env, stopped } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    recorder.discard()
    expect(recorder.phase).toBe('idle')
    expect(recorder.take).toBeNull()
    expect(stopped).toEqual(['track'])
  })

  it('a discard while the permission prompt is open releases the stream when it arrives', async () => {
    const { env, stopped, pendingMedia } = fakeEnv({ deferred: true })
    const recorder = new Recorder(env)
    const started = recorder.start()
    recorder.discard()
    pendingMedia[0]()
    await started
    expect(recorder.phase).toBe('idle')
    expect(stopped).toEqual(['track'])
  })

  it('a second start supersedes the first: one live stream', async () => {
    const { env, stopped, pendingMedia } = fakeEnv({ deferred: true })
    const recorder = new Recorder(env)
    const first = recorder.start()
    const second = recorder.start()
    pendingMedia[0]()
    await first
    expect(recorder.phase).toBe('idle')
    expect(stopped).toEqual(['track'])
    pendingMedia[1]()
    await second
    expect(recorder.phase).toBe('recording')
    expect(stopped).toEqual(['track'])
  })

  it('pausing twice does not stop the recorder twice, and a discard frees a waiting finish', async () => {
    const { env, advance } = fakeEnv()
    const recorder = new Recorder(env)
    await recorder.start()
    await advance(2_000)
    await Promise.all([recorder.pause(), recorder.pause()])
    expect(recorder.phase).toBe('review')
    await recorder.start()
    const finishing = recorder.finish()
    recorder.discard()
    await expect(finishing).resolves.toBeNull()
  })
})

describe('canRecordVoice', () => {
  const win = (supported: boolean, devices: boolean) =>
    ({
      MediaRecorder: { isTypeSupported: (type: string) => supported && type === 'audio/mp4' },
      navigator: { mediaDevices: devices ? { getUserMedia: () => {} } : undefined },
    }) as unknown as Window
  it('needs audio/mp4 and a microphone API', () => {
    expect(canRecordVoice(win(true, true))).toBe(true)
    expect(canRecordVoice(win(false, true))).toBe(false)
    expect(canRecordVoice(win(true, false))).toBe(false)
    expect(canRecordVoice({ navigator: {} } as unknown as Window)).toBe(false)
  })
})
