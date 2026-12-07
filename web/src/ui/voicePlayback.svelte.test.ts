import { afterEach, describe, expect, it } from 'vitest'
import { VOICE_UNREADABLE, voicePlayback } from './voicePlayback.svelte'

const answering = (status: number) => (async () => new Response(null, { status })) as unknown as typeof fetch

describe('voicePlayback', () => {
  afterEach(() => {
    voicePlayback.take = 'idle'
    voicePlayback.stop()
  })

  it('lets no bubble play while a take is being recorded', () => {
    voicePlayback.take = 'recording'
    expect(voicePlayback.claim('m1')).toBe(false)
    expect(voicePlayback.current).toBeNull()
    voicePlayback.take = 'review'
    expect(voicePlayback.claim('m1')).toBe(true)
    expect(voicePlayback.current).toBe('m1')
  })

  it('remembers a 410 as expired, without a message', async () => {
    expect(await voicePlayback.failed('gone', answering(410))).toBeNull()
    expect(voicePlayback.expired.gone).toBe(true)
  })

  it('reports any other failure', async () => {
    expect(await voicePlayback.failed('m403', answering(403))).toBe(VOICE_UNREADABLE)
    expect(await voicePlayback.failed('m404', answering(404))).toBe(VOICE_UNREADABLE)
    expect(await voicePlayback.failed('m206', answering(206))).toBe(VOICE_UNREADABLE)
    const offline = (async () => { throw new TypeError('offline') }) as unknown as typeof fetch
    expect(await voicePlayback.failed('mnet', offline)).toBe(VOICE_UNREADABLE)
    expect(voicePlayback.expired.m404).toBeUndefined()
  })
})
