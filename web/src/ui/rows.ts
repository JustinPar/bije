// What the conversation list shows for each conversation (same rules as the iPhone's list query,
// docs/superpowers/research/2026-10-06-bijekit-logic-for-web.md §4, §5, §9).

import type { Conversation, Message, User, Uuid } from '../lib/api/types'
import type { OutboxItem } from '../lib/outbox/outbox'
import type { Data } from '../lib/sync/data'
import { conversationKind, type ConversationKind } from '../lib/logic/conversationKind'
import { conversationTitle, isSelfConversation, SELF_TITLE } from '../lib/logic/people'
import { listPreview, messagePreview, previewText } from '../lib/logic/text'
import { unreadState } from '../lib/logic/reads'
import type { SearchContext } from '../lib/logic/listSearch'
import { memberNameIn } from '../lib/logic/memberName'
import { groupEmoji } from '../lib/logic/groupPicture'

export interface Row {
  id: Uuid
  title: string
  /** Direct message, private or public group (#15): the sign before the title. */
  conversationKind: ConversationKind
  kind: 'person' | 'group' | 'bot'
  avatarMediaId: Uuid | null
  /** A group's emoji without a photo (the contract's « Group emoji »). */
  avatarEmoji: string | null
  preview: string
  date: Date
  unread: number
  /** I marked it « non lu »: a dot when nothing is unread (`showsUnreadDot`). */
  markedUnread: boolean
  muted: boolean
}

export function otherMembers(data: Data, conversationId: Uuid, me: Uuid): User[] {
  return Object.values(data.members[conversationId] ?? {})
    .filter((m) => m.user_id !== me)
    .map((m) => data.users[m.user_id])
    .filter((u): u is User => !!u)
}

/** « Toi »: a direct conversation whose only member is me. */
export function isSelf(data: Data, conversation: Conversation, me: Uuid): boolean {
  return isSelfConversation(conversation.kind, Object.keys(data.members[conversation.id] ?? {}), me)
}

export function titleOf(data: Data, conversation: Conversation, me: Uuid): string {
  if (isSelf(data, conversation, me)) return SELF_TITLE
  return conversationTitle(conversation, otherMembers(data, conversation.id, me).map((u) => u.display_name))
}

/** A group shows its photo, else its emoji; a direct conversation the other person's photo (mine for « Toi »). */
export function avatarOf(data: Data, conversation: Conversation, me: Uuid): { kind: Row['kind']; mediaId: Uuid | null; emoji: string | null } {
  if (conversation.kind === 'group') return { kind: 'group', mediaId: conversation.avatar_media_id, emoji: groupEmoji(conversation) }
  if (isSelf(data, conversation, me)) return { kind: 'person', mediaId: data.users[me]?.avatar_media_id ?? null, emoji: null }
  const other = otherMembers(data, conversation.id, me)[0]
  return { kind: other?.kind === 'bot' ? 'bot' : 'person', mediaId: other?.avatar_media_id ?? null, emoji: null }
}

export function rows(data: Data, outbox: OutboxItem[], me: Uuid, now: Date): Row[] {
  return Object.values(data.conversations)
    .map((conversation) => {
      const pending = outbox.filter((i) => i.conversation_id === conversation.id).at(-1)
      const messages = data.messages[conversation.id] ?? []
      const last: Message | undefined = messages.at(-1)
      const isGroup = conversation.kind === 'group'
      let preview = ''
      let date = new Date(conversation.created_at)
      if (pending) {
        preview = listPreview(previewText(pending.kind, pending.body, false, pending.duration_ms, pending.file?.name, pending.image?.animated), { isMine: true, authorName: null, isGroup })
        date = new Date(pending.created_at)
      } else if (last) {
        const author = data.users[last.author_id]
        const system = last.kind === 'system'
        preview = listPreview(messagePreview(last), {
          isMine: !system && last.author_id === me,
          authorName: system || !author ? null : memberNameIn(data, conversation.id, author.id).text,
          isGroup,
        })
        date = new Date(last.created_at)
      }
      const mine = data.members[conversation.id]?.[me]
      const avatar = avatarOf(data, conversation, me)
      const { unread, markedUnread } = unreadState(conversation.last_seq, mine)
      return {
        id: conversation.id,
        title: titleOf(data, conversation, me),
        conversationKind: conversationKind(conversation.kind, conversation.visibility, conversation.bijou_id),
        kind: avatar.kind,
        avatarMediaId: avatar.mediaId,
        avatarEmoji: avatar.emoji,
        preview,
        date,
        unread,
        markedUnread,
        muted: !!mine?.muted_until && new Date(mine.muted_until) > now,
      }
    })
    .sort((a, b) => b.date.getTime() - a.date.getTime())
}

/** What the list's search needs besides the rows (BijeKit's `Queries.searchContext`). The people I blocked (#3) are
 * found neither among the people nor by their name in a group; my direct conversation with them still is, by its title. */
export function searchContext(data: Data, me: Uuid, blocked: ReadonlySet<Uuid> = new Set()): SearchContext {
  const memberNames: Record<Uuid, string[]> = {}
  const directPartners = new Set<Uuid>()
  for (const conversation of Object.values(data.conversations)) {
    const others = otherMembers(data, conversation.id, me)
    if (conversation.kind === 'direct') for (const user of others) directPartners.add(user.id)
    memberNames[conversation.id] = others.filter((u) => u.kind === 'human' && !blocked.has(u.id)).map((u) => u.display_name)
  }
  return { memberNames, directPartners, directory: Object.values(data.users).filter((u) => u.id !== me && !blocked.has(u.id)) }
}
