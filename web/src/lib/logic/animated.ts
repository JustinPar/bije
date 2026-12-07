// Own GIFs and WebPs (#13): an animated one (2 complete frames at least) leaves as is, a still one becomes a
// JPEG. The same walk as BijeKit and Android, pinned by contract/cases/animated_images.json. Also: which
// animated bubbles play (3 at most, the newest on screen) and their size.

export interface AnimatedInfo {
  mime: 'image/gif' | 'image/webp'
  width: number
  height: number
}

export const MAX_ANIMATED_BYTES = 15_000_000
export const MAX_ANIMATED_SIDE = 1024
export const ANIMATED_LIMIT = 3

export const GIF_TEXT = {
  menu: 'GIF',
  badge: 'GIF',
  preview: 'GIF',
  placeholder: 'Rechercher sur KLIPY',
  attribution: 'Propulsé par KLIPY',
  unavailable: 'Recherche de GIF indisponible pour le moment',
  noResults: 'Aucun GIF trouvé',
  tooLarge: 'Ce GIF est trop lourd (15 Mo au plus)',
  tooWide: 'Ce GIF est trop grand (1 024 px de côté au plus)',
  bubble: 'GIF, cliquer pour agrandir',
} as const

/** Untrusted bytes: every read is bounds-checked, malformed input gives null, never an exception. */
export function sniffAnimated(bytes: Uint8Array): AnimatedInfo | null {
  return gif(bytes) ?? webp(bytes)
}

export function animatedProblem(size: number, info: AnimatedInfo): string | null {
  if (size > MAX_ANIMATED_BYTES) return GIF_TEXT.tooLarge
  if (Math.max(info.width, info.height) > MAX_ANIMATED_SIDE) return GIF_TEXT.tooWide
  return null
}

/** Newer is larger: the server's seq, and above any seq a send under way, by its date. */
export function animatedOrder(seq: number | null, createdAt: string): number {
  return seq ?? 1e15 + (Date.parse(createdAt) || 0)
}

export function playingAnimated(visible: { id: string; order: number }[], limit = ANIMATED_LIMIT): Set<string> {
  return new Set([...visible].sort((a, b) => b.order - a.order).slice(0, limit).map((v) => v.id))
}

/** The bubble of an image whose size the server gave: fitted in 240 × 320 px, never narrower than 120. */
export function bubbleImageSize(width: number, height: number, maxWidth = 240, maxHeight = 320, minWidth = 120): { width: number; height: number } | null {
  if (width <= 0 || height <= 0) return null
  const scale = Math.min(1, maxWidth / width, maxHeight / height)
  let w = width * scale
  let h = height * scale
  if (w < minWidth) {
    h = Math.min(maxHeight, (h * minWidth) / w)
    w = minWidth
  }
  return { width: Math.round(w), height: Math.round(h) }
}

const ascii = (b: Uint8Array, from: number, text: string) => [...text].every((c, i) => b[from + i] === c.charCodeAt(0))

function gif(b: Uint8Array): AnimatedInfo | null {
  if (b.length < 13 || !(ascii(b, 0, 'GIF87a') || ascii(b, 0, 'GIF89a'))) return null
  const width = b[6] | (b[7] << 8)
  const height = b[8] | (b[9] << 8)
  let p = 13
  if (b[10] & 0x80) p += 3 << ((b[10] & 7) + 1)
  let frames = 0
  const skipSubBlocks = (): boolean => {
    while (p < b.length) {
      const n = b[p]
      p += 1
      if (n === 0) return true
      p += n
    }
    return false
  }
  while (p < b.length) {
    const code = b[p]
    if (code === 0x3b) return null
    if (code === 0x21) {
      p += 2
      if (!skipSubBlocks()) return null
    } else if (code === 0x2c) {
      if (p + 10 > b.length) return null
      const packed = b[p + 9]
      p += 10
      if (packed & 0x80) p += 3 << ((packed & 7) + 1)
      p += 1
      if (!skipSubBlocks()) return null
      frames += 1
      if (frames >= 2) return { mime: 'image/gif', width, height }
    } else {
      return null
    }
  }
  return null
}

function webp(b: Uint8Array): AnimatedInfo | null {
  if (b.length < 12 || !ascii(b, 0, 'RIFF') || !ascii(b, 8, 'WEBP')) return null
  const u32 = (i: number) => (b[i] | (b[i + 1] << 8) | (b[i + 2] << 16)) + b[i + 3] * 0x1000000
  const u24 = (i: number) => b[i] | (b[i + 1] << 8) | (b[i + 2] << 16)
  let p = 12
  let size: { width: number; height: number } | null = null
  let frames = 0
  while (p + 8 <= b.length) {
    const fourcc = String.fromCharCode(b[p], b[p + 1], b[p + 2], b[p + 3])
    const length = u32(p + 4)
    const start = p + 8
    if (start + length > b.length) break
    if (fourcc === 'VP8X' && length >= 10) size = { width: 1 + u24(start + 4), height: 1 + u24(start + 7) }
    if (fourcc === 'ANMF') frames += 1
    p = start + length + (length & 1)
  }
  return size && frames >= 2 ? { mime: 'image/webp', ...size } : null
}
