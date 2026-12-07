// Records one voice message at a time (#14) with MediaRecorder in audio/mp4 (AAC), the one format
// every client plays. Stops by itself at VOICE_MAX_MS; « ⏸ » ends the take and keeps it to listen
// to; a take under VOICE_MIN_MS is not sent. Firefox records no audio/mp4: no microphone there.

import { VOICE_MAX_MS, isSendable } from '../logic/voice'

export const VOICE_MIME = 'audio/mp4'

export type RecorderPhase = 'idle' | 'recording' | 'review'

/** What the recorder needs from the browser (a fake in tests). */
export interface RecorderEnv {
  getUserMedia(constraints: MediaStreamConstraints): Promise<MediaStream>
  createRecorder(stream: MediaStream): MediaRecorder
  now(): number
  setTimeout(fn: () => void, ms: number): unknown
  clearTimeout(id: unknown): void
}

export function browserEnv(): RecorderEnv {
  return {
    getUserMedia: (constraints) => navigator.mediaDevices.getUserMedia(constraints),
    createRecorder: (stream) => new MediaRecorder(stream, { mimeType: VOICE_MIME, audioBitsPerSecond: 48_000 }),
    now: () => performance.now(),
    setTimeout: (fn, ms) => window.setTimeout(fn, ms),
    clearTimeout: (id) => window.clearTimeout(id as number),
  }
}

/** Chrome, Edge and Safari: yes. Firefox: no (it plays voice messages, it does not record them). */
export function canRecordVoice(win: Window = window): boolean {
  const recorder = (win as Window & { MediaRecorder?: typeof MediaRecorder }).MediaRecorder
  return !!recorder && recorder.isTypeSupported(VOICE_MIME) && !!win.navigator.mediaDevices?.getUserMedia
}

export class Recorder {
  phase: RecorderPhase = 'idle'
  /** The finished take (`review`). */
  take: Blob | null = null
  /** Called on every phase change. */
  onChange: () => void = () => {}

  private recorder: MediaRecorder | null = null
  private stream: MediaStream | null = null
  private chunks: Blob[] = []
  private startedAt = 0
  private durationMs = 0
  private limit: unknown = null
  private stopped: Promise<void> | null = null
  private release: (() => void) | null = null
  /** Bumped by every start and every discard: a start that finds it changed has been superseded. */
  private attempt = 0

  constructor(private env: RecorderEnv) {}

  /** Asks for the microphone; a refusal rejects with a DOMException `NotAllowedError`. */
  async start(): Promise<void> {
    this.discard()
    const id = ++this.attempt
    const stream = await this.env.getUserMedia({ audio: { channelCount: 1 } })
    if (id !== this.attempt) {
      // Discarded, or started again, while the permission prompt was open.
      stream.getTracks().forEach((track) => track.stop())
      return
    }
    let recorder: MediaRecorder
    try {
      recorder = this.env.createRecorder(stream)
    } catch (e) {
      stream.getTracks().forEach((track) => track.stop())
      throw e
    }
    this.chunks = []
    recorder.ondataavailable = (event) => {
      if (event.data.size) this.chunks.push(event.data)
    }
    this.stopped = new Promise((resolve) => {
      this.release = resolve
      recorder.onstop = () => {
        this.finished()
        resolve()
      }
    })
    this.stream = stream
    this.recorder = recorder
    try {
      recorder.start()
    } catch (e) {
      this.discard()
      throw e
    }
    this.startedAt = this.env.now()
    this.phase = 'recording'
    this.limit = this.env.setTimeout(() => void this.pause(), VOICE_MAX_MS)
    this.onChange()
  }

  /** Time recorded so far, then the take's length. */
  elapsed(): number {
    return this.phase === 'recording' ? Math.min(VOICE_MAX_MS, this.env.now() - this.startedAt) : this.durationMs
  }

  /** « ⏸ », or 5:00: the take ends and can be listened to. */
  async pause(): Promise<void> {
    if (this.phase !== 'recording' || !this.recorder) return
    if (this.recorder.state !== 'inactive') {
      this.durationMs = this.elapsed()
      this.recorder.stop()
    }
    await this.stopped
  }

  /** « Envoyer »: the take, or null under a second (dropped). Always back to idle. */
  async finish(): Promise<{ blob: Blob; durationMs: number } | null> {
    await this.pause()
    const take = this.take
    const durationMs = this.durationMs
    this.discard()
    return take && take.size > 0 && isSendable(durationMs) ? { blob: take, durationMs } : null
  }

  /** « Supprimer », another conversation, leaving the page: nothing is kept. */
  discard(): void {
    this.attempt++
    this.clearLimit()
    if (this.recorder && this.recorder.state !== 'inactive') {
      this.recorder.onstop = null
      this.recorder.stop()
    }
    this.releaseMicrophone()
    this.recorder = null
    this.chunks = []
    this.take = null
    this.durationMs = 0
    this.stopped = null
    this.release?.()
    this.release = null
    if (this.phase !== 'idle') {
      this.phase = 'idle'
      this.onChange()
    }
  }

  private finished(): void {
    this.clearLimit()
    this.releaseMicrophone()
    this.take = new Blob(this.chunks, { type: VOICE_MIME })
    this.phase = 'review'
    this.onChange()
  }

  private clearLimit(): void {
    if (this.limit !== null) this.env.clearTimeout(this.limit)
    this.limit = null
  }

  private releaseMicrophone(): void {
    this.stream?.getTracks().forEach((track) => track.stop())
    this.stream = null
  }
}
