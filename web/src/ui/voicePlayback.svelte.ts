// One voice message plays at a time (#14): a bubble that starts claims `current`, the others pause.
// The conversation view stops it when it changes conversation or goes away.

import type { RecorderPhase } from '../lib/voice/recorder'

export const VOICE_UNREADABLE = 'Impossible de lire ce vocal.'

class VoicePlayback {
  current: string | null = $state(null)
  /** Media whose file the server no longer has (410), learnt while playing. */
  expired: Record<string, true> = $state({})
  /** The composer's take: while recording, bubbles do not play; while one exists, no « Modifier ». */
  take: RecorderPhase = $state('idle')

  get blocked(): boolean {
    return this.take === 'recording'
  }

  /** False while a take is being recorded: nothing plays over the microphone. */
  claim(mediaId: string): boolean {
    if (this.blocked) return false
    this.current = mediaId
    return true
  }

  release(mediaId: string) {
    if (this.current === mediaId) this.current = null
  }

  stop() {
    this.current = null
  }

  /** The browser could not play this media: gone (410, remembered, no message), or the text to show. */
  async failed(mediaId: string, probe: typeof fetch = fetch): Promise<string | null> {
    const response = await probe(`/media/${mediaId}`, { headers: { Range: 'bytes=0-0' } }).catch(() => null)
    if (response?.status === 410) {
      this.expired[mediaId] = true
      return null
    }
    return VOICE_UNREADABLE
  }
}

export const voicePlayback = new VoicePlayback()
