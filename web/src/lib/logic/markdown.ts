// Port of ios/BijeKit/Sources/BijeKit/Presentation/MarkdownDocument.swift and InlineMarkdown.swift.
//
// Blocks are recognised per line, only at the start of the line: `# `, `## `, `### ` headings; `> ` quotes
// (consecutive lines form one block); `- `, `* `, `+ ` bullets and `1. ` / `1) ` numbered items; a fenced
// code block between a line ``` (optionally followed by a language word) and the next line ```, kept
// verbatim. An unclosed fence leaves the rest of the message as unstyled text. Every other line is
// paragraph text, line breaks kept as typed, so a body with no construct is one paragraph equal to the body.
//
// Inline styles: `**gras**`, `__italique__`, `*italique*`, `_italique_`, `~~barré~~`, `code`,
// `[texte](https://…)`, bare `http(s)://…` links and schemeless links (`www.exemple.fr`, `exemple.fr/page`,
// see `schemelessURL`), which open `https://` + the text as typed. No backslash escapes, so ordinary text never loses a
// character: a construct that does not open AND close stays as typed. A delimiter span opens on a
// delimiter not preceded by a letter or digit and followed by a non-space, and closes on the same
// delimiter preceded by a non-space and not followed by a letter or digit. Spans nest; no span crosses a
// line break. Code spans take their contents literally; links accept only `http` and `https` URLs. Bare and
// schemeless links are not formatting.
import { graphemes, isLetterOrNumber, isNewline, isWhitespace } from './chars'

export interface Span {
  text: string
  bold: boolean
  italic: boolean
  strikethrough: boolean
  code: boolean
  /** Set for `[texte](url)`, for bare URLs and for schemeless links (`https://` + the text). */
  link: string | null
}

export type Block =
  | { kind: 'paragraph'; spans: Span[] }
  | { kind: 'heading'; level: 1 | 2 | 3; spans: Span[] }
  | { kind: 'quote'; spans: Span[] }
  /** `marker` is '•' for bullets, the typed number for numbered items ('1.', '2)'). */
  | { kind: 'listItem'; marker: string; spans: Span[] }
  | { kind: 'codeBlock'; language: string | null; code: string }

export interface MarkdownDocument {
  blocks: Block[]
  /** The writer used a construct (a bare URL alone does not count): the composer shows a preview. */
  hasFormatting: boolean
  /**
   * The text without markers: list previews, reply quotes, screen readers. Bullets read '• ', numbered
   * items keep their number, code fences are dropped (contents kept), links give their text.
   */
  plainText: string
}

// MARK: Document

const CACHE_LIMIT = 300
const cache = new Map<string, MarkdownDocument>()

/** Parses once per distinct body: bubbles re-render on scroll and would otherwise re-parse each time. */
export function parseMarkdown(text: string): MarkdownDocument {
  const hit = cache.get(text)
  if (hit) return hit
  const parser = new Parser()
  parser.run(text)
  const document: MarkdownDocument = {
    blocks: parser.blocks,
    hasFormatting: parser.formatted,
    plainText: plainText(parser.blocks),
  }
  if (cache.size >= CACHE_LIMIT) cache.delete(cache.keys().next().value as string)
  cache.set(text, document)
  return document
}

const spansText = (spans: Span[]): string => spans.map((s) => s.text).join('')

function plainText(blocks: Block[]): string {
  return blocks.map((block) => {
    switch (block.kind) {
      case 'paragraph': case 'heading': case 'quote': return spansText(block.spans)
      case 'listItem': return `${block.marker} ${spansText(block.spans)}`
      case 'codeBlock': return block.code
    }
  }).join('\n')
}

interface Line {
  text: string
  /** The line break after it as typed ('\n', '\r\n', …), empty for the last line. */
  separator: string
}

type Group = 'paragraph' | 'quote'

/** A block, or paragraph text kept raw until every block is known (see `finish`). */
type Item =
  | { kind: 'block'; block: Block }
  /** `styled` is false for the rest of a message after an unclosed fence. */
  | { kind: 'text'; text: string; styled: boolean }

