// Notifications while the tab is open but not in front (spec §7), with the Mac's rule (`alert.ts`).
// The server pushes nothing to a web session.

import type { Message } from '../lib/api/types'
import type { Session } from '../lib/session.svelte'
import { alertContent } from '../lib/logic/alert'
import { otherMembers, titleOf } from './rows'
import { mentionNamesOf } from '../lib/logic/mentions'
import { memberNameIn } from '../lib/logic/memberName'

/** Notifications on screen, by conversation, with their message's seq: reading up to it closes them (#82). */
const shown = new Map<string, { seq: number; notification: Notification }[]>()

export function notificationsSupported(): boolean {
  return typeof Notification !== 'undefined'
}

export function notificationPermission(): NotificationPermission | 'unsupported' {
  return notificationsSupported() ? Notification.permission : 'unsupported'
}

/** Browsers refuse a permission request that does not come from a click. */
export async function askNotificationPermission(): Promise<NotificationPermission | 'unsupported'> {
  if (!notificationsSupported()) return 'unsupported'
  return Notification.requestPermission()
}

/** A click opens the conversation on the message notified (#50). */
export function notifyIncoming(
  session: Session,
  messages: Message[],
  open: (conversationId: string, messageId: string) => void,
  now = new Date(),
): void {
  if (notificationPermission() !== 'granted') return
  if (document.visibilityState === 'visible' && document.hasFocus()) return
  const data = session.data
  for (const message of messages) {
    const conversation = data.conversations[message.conversation_id]
    if (!conversation) continue
    const author = data.users[message.author_id]
    const mine = data.members[conversation.id]?.[session.me.id]
    const isGroup = conversation.kind === 'group'
    const members = data.members[conversation.id] ?? {}
    const others = otherMembers(data, conversation.id, session.me.id)
    const content = alertContent({
      message,
      me: session.me.id,
      myName: session.me.display_name,
      myNickname: isGroup ? mine?.nickname ?? null : null,
      // Real names first, then the others' nicknames (#261); mine is passed apart.
      memberNames: mentionNamesOf([session.me, ...others].map((u) => ({
        user_id: u.id, display_name: u.display_name, nickname: isGroup && u.id !== session.me.id ? members[u.id]?.nickname : null,
      }))),
      // « Le Baron @Rob dans Famille », as the push (#261).
      authorName: author ? memberNameIn(data, conversation.id, author.id).text : 'Quelqu’un',
      // Neither an AI nor the system account (#213) mentions anyone, as on the server.
      authorIsHuman: (author?.kind ?? 'human') === 'human',
      authorBlocked: session.blocked.has(message.author_id),
      conversation: {
        kind: conversation.kind,
        title: conversation.kind === 'group' ? titleOf(data, conversation, session.me.id) : conversation.title,
        mutedUntil: mine?.muted_until ? new Date(mine.muted_until) : null,
      },
      now,
    })
    if (!content) continue
    const notification = new Notification(content.title, { body: content.body, tag: content.messageId, icon: '/bije-logo.svg' })
    notification.onclick = () => {
      window.focus()
      open(content.conversationId, content.messageId)
      notification.close()
    }
    notification.onclose = () => forget(content.conversationId, notification)
    shown.set(content.conversationId, [...(shown.get(content.conversationId) ?? []), { seq: message.seq, notification }])
  }
}

/**
 * Closes the notifications of the messages read, here or on another device: those at or below my
 * read position. `lastReadSeqOf` is undefined for a conversation I am no longer in: all of its go.
 */
export function closeReadNotifications(lastReadSeqOf: (conversationId: string) => number | undefined): void {
  for (const [conversationId, entries] of [...shown]) {
    const lastReadSeq = lastReadSeqOf(conversationId) ?? Infinity
    const read = entries.filter((entry) => entry.seq <= lastReadSeq)
    if (!read.length) continue
    const rest = entries.filter((entry) => entry.seq > lastReadSeq)
    if (rest.length) shown.set(conversationId, rest)
    else shown.delete(conversationId)
    for (const { notification } of read) notification.close()
  }
}

function forget(conversationId: string, notification: Notification): void {
  const rest = (shown.get(conversationId) ?? []).filter((entry) => entry.notification !== notification)
  if (rest.length) shown.set(conversationId, rest)
  else shown.delete(conversationId)
}
