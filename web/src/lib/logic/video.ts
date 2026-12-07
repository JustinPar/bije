// Video messages (docs/superpowers/specs/2026-11-12-video-messages-design.md): the length shown, the previews, the
// limits, which files leave as a video, the poster's size. Shared with every client: contract/cases/videos.json.

import { formatDuration } from './voice'
import { parseMarkdown } from './markdown'

/** 5 minutes and a margin for rounding, like the voice messages: the server's limit. */
export const MAX_VIDEO_MS = 305_000
/** 100 MB (decimal), the server's limit for `POST /media` purpose=video. */
export const MAX_VIDEO_BYTES = 100_000_000
/** The longest side of the poster (and of the other apps' compressed video). */
export const MAX_VIDEO_SIDE = 1280
/** The poster is the frame at this time (seconds), or the first one of a shorter video. */
export const POSTER_SECONDS = 0.5

export const VIDEO_TEXT = {
  word: 'Vidéo',
  tooLong: 'Cette vidéo est trop longue : 5 minutes au plus.',
  tooHeavy: 'Cette vidéo est trop lourde : 100 Mo au plus.',
  unreadable: 'Impossible de lire cette vidéo.',
  notMp4: 'Seuls les MP4 et les MOV peuvent être envoyés comme vidéo. Envoie-la comme fichier.',
  playFailed: 'Impossible de lire la vidéo.',
  open: 'Lire la vidéo',
  remove: 'Retirer la vidéo',
  pending: 'Vidéo à envoyer',
  /** The pending bubble's label while it uploads (#355): « Vidéo, envoi 42 % ». */
  uploading: 'envoi',
  save: 'Enregistrer la vidéo',
  /** The name a saved video gets (the server stores every video as `video/mp4`). */
  fileName: 'video.mp4',
} as const

/** « 0:42 », « 5:05 »: rounded to the nearest second, half up (the voice messages' rule). */
export function formatVideoDuration(ms: number): string {
  return formatDuration(ms)
}

/** List preview, quote, search, notification: « 🎬 Vidéo (0:42) », or « 🎬 » and the caption reduced like a photo's.
 *  Without a known length (a send whose video the browser could not read): « 🎬 Vidéo ». */
export function videoPreview(body: string, durationMs: number | null | undefined): string {
  const caption = parseMarkdown(body).plainText.trim()
  if (caption !== '') return `🎬 ${caption}`
  return durationMs == null ? `🎬 ${VIDEO_TEXT.word}` : `🎬 ${VIDEO_TEXT.word} (${formatVideoDuration(durationMs)})`
}

/** The star message of the stats: « 🎬 Vidéo » or « 🎬 légende ». */
export function videoStarText(body: string): string {
  const caption = body.trim()
  return caption === '' ? `🎬 ${VIDEO_TEXT.word}` : `🎬 ${caption}`
}

export function isVideoDurationAccepted(ms: number): boolean {
  return ms <= MAX_VIDEO_MS
}

/**
 * The size of the other apps' compressed video, also the poster's: the longest side at most 1280, proportions kept,
 * each side rounded down to an even number (H.264), never enlarged, at least 2.
 */
export function videoTargetSize(width: number, height: number, max = MAX_VIDEO_SIDE): { width: number; height: number } {
  const longest = Math.max(width, height)
  const fit = (side: number) => {
    const scaled = longest > max ? Math.floor((side * max) / longest) : side
    return Math.max(2, scaled - (scaled % 2))
  }
  return { width: fit(width), height: fit(height) }
}

const VIDEO_EXTENSIONS = /\.(mp4|m4v|mov)$/i
const VIDEO_TYPES = new Set(['video/mp4', 'video/quicktime', 'video/x-m4v'])
const OTHER_VIDEO_EXTENSIONS = /\.(webm|mkv|avi|wmv|flv|ogv|3gp|3g2|mpg|mpeg|ts|mts|m2ts)$/i

/**
 * `video`: an MP4 or a MOV (by its type or its extension), which leaves as a video; `other`: another kind of video,
 * which the server would refuse (refused from « Photo ou vidéo… », left as a file when dropped or pasted); null: no video.
 */
export function sendableVideo(file: { name: string; type: string }): 'video' | 'other' | null {
  if (VIDEO_TYPES.has(file.type) || VIDEO_EXTENSIONS.test(file.name)) return 'video'
  if (file.type.startsWith('video/') || OTHER_VIDEO_EXTENSIONS.test(file.name)) return 'other'
  return null
}

/** Why a video cannot leave, before it waits above the field; null when it can. An unknown length (the browser cannot
 *  decode it) is left to the server. */
export function videoProblem(size: number, durationMs: number | null): string | null {
  if (size > MAX_VIDEO_BYTES) return VIDEO_TEXT.tooHeavy
  if (size <= 0) return VIDEO_TEXT.unreadable
  if (durationMs !== null && !isVideoDurationAccepted(durationMs)) return VIDEO_TEXT.tooLong
  return null
}

/** The share of a video upload sent (#355), shown on its pending bubble: whole percents rounded down, 0 to 100, 0
 *  while the total is unknown (contract/cases/videos.json, `upload_progress`). */
export function uploadPercent(sent: number, total: number): number {
  if (!(total > 0)) return 0
  return Math.min(100, Math.max(0, Math.floor((sent * 100) / total)))
}

/** « 42 % » in the length's place while a video uploads (#355). */
export function uploadPercentLabel(percent: number): string {
  return `${percent}\u00a0%`
}

/** Where the poster is taken: 0.5 s in, or the first frame of a shorter video (an unknown length: 0.5 s). */
export function posterTime(durationSeconds: number): number {
  if (Number.isNaN(durationSeconds)) return 0
  return durationSeconds >= POSTER_SECONDS ? POSTER_SECONDS : 0
}