const plainSpan = (text: string): Span =>
  ({ text, bold: false, italic: false, strikethrough: false, code: false, link: null })

class Parser {
  blocks: Block[] = []
  formatted = false
  private items: Item[] = []
  private group: Group | null = null
  private groupText = ''
  private groupSeparator = ''

  run(source: string): void {
    const lines = split(source)
    let index = 0
    while (index < lines.length) {
      const line = lines[index].text
      const language = fenceLanguage(line)
      if (language !== null) {
        let close = -1
        for (let k = index + 1; k < lines.length; k++) if (lines[k].text === '```') { close = k; break }
        if (close < 0) {
          // Unclosed: the rest stays as typed, unstyled, together with the paragraph lines just before
          // it, so a stray ``` in ordinary text does not split the body.
          let rest = join(lines.slice(index))
          if (this.group === 'paragraph') {
            rest = this.groupText + this.groupSeparator + rest
            this.group = null
            this.groupText = ''
            this.groupSeparator = ''
          }
          this.closeGroup()
          this.items.push({ kind: 'text', text: rest, styled: false })
          break
        }
        this.closeGroup()
        this.items.push({ kind: 'block', block: {
          kind: 'codeBlock', language: language === '' ? null : language, code: join(lines.slice(index + 1, close)),
        } })
        this.formatted = true
        index = close + 1
        continue
      }
      const head = heading(line)
      const quoted = head ? null : content(line, '> ')
      const item = head || quoted !== null ? null : listItem(line)
      if (head) {
        this.closeGroup()
        this.items.push({ kind: 'block', block: { kind: 'heading', level: head.level, spans: this.inline(head.content) } })
        this.formatted = true
      } else if (quoted !== null) {
        this.append(quoted, lines[index].separator, 'quote')
      } else if (item) {
        this.closeGroup()
        this.items.push({ kind: 'block', block: { kind: 'listItem', marker: item.marker, spans: this.inline(item.content) } })
        this.formatted = true
      } else {
        this.append(line, lines[index].separator, 'paragraph')
      }
      index += 1
    }
    this.closeGroup()
    this.finish()
  }

  /**
   * Paragraph text becomes blocks. Next to other blocks, blank lines would draw as empty rows: the
   * paragraphs lose their leading and trailing blank lines (blank-only ones disappear). A document that
   * is only paragraph text keeps every character.
   */
  private finish(): void {
    const hasBlocks = this.items.some((item) => item.kind === 'block')
    for (const item of this.items) {
      if (item.kind === 'block') {
        this.blocks.push(item.block)
        continue
      }
      const text = hasBlocks ? trimBlankLines(item.text) : item.text
      if (text === '') continue
      this.blocks.push({ kind: 'paragraph', spans: item.styled ? this.inline(text) : [plainSpan(text)] })
    }
  }

  private inline(text: string): Span[] {
    const { spans, formatted } = parseInlineWithFlag(text)
    if (formatted) this.formatted = true
    return spans
  }

  private append(text: string, separator: string, kind: Group): void {
    if (this.group !== kind) {
      this.closeGroup()
      this.group = kind
      if (kind === 'quote') this.formatted = true
    } else {
      this.groupText += this.groupSeparator
    }
    this.groupText += text
    this.groupSeparator = separator
  }

  private closeGroup(): void {
    if (this.group === null) return
    if (this.group === 'paragraph') this.items.push({ kind: 'text', text: this.groupText, styled: true })
    else this.items.push({ kind: 'block', block: { kind: 'quote', spans: this.inline(this.groupText) } })
    this.group = null
    this.groupText = ''
    this.groupSeparator = ''
  }
}

const isBlank = (text: string): boolean => graphemes(text).every(isWhitespace)

/** Drops whole lines made only of spaces at both ends of `text`, with their line breaks. */
function trimBlankLines(text: string): string {
  const lines = split(text)
  while (lines.length > 1 && isBlank(lines[0].text)) lines.shift()
  while (lines.length > 1 && isBlank(lines[lines.length - 1].text)) lines.pop()
  if (lines.length === 1 && isBlank(lines[0].text)) return ''
  return join(lines)
}

