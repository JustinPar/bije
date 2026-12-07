import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import {
  formatVideoDuration, isVideoDurationAccepted, MAX_VIDEO_BYTES, MAX_VIDEO_MS, posterTime, sendableVideo, uploadPercent, uploadPercentLabel, VIDEO_TEXT, videoPreview, videoProblem,
  videoStarText, videoTargetSize,
} from './video'

// Shared with the other clients: contract/cases/videos.json.
const cases: {
  durations: { ms: number; label: string }[]
  previews: { body: string; duration_ms: number; label: string }[]
  target_sizes: { width: number; height: number; target: [number, number] }[]
  accepted_durations: { ms: number; accepted: boolean }[]
  upload_progress: { sent: number; total: number; percent: number }[]
} = JSON.parse(readFileSync(new URL('../../../../contract/cases/videos.json', import.meta.url), 'utf8'))

describe('video rules (shared cases)', () => {
  it('durations', () => {
    for (const { ms, label } of cases.durations) expect(formatVideoDuration(ms), String(ms)).toBe(label)
  })

  it('previews', () => {
    for (const { body, duration_ms, label } of cases.previews) expect(videoPreview(body, duration_ms), body).toBe(label)
  })

  it('upload progress (#355)', () => {
    for (const { sent, total, percent } of cases.upload_progress) expect(uploadPercent(sent, total), `${sent}/${total}`).toBe(percent)
    expect(uploadPercentLabel(42)).toBe('42\u00a0%')
  })

  it('target sizes', () => {
    for (const { width, height, target } of cases.target_sizes) {
      expect(videoTargetSize(width, height), `${width}×${height}`).toEqual({ width: target[0], height: target[1] })
    }
  })

  it('accepted durations', () => {
    for (const { ms, accepted } of cases.accepted_durations) expect(isVideoDurationAccepted(ms), String(ms)).toBe(accepted)
  })
})

describe('video texts', () => {
  it('a preview reduces the caption like a photo’s, and without a known length says « Vidéo »', () => {
    expect(videoPreview('c’est **gras**', 1000)).toBe('🎬 c’est gras')
    expect(videoPreview('', null)).toBe('🎬 Vidéo')
    expect(videoPreview('', undefined)).toBe('🎬 Vidéo')
  })

  it('the star message of the stats', () => {
    expect(videoStarText('')).toBe('🎬 Vidéo')
    expect(videoStarText('  Jules  ')).toBe('🎬 Jules')
  })

  it('the limits', () => {
    expect(MAX_VIDEO_MS).toBe(305_000)
    expect(MAX_VIDEO_BYTES).toBe(100_000_000)
  })
})

describe('which files leave as a video', () => {
  const file = (name: string, type: string) => ({ name, type })

  it('MP4 and MOV, by type or by extension', () => {
    expect(sendableVideo(file('a.mp4', 'video/mp4'))).toBe('video')
    expect(sendableVideo(file('a.mov', 'video/quicktime'))).toBe('video')
    expect(sendableVideo(file('a.m4v', 'video/x-m4v'))).toBe('video')
    expect(sendableVideo(file('clip.MOV', ''))).toBe('video')
    expect(sendableVideo(file('clip.m4v', 'application/octet-stream'))).toBe('video')
    expect(sendableVideo(file('clip', 'video/mp4'))).toBe('video')
  })

  it('another video type is a video the server would refuse', () => {
    expect(sendableVideo(file('a.webm', 'video/webm'))).toBe('other')
    expect(sendableVideo(file('a.mkv', 'video/x-matroska'))).toBe('other')
    expect(sendableVideo(file('a.avi', ''))).toBe('other')
  })

  it('anything else is no video', () => {
    expect(sendableVideo(file('a.jpg', 'image/jpeg'))).toBeNull()
    expect(sendableVideo(file('notes.txt', 'text/plain'))).toBeNull()
    expect(sendableVideo(file('a.mp3', 'audio/mpeg'))).toBeNull()
  })
})

describe('refusals', () => {
  it('too heavy, too long, empty', () => {
    expect(videoProblem(MAX_VIDEO_BYTES, MAX_VIDEO_MS)).toBeNull()
    expect(videoProblem(MAX_VIDEO_BYTES + 1, 1000)).toBe('Cette vidéo est trop lourde : 100 Mo au plus.')
    expect(videoProblem(1000, MAX_VIDEO_MS + 1)).toBe('Cette vidéo est trop longue : 5 minutes au plus.')
    expect(videoProblem(0, null)).toBe('Impossible de lire cette vidéo.')
  })

  it('an unknown length is left to the server', () => {
    expect(videoProblem(1000, null)).toBeNull()
  })

  it('the other texts', () => {
    expect(VIDEO_TEXT.notMp4).toBe('Seuls les MP4 et les MOV peuvent être envoyés comme vidéo. Envoie-la comme fichier.')
    expect(VIDEO_TEXT.playFailed).toBe('Impossible de lire la vidéo.')
  })
})

describe('the poster frame', () => {
  it('half a second in, or the first frame of a shorter video', () => {
    expect(posterTime(42)).toBe(0.5)
    expect(posterTime(0.5)).toBe(0.5)
    expect(posterTime(0.3)).toBe(0)
    expect(posterTime(Number.NaN)).toBe(0)
    expect(posterTime(Number.POSITIVE_INFINITY)).toBe(0.5)
  })
})
