// A chosen video, read by the browser before it waits above the field
// (docs/superpowers/specs/2026-11-12-video-messages-design.md): its length and display size from a hidden <video>, and
// its poster (the frame at 0.5 s, the longest side at most 1280, JPEG) from a <canvas>. The web sends the file as it is.
// A video the browser cannot decode (HEVC on Firefox, say) leaves without a poster, its length unknown: the server
// reads both from the file.

import { posterTime, videoTargetSize } from '../lib/logic/video'

export interface VideoInfo {
  /** null: the browser could not read it. */
  durationMs: number | null
  /** The display size (rotation applied by the browser); 0 when unknown. */
  width: number
  height: number
  poster: Blob | null
}

export const POSTER_QUALITY = 0.85
/** Longer than this, the browser is taken not to know the video: it leaves without a poster. */
export const READ_TIMEOUT_MS = 10_000

const UNREAD: VideoInfo = { durationMs: null, width: 0, height: 0, poster: null }

/** Never rejects: whatever could not be read is null or 0. */
export async function readVideo(file: Blob, timeoutMs = READ_TIMEOUT_MS): Promise<VideoInfo> {
  if (typeof document === 'undefined' || typeof URL.createObjectURL !== 'function') return UNREAD
  const url = URL.createObjectURL(file)
  const video = document.createElement('video')
  video.muted = true
  video.playsInline = true
  video.preload = 'auto'
  let info: VideoInfo = { ...UNREAD }
  try {
    const timeout = new Promise<'timeout'>((resolve) => setTimeout(() => resolve('timeout'), timeoutMs))
    const read = (async (): Promise<void> => {
      video.src = url
      if (!(await event(video, 'loadedmetadata'))) return
      const seconds = video.duration
      info = {
        durationMs: Number.isFinite(seconds) && seconds > 0 ? Math.round(seconds * 1000) : null,
        width: video.videoWidth,
        height: video.videoHeight,
        poster: null,
      }
      if (!video.videoWidth || !video.videoHeight) return
      const at = posterTime(seconds)
      if (at > 0) {
        video.currentTime = at
        if (!(await event(video, 'seeked'))) return
      } else if (video.readyState < HTMLMediaElement.HAVE_CURRENT_DATA && !(await event(video, 'loadeddata'))) {
        return
      }
      info = { ...info, poster: await frame(video) }
    })()
    await Promise.race([read, timeout])
  } catch {
    // What was read so far stays.
  } finally {
    video.removeAttribute('src')
    try {
      video.load()
    } catch {
      // Nothing to release.
    }
    URL.revokeObjectURL(url)
  }
  return info
}

/** true once `name` fires, false on an error. */
function event(video: HTMLVideoElement, name: 'loadedmetadata' | 'loadeddata' | 'seeked'): Promise<boolean> {
  return new Promise((resolve) => {
    const done = (ok: boolean) => () => {
      video.removeEventListener(name, success)
      video.removeEventListener('error', failure)
      resolve(ok)
    }
    const success = done(true)
    const failure = done(false)
    video.addEventListener(name, success, { once: true })
    video.addEventListener('error', failure, { once: true })
  })
}

async function frame(video: HTMLVideoElement): Promise<Blob | null> {
  const { width, height } = videoTargetSize(video.videoWidth, video.videoHeight)
  const canvas = document.createElement('canvas')
  canvas.width = width
  canvas.height = height
  const context = canvas.getContext('2d')
  if (!context) return null
  context.drawImage(video, 0, 0, width, height)
  return new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', POSTER_QUALITY))
}