// MARK: Lines

function split(source: string): Line[] {
  const lines: Line[] = []
  let text = ''
  for (const char of graphemes(source)) {
    if (isNewline(char)) {
      lines.push({ text, separator: char })
      text = ''
    } else {
      text += char
    }
  }
  lines.push({ text, separator: '' })
  return lines
}

function join(lines: Line[]): string {
  return lines.map((line, k) => (k < lines.length - 1 ? line.text + line.separator : line.text)).join('')
}

/** '```' or '```swift': the language ('' for none); null when the line is not a fence. */
function fenceLanguage(line: string): string | null {
  if (!line.startsWith('```')) return null
  const rest = line.slice(3)
  if (!graphemes(rest).every((c) => isLetterOrNumber(c) || '+-_#.'.includes(c))) return null
  return rest
}

/** Text after `prefix`, when it holds something other than spaces. */
function content(line: string, prefix: string): string | null {
  if (!line.startsWith(prefix)) return null
  const rest = line.slice(prefix.length)
  return isBlank(rest) ? null : rest
}

function heading(line: string): { level: 1 | 2 | 3; content: string } | null {
  for (const level of [1, 2, 3] as const) {
    const text = content(line, '#'.repeat(level) + ' ')
    if (text !== null) return { level, content: text }
  }
  return null
}

function listItem(line: string): { marker: string; content: string } | null {
  for (const bullet of ['- ', '* ', '+ ']) {
    const text = content(line, bullet)
    if (text !== null) return { marker: '•', content: text }
  }
  const digits = /^[0-9]*/.exec(line)![0]
  if (digits.length < 1 || digits.length > 9) return null
  const punctuation = line[digits.length]
  if (punctuation !== '.' && punctuation !== ')') return null
  const text = content(line.slice(digits.length + 1), ' ')
  return text === null ? null : { marker: digits + punctuation, content: text }
}

// MARK: Inline

export function parseInline(text: string): Span[] {
  return parseInlineWithFlag(text).spans
}

/** Spans plus whether the writer used any construct (a bare URL does not count). */
function parseInlineWithFlag(source: string): { spans: Span[]; formatted: boolean } {
  const scanner = new Scanner(graphemes(source))
  scanner.parse(0, scanner.chars.length, { bold: false, italic: false, strikethrough: false, link: null })
  return { spans: scanner.out, formatted: scanner.formatted }
}

/** `http://` or `https://` followed by a host, and parseable; the URL as typed, null otherwise. */
function webURL(text: string): string | null {
  const lower = text.toLowerCase()
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) return null
  try {
    return new URL(text).hostname !== '' ? text : null
  } catch {
    return null
  }
}

/** Top-level domains a schemeless link may end with (any TLD after `www.`). */
const SCHEMELESS_TLDS = new Set(['com', 'org', 'net', 'fr', 'eu', 'be', 'ch', 'ca', 'io', 'dev', 'app', 'info', 'me', 'co', 'ai', 'uk', 'de'])
const HOST_LABEL = /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/
const ASCII_LETTERS = /^[A-Za-z]+$/
const ASCII_LETTER_OR_DIGIT = /^[A-Za-z0-9]$/

