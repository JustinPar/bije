// Rules of the local reply suggestion (#217): which message to answer, the prompt, the cleaning of the reply.
// Mirrors ReplySuggestion.swift (BijeKit): same text, same limits.
import type { Message, User } from '../api/types'

/** The context lines before the message to answer: few, because the 3B on-device model loses track of the
 *  message to answer in a long context and copies earlier lines (observed 2026-10-19). */
export const MAX_CONTEXT_LINES = 7
export const MAX_REPLY_LENGTH = 120
export const MAX_BODY_LENGTH = 500

/** One message as the rules see it. */
export interface SuggestionLine {
  id: string
  authorName: string
  authorKind: string
  isMine: boolean
  kind: string
  body: string
  isDeleted: boolean
}

export function lineOf(m: Message, author: User | undefined, me: string): SuggestionLine {
  return {
    id: m.id,
    authorName: author?.display_name ?? '',
    authorKind: author?.kind ?? '',
    isMine: m.author_id === me,
    kind: m.kind,
    body: m.body,
    isDeleted: m.deleted_at != null,
  }
}

/** The message kinds the model may read: a poll, a voice message or any unknown kind is skipped. */
const ELIGIBLE_KINDS = new Set(['text', 'image', 'file'])

/** A line the model may read: a human or bot text, image or file, not deleted, not empty. */
function isEligible(l: SuggestionLine): boolean {
  return (l.authorKind === 'human' || l.authorKind === 'bot') && ELIGIBLE_KINDS.has(l.kind) && !l.isDeleted && l.body.trim() !== ''
}

const NEWLINES = /\r\n|[\n\r\u000B\u000C\u0085\u2028\u2029]/

function rendered(l: SuggestionLine): string {
  const flat = l.body.split(NEWLINES).filter((s) => s !== '').join(' ').trim()
  const text = Array.from(flat).slice(0, MAX_BODY_LENGTH).join('')
  return `${l.isMine ? 'Moi' : l.authorName} : ${text}`
}

/** The message to answer: the quoted one, else the last line when someone else wrote it. Null when none. */
export function anchor(lines: SuggestionLine[], quoted: SuggestionLine | null): SuggestionLine | null {
  if (quoted) return isEligible(quoted) ? quoted : null
  const last = lines[lines.length - 1]
  return last && isEligible(last) && !last.isMine ? last : null
}

/** The model's instructions, given apart from the prompt. */
export const INSTRUCTIONS =
  'Tu aides « Moi » à répondre dans une messagerie. On te donne le contexte récent, puis le message auquel ' +
  `répondre. Écris la réponse de « Moi » à CE message : une seule phrase courte (${MAX_REPLY_LENGTH} caractères ` +
  'au plus), naturelle, dans la langue de la conversation, sans guillemets ni préfixe. Ne répète jamais un ' +
  'message déjà écrit par « Moi ».'

/** The message the prompt answers: the quoted one, else the last eligible line. */
function target(lines: SuggestionLine[], quoted: SuggestionLine | null): SuggestionLine | null {
  return quoted ?? lines.filter(isEligible).at(-1) ?? null
}

/** The last eligible lines before the message to answer, that message left out. */
export function context(lines: SuggestionLine[], quoted: SuggestionLine | null): SuggestionLine[] {
  const t = target(lines, quoted)
  return lines.filter((l) => isEligible(l) && l.id !== t?.id).slice(-MAX_CONTEXT_LINES)
}

export function prompt(title: string, lines: SuggestionLine[], quoted: SuggestionLine | null): string {
  const kept = context(lines, quoted)
  let text = kept.length > 0 ? `Contexte (conversation « ${title} ») :\n${kept.map(rendered).join('\n')}\n\n` : ''
  text += 'Message auquel répondre :'
  const t = target(lines, quoted)
  if (t) text += `\n${rendered(t)}`
  return text
}

const EDGE_CHARS = new Set(['«', '»', '"', '“', '”', "'"])

function trimEdges(s: string): string {
  const chars = Array.from(s)
  let start = 0
  let end = chars.length
  while (start < end && EDGE_CHARS.has(chars[start])) start++
  while (end > start && EDGE_CHARS.has(chars[end - 1])) end--
  return chars.slice(start, end).join('')
}

/** The reply ready to show, or null when empty, too long, a copy of the message it answers, or a copy of one of
 *  the `mine` bodies (the lines of « Moi » in the context). */
export function clean(raw: string, last: SuggestionLine, mine: string[]): string | null {
  const first = raw.split(NEWLINES).map((s) => s.trim()).find((s) => s !== '')
  if (first === undefined) return null
  let text = first
  for (const prefix of ['Moi :', 'Moi :', 'Moi:']) {
    if (text.startsWith(prefix)) {
      text = text.slice(prefix.length)
      break
    }
  }
  text = trimEdges(text.trim()).trim()
  if (text === '' || Array.from(text).length > MAX_REPLY_LENGTH) return null
  const normalized = (s: string) => s.trim().toLowerCase()
  const reply = normalized(text)
  return [last.body, ...mine].some((s) => normalized(s) === reply) ? null : text
}

/** The on-device model: the instructions and the prompt in, the raw reply out. Should honour the signal, but is
 *  never waited on. */
export type Suggester = (instructions: string, prompt: string, signal: AbortSignal) => Promise<string>
