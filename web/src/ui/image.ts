// The server takes JPEG or PNG only (contract: POST /media), at most 20 MiB. Everything the browser
// can decode (JPEG, PNG, WebP, GIF, AVIF, HEIC on Safari) is redrawn into a JPEG of at most 2048 px,
// like the iPhone's ImagePreparer. What the browser cannot decode gives a clear error.

export const MAX_SIDE = 2048
export const JPEG_QUALITY = 0.9

export class UnreadableImage extends Error {}

export function fittedSize(width: number, height: number, max = MAX_SIDE): { width: number; height: number } {
  const scale = Math.min(1, max / Math.max(width, height))
  return { width: Math.round(width * scale), height: Math.round(height * scale) }
}

export async function toJpeg(file: Blob): Promise<Blob> {
  let bitmap: ImageBitmap
  try {
    bitmap = await createImageBitmap(file)
  } catch {
    throw new UnreadableImage('unreadable image')
  }
  const { width, height } = fittedSize(bitmap.width, bitmap.height)
  const canvas = document.createElement('canvas')
  canvas.width = width
  canvas.height = height
  const context = canvas.getContext('2d')!
  // Transparent PNGs get a white background, as JPEG has no alpha.
  context.fillStyle = '#fff'
  context.fillRect(0, 0, width, height)
  context.drawImage(bitmap, 0, 0, width, height)
  bitmap.close()
  const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', JPEG_QUALITY))
  if (!blob) throw new UnreadableImage('encoding failed')
  return blob
}

/** The centred square of an image (its short side), drawn at `max` px at most: the server's icon (spec 2026-12-27). */
export function squareCrop(width: number, height: number, max = 512): { x: number; y: number; side: number; size: number } {
  const side = Math.min(width, height)
  return { x: Math.round((width - side) / 2), y: Math.round((height - side) / 2), side, size: Math.min(side, max) }
}

/** A square JPEG of the picture's centre, 512 px at most, for the server's icon. */
export async function toSquareJpeg(file: Blob): Promise<Blob> {
  let bitmap: ImageBitmap
  try {
    bitmap = await createImageBitmap(file)
  } catch {
    throw new UnreadableImage('unreadable image')
  }
  const { x, y, side, size } = squareCrop(bitmap.width, bitmap.height)
  const canvas = document.createElement('canvas')
  canvas.width = size
  canvas.height = size
  const context = canvas.getContext('2d')!
  context.fillStyle = '#fff'
  context.fillRect(0, 0, size, size)
  context.drawImage(bitmap, x, y, side, side, 0, 0, size, size)
  bitmap.close()
  const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, 'image/jpeg', JPEG_QUALITY))
  if (!blob) throw new UnreadableImage('encoding failed')
  return blob
}

export function isImageFile(file: File): boolean {
  return file.type.startsWith('image/') || /\.(heic|heif)$/i.test(file.name)
}
