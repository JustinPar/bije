// The browser's own notification for a message received over the live socket (port of
// LocalAlert.content, branch feat/mac-2). Same text and mute rule as the push
// (server/src/push/fanout.rs): a muted conversation stays silent unless the message mentions me.

import { mentionRanges } from './mentions'
import { voicePreview } from './voice'
import { filePreview } from './file'
import { videoPreview } from './video'
import { pollPreview, pollQuestion } from './poll'

/** The push's BODY_MAX_CHARS, counted in graphemes. */
export const ALERT_BODY_MAX_CHARS = 180
/** Older messages came with a catch-up sync: already pushed, or stale. */
export const ALERT_MAX_AGE_S = 120

export interface AlertContent {
  messageId: string
  conversationId: string
  title: string
  body: string
}

const segmenter = new Intl.Segmenter('fr', { granularity: 'grapheme' })

/**
 * null: no notification (mine, a system line, deleted, too old, from a person I blocked (#3), or muted without a
 * mention of me).
 * `memberNames`: the conversation's people, so that « @Marie Claire » does not count as « @Marie ».
 */
export function alertContent(input: {
  message: {
    id: string; conversation_id: string; author_id: string; kind: string; body: string; deleted_at: string | null; created_at: string
    voice?: { duration_ms: number } | null
    file?: { name: string } | null
    image?: { animated: boolean } | null
    video?: { duration_ms: number } | null
    via_agent?: boolean
    poll?: { question: string } | null
  }
  me: string
  myName: string | null
  /** My nickname in this group (#261): `@Le Baron` mentions me too. */
  myNickname?: string | null
  memberNames: string[]
  authorName: string
  authorIsHuman: boolean
  /** I blocked the author (#3): never a notification, mention or not. */
  authorBlocked?: boolean
  conversation: { kind: string; title: string | null; mutedUntil: Date | null }
  now: Date
}): AlertContent | null {
  const { message, me, myName, memberNames, authorIsHuman, conversation, now } = input
  const myNames = [myName, input.myNickname ?? null].filter((n): n is string => !!n)
  // « Martin (via son IA) » when the author's agent wrote it, as the push says (agent_author).
  const authorName = message.via_agent ? `${input.authorName} (via son IA)` : input.authorName
  const age = (now.getTime() - Date.parse(message.created_at)) / 1000
  if (input.authorBlocked || message.author_id === me || message.kind === 'system' || message.deleted_at !== null || !(age <= ALERT_MAX_AGE_S)) {
    return null
  }
  // A poll is read by its question, not by the fallback body written for older apps (as the push).
  const text = message.kind === 'poll' ? pollQuestion(message.poll, message.body) : message.body
  // Only a person's message mentions (as on the server: the bot's never do).
  const mentioned =
    authorIsHuman &&
    myName !== null &&
    mentionRanges(text, [...memberNames, ...myNames]).some((r) => {
      const name = text.slice(r.start + 1, r.end)
      // A real name wins a tie with a nickname: someone else called like my nickname is not me.
      if (name.localeCompare(myName, undefined, { sensitivity: 'accent' }) === 0) return true
      return myNames.length > 1 && name.localeCompare(myNames[1], undefined, { sensitivity: 'accent' }) === 0
        && !memberNames.some((n) => n.localeCompare(name, undefined, { sensitivity: 'accent' }) === 0)
    })
  const muted = conversation.mutedUntil !== null && conversation.mutedUntil.getTime() > now.getTime()
  if (muted && !mentioned) return null

  const group = conversation.kind === 'group' ? conversation.title : null
  let title: string
  if (mentioned) title = group !== null ? `${authorName} te mentionne dans ${group}` : `${authorName} te mentionne`
  else title = group !== null ? `${authorName} dans ${group}` : authorName

  let body: string
  if (message.kind === 'image') {
    body = message.image?.animated ? 'GIF' : '📷 Photo'
  } else if (message.kind === 'voice') {
    body = voicePreview(message.voice?.duration_ms)
  } else if (message.kind === 'file') {
    body = shorten(filePreview(message.file?.name))
  } else if (message.kind === 'video') {
    body = shorten(videoPreview(message.body, message.video?.duration_ms))
  } else if (message.kind === 'poll') {
    body = shorten(pollPreview(text))
  } else {
    body = shorten(message.body)
  }
  return { messageId: message.id, conversationId: message.conversation_id, title, body }
}

/** At most ALERT_BODY_MAX_CHARS characters, then « … ». */
function shorten(text: string): string {
  const chars = Array.from(segmenter.segment(text), (s) => s.segment)
  return chars.length > ALERT_BODY_MAX_CHARS ? chars.slice(0, ALERT_BODY_MAX_CHARS).join('') + '…' : text
}
