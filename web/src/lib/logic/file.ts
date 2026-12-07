// File messages: the size limit, the « PDF · 1,2 Mo » line, previews. The size and type rules are
// shared with every client (contract/cases/files.json) and use integers only, so all give the same text.

/** 25 MB (decimal), the server's limit for `POST /media` purpose=file. */
export const MAX_FILE_BYTES = 25_000_000
/** The server's name for a file sent without one. */
export const DEFAULT_FILE_NAME = 'fichier'
/** Longest name shown before it is cut in the middle (the card then holds it on two lines). */
export const SHOWN_NAME_CHARS = 60

/** « 820 o », « 12 Ko », « 1,2 Mo », « 25 Mo »: decimal units, rounded half up. */
export function formatFileSize(bytes: number): string {
  const n = Math.max(0, Math.floor(bytes))
  if (n < 1000) return `${n} o`
  const ko = Math.floor((n + 500) / 1000)
  if (ko < 1000) return `${ko} Ko`
  const tenths = Math.floor((n + 50_000) / 100_000)
  if (tenths < 100) return `${Math.floor(tenths / 10)},${tenths % 10} Mo`
  return `${Math.floor((n + 500_000) / 1_000_000)} Mo`
}

/** « PDF », « GZ » for `archive.tar.gz`; « Fichier » without a short ASCII extension (`notes`, `.bashrc`). */
export function fileTypeLabel(name: string): string {
  const dot = name.lastIndexOf('.')
  if (dot <= 0 || dot === name.length - 1) return 'Fichier'
  const extension = name.slice(dot + 1)
  return /^[A-Za-z0-9]{1,5}$/.test(extension) ? extension.toUpperCase() : 'Fichier'
}

/** The card's second line: « PDF · 1,2 Mo ». */
export function fileDetails(name: string, size: number): string {
  return `${fileTypeLabel(name)} · ${formatFileSize(size)}`
}

/** List preview, quote, notification: « 📎 rapport.pdf ». */
export function filePreview(name: string | null | undefined): string {
  return `📎 ${name || DEFAULT_FILE_NAME}`
}

/** Why a file cannot be sent, before it waits above the field; null when it can. */
export function fileProblem(size: number): string | null {
  if (size > MAX_FILE_BYTES) return 'Ce fichier est trop gros : 25 Mo au plus.'
  if (size <= 0) return 'Ce fichier est vide.'
  return null
}

const segmenter = new Intl.Segmenter('fr', { granularity: 'grapheme' })

/** A long name cut in the middle, so that its end (and extension) stays: « Compte rendu de…réunion.pdf ». */
export function shortFileName(name: string, max = SHOWN_NAME_CHARS): string {
  const chars = Array.from(segmenter.segment(name), (s) => s.segment)
  if (chars.length <= max) return name
  const tail = Math.floor((max - 1) / 3)
  return `${chars.slice(0, max - 1 - tail).join('')}…${chars.slice(chars.length - tail).join('')}`
}