/** The host of a schemeless link candidate (up to the first `/`, `?`, `#` or `:`) is a known web host. */
function isSchemelessHost(candidate: string): boolean {
  const host = candidate.split(/[/?#:]/, 1)[0]
  const labels = host.split('.')
  if (labels.length < 2 || !labels.every((label) => HOST_LABEL.test(label))) return false
  const tld = labels[labels.length - 1]
  if (!ASCII_LETTERS.test(tld)) return false
  return (labels[0].toLowerCase() === 'www' && labels.length >= 3) || SCHEMELESS_TLDS.has(tld.toLowerCase())
}

interface Style { bold: boolean; italic: boolean; strikethrough: boolean; link: string | null }
type Delimiter = 'bold' | 'italic' | 'strikethrough'

const isWordChar = isLetterOrNumber

/** Works on one array of Characters (grapheme clusters) of the whole body, by index ranges. */
class Scanner {
  out: Span[] = []
  formatted = false

  constructor(readonly chars: string[]) {}

  private static span(text: string, style: Style, code = false): Span {
    return { text, bold: style.bold, italic: style.italic, strikethrough: style.strikethrough, code, link: style.link }
  }

  private slice(from: number, to: number): string {
    return this.chars.slice(from, to).join('')
  }

  parse(start: number, end: number, style: Style): void {
    const chars = this.chars
    let buffer = ''
    const flush = () => {
      if (buffer !== '') { this.out.push(Scanner.span(buffer, style)); buffer = '' }
    }
    let index = start
    while (index < end) {
      const char = chars[index]
      if (char === '`') {
        const close = this.codeClose(index, end)
        if (close !== null) {
          flush()
          this.out.push(Scanner.span(this.slice(index + 1, close), style, true))
          this.formatted = true
          index = close + 1
          continue
        }
        if (index + 1 < end && chars[index + 1] === '`') {      // `` is never an empty code span
          buffer += '``'
          index += 2
          continue
        }
      }
      if (char === '[' && style.link === null) {
        const link = this.link(index, end)
        if (link) {
          flush()
          this.parse(index + 1, link.textEnd, { ...style, link: link.url })
          this.formatted = true
          index = link.close + 1
          continue
        }
      }
      if ((char === 'h' || char === 'H') && style.link === null) {
        const bare = this.bareURL(index, end)
        if (bare) {
          flush()
          this.out.push(Scanner.span(this.slice(index, bare.end), { ...style, link: bare.url }))
          index = bare.end
          continue
        }
      }
      if (style.link === null && ASCII_LETTER_OR_DIGIT.test(char)) {
        const schemeless = this.schemelessURL(index, end)
        if (schemeless) {
          flush()
          this.out.push(Scanner.span(this.slice(index, schemeless.end), { ...style, link: schemeless.url }))
          index = schemeless.end
          continue
        }
      }
      const delimiter = this.delimiter(index, end)
      if (delimiter && this.canOpen(index, delimiter.length, end)) {
        const close = this.closing(index + delimiter.length, char, delimiter.length, end)
        if (close !== null) {
          flush()
          const inner = { ...style }
          inner[delimiter.kind] = true
          this.parse(index + delimiter.length, close, inner)
          this.formatted = true
          index = close + delimiter.length
          continue
        }
      }
      buffer += char
      index += 1
    }
    flush()
  }

  /**
   * Closing backtick on the same line, with at least one character inside. Like the other delimiters, a
   * code span sits at word boundaries: French apostrophes typed as backticks, as in « l`ami », stay as typed.
   */
  private codeClose(open: number, end: number): number | null {
    const chars = this.chars
    if (open > 0 && isWordChar(chars[open - 1])) return null
    for (let index = open + 1; index < end; index++) {
      const char = chars[index]
      if (isNewline(char)) return null
      if (char === '`') {
        if (index === open + 1) return null
        if (index + 1 >= end || !isWordChar(chars[index + 1])) return index
      }
    }
    return null
  }

  /** `[text](http(s)://…)` on one line: index of `]`, index of `)`, and the URL. */
  private link(open: number, end: number): { textEnd: number; close: number; url: string } | null {
    const chars = this.chars
    let index = open + 1
    while (index < end && chars[index] !== ']') {
      if (isNewline(chars[index]) || chars[index] === '[') return null
      index += 1
    }
    const textEnd = index
    if (!(textEnd > open + 1 && textEnd + 1 < end && chars[textEnd + 1] === '(')) return null
    let depth = 0
    index = textEnd + 2
    while (index < end) {
      const char = chars[index]
      if (isWhitespace(char)) return null
      if (char === '(') depth += 1
      if (char === ')') {
        if (depth === 0) break
        depth -= 1
      }
      index += 1
    }
    if (index >= end) return null
    const url = webURL(this.slice(textEnd + 2, index))
    return url === null ? null : { textEnd, close: index, url }
  }

  /** Case-insensitive ASCII prefix match at `index` (the pattern is lowercase). */
  private matches(pattern: string, index: number, end: number): boolean {
    for (let k = 0; k < pattern.length; k++) {
      const position = index + k
      if (position >= end || this.chars[position].toLowerCase() !== pattern[k]) return false
    }
    return true
  }

  /** A bare URL up to the next whitespace, without trailing punctuation or an unbalanced `)`. */
  private bareURL(start: number, end: number): { end: number; url: string } | null {
    const chars = this.chars
    if (start > 0 && isWordChar(chars[start - 1])) return null
    let prefix: number
    if (this.matches('https://', start, end)) prefix = 8
    else if (this.matches('http://', start, end)) prefix = 7
    else return null
    const index = this.linkEnd(start, start + prefix, end)
    if (index <= start + prefix) return null
    const url = webURL(this.slice(start, index))
    return url === null ? null : { end: index, url }
  }

  /**
   * `www.exemple.fr`, `exemple.fr/page`: a word starting with an ASCII letter or digit, not inside a word,
   * an e-mail address or a path, whose host has a known TLD (any TLD after `www.`). Ends like a bare URL.
   * Domain names with accents are not recognised.
   */
  private schemelessURL(start: number, end: number): { end: number; url: string } | null {
    const chars = this.chars
    if (start > 0) {
      const previous = chars[start - 1]
      if (isWordChar(previous) || (previous.length === 1 && '@./-:'.includes(previous))) return null
    }
    const index = this.linkEnd(start, start, end)
    if (index <= start) return null
    const text = this.slice(start, index)
    if (!isSchemelessHost(text)) return null
    const url = 'https://' + text
    try {
      return new URL(url).hostname !== '' ? { end: index, url } : null
    } catch {
      return null
    }
  }

  /**
   * End of a link starting at `start`: up to the next whitespace, without trailing punctuation or an
   * unbalanced `)`, never before `minimum`.
   */
  private linkEnd(start: number, minimum: number, end: number): number {
    const chars = this.chars
    let index = minimum
    while (index < end && !isWhitespace(chars[index])) index += 1
    let opened = 0
    let closed = 0
    for (let position = start; position < index; position++) {
      if (chars[position] === '(') opened += 1
      if (chars[position] === ')') closed += 1
    }
    while (index > minimum) {
      const last = chars[index - 1]
      if (last.length === 1 && '.,;:!?\'"'.includes(last)) {
        index -= 1
      } else if (last === ')' && closed > opened) {
        closed -= 1
        index -= 1
      } else {
        break
      }
    }
    return index
  }

  private delimiter(index: number, end: number): { length: number; kind: Delimiter } | null {
    const char = this.chars[index]
    const doubled = index + 1 < end && this.chars[index + 1] === char
    switch (char) {
      case '*': return doubled ? { length: 2, kind: 'bold' } : { length: 1, kind: 'italic' }
      case '_': return { length: doubled ? 2 : 1, kind: 'italic' }
      case '~': return doubled ? { length: 2, kind: 'strikethrough' } : null
      default: return null
    }
  }

  private canOpen(index: number, length: number, end: number): boolean {
    const after = index + length
    if (after >= end || isWhitespace(this.chars[after])) return false
    if (index > 0 && isWordChar(this.chars[index - 1])) return false
    return true
  }

  /** Index of the closing marker for a span whose content starts at `start`, null if none on this line. */
  private closing(start: number, marker: string, length: number, end: number): number | null {
    const chars = this.chars
    for (let index = start + 1; index + length <= end; index++) {     // at least one character inside
      if (isNewline(chars[index])) return null
      if (chars[index] === marker && (length === 1 || chars[index + 1] === marker)
        && !isWhitespace(chars[index - 1])) {
        const after = index + length
        const next = after < end ? chars[after] : null
        const atWordEnd = next === null || !isWordChar(next)
        // A single `*` or `_` must not be half of a double one (`*a**`).
        const whole = length === 2 || (next !== marker && chars[index - 1] !== marker)
        if (atWordEnd && whole) return index
      }
    }
    return null
  }
}
