// Swift `Character` helpers: a JS string seen as grapheme clusters, with the same classifications.
// Swift classifies a Character by its first Unicode scalar (except isNewline, which takes "\r\n" too).

const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' })

/** The text as Swift Characters (grapheme clusters). */
export function graphemes(text: string): string[] {
  return Array.from(segmenter.segment(text), (s) => s.segment)
}

/** The text as Characters with their UTF-16 offset in `text`. */
export function graphemesAt(text: string): { char: string; index: number }[] {
  return Array.from(segmenter.segment(text), (s) => ({ char: s.segment, index: s.index }))
}

const NEWLINES = new Set(['\n', '\r', '\r\n', '\u000B', '\u000C', '\u0085', ' ', ' '])
const LETTER = /^\p{Alphabetic}/u
const NUMBER = /^\p{N}/u
const WHITESPACE = /^\p{White_Space}/u

/** `Character.isNewline`. */
export const isNewline = (char: string): boolean => NEWLINES.has(char)
/** `Character.isWhitespace` (newlines included). */
export const isWhitespace = (char: string): boolean => WHITESPACE.test(char)
/** `Character.isLetter || Character.isNumber`. */
export const isLetterOrNumber = (char: string): boolean => LETTER.test(char) || NUMBER.test(char)
