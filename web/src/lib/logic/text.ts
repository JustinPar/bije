// Text shown for messages (port of MessageText.swift and Queries.previewText).

import { parseMarkdown } from './markdown'
import { voicePreview } from './voice'
import { filePreview } from './file'
import { videoPreview } from './video'
import type { Message } from '../api/types'
import { pollPreview, pollQuestion } from './poll'
import { bijouPreviewFromBody } from './bijou'

/** Under a message the author's AI agent sent (`via_agent`): « via l'IA de Martin », or « via ton IA » on mine. */
export function viaAgentLabel(authorName: string, mine: boolean): string {
  return mine ? 'via ton IA' : `via l’IA de ${authorName}`
}

/**
 * "Léa écrit…", "Léa et Tom écrivent…", "iavener réfléchit…" (an AI persona composes its answer).
 * `names` are the people typing, `botNames` the AI personas.
 */
export function typingLine(names: string[], botNames: string[]): string | null {
  if (names.length === 0 && botNames.length > 0) {
    if (botNames.length === 1) return `${botNames[0]} réfléchit…`
    if (botNames.length === 2) return `${botNames[0]} et ${botNames[1]} réfléchissent…`
    return 'Plusieurs IA réfléchissent…'
  }
  const all = [...names, ...botNames]
  switch (all.length) {
    case 0:
      return null
    case 1:
      return `${all[0]} écrit…`
    case 2:
      return `${all[0]} et ${all[1]} écrivent…`
    default:
      return 'Plusieurs personnes écrivent…'
  }
}

/**
 * A message as a one-line preview: Markdown reduced to its plain text, photos marked 📷, voice messages 🎤,
 * files 📎 with their name, videos 🎬. `durationMs`: a voice message's or a video's length.
 */
export function previewText(kind: string, body: string, deleted: boolean, durationMs?: number | null, fileName?: string | null, animated?: boolean): string {
  if (deleted) return 'Message supprimé'
  if (kind === 'system') return body
  if (kind === 'voice') return voicePreview(durationMs)
  if (kind === 'file') return filePreview(fileName)
  if (kind === 'video') return videoPreview(body, durationMs)
  // The fallback body starts with « 📊 Sondage : <question> ».
  if (kind === 'poll') return pollPreview(pollQuestion(null, body))
  // A Bijou's card: « 💎 <title> », from its fallback body (« 💎 Bijou : <title> » first).
  if (kind === 'bijou') return bijouPreviewFromBody(body)
  // An animated image is « GIF », its caption ignored, like the push (#13).
  if (kind === 'image' && animated) return 'GIF'
  const plain = parseMarkdown(body).plainText
  if (kind === 'image') return plain === '' ? '📷 Photo' : `📷 ${plain}`
  return plain
}

/** `previewText` of a message the server sent. */
export function messagePreview(m: Pick<Message, 'kind' | 'body' | 'deleted_at' | 'voice' | 'file' | 'image' | 'video'>): string {
  return previewText(m.kind, m.body, !!m.deleted_at, m.voice?.duration_ms ?? m.video?.duration_ms, m.file?.name, m.image?.animated)
}

/**
 * Conversation list line: "Toi : …" for mine, "Léa : …" for others in a group, bare text in a
 * direct. A system line passes `isMine: false, authorName: null` and gets no prefix.
 */
export function listPreview(text: string, opts: { isMine: boolean; authorName: string | null; isGroup: boolean }): string {
  if (opts.isMine) return `Toi : ${text}`
  if (opts.isGroup && opts.authorName !== null) return `${opts.authorName} : ${text}`
  return text
}

/** Group size: "1 membre", "4 membres". */
export function memberCount(n: number): string {
  return n === 1 ? '1 membre' : `${n} membres`
}
