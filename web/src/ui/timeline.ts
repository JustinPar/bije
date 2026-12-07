// The rows of a conversation, oldest first: the server's messages, then my sends still in the
// outbox, with the iPhone's grouping (runs of 2 minutes, day separators: logic/layout.ts).

import type { Message, Uuid } from '../lib/api/types'
import type { OutboxItem } from '../lib/outbox/outbox'
import type { Data } from '../lib/sync/data'
import { positions, type Position } from '../lib/logic/layout'

export type TimelineRow =
  | { key: string; type: 'message'; message: Message; mine: boolean; position: Position }
  | { key: string; type: 'pending'; item: OutboxItem; mine: true; position: Position }

export function timeline(data: Data, outbox: OutboxItem[], conversationId: Uuid, me: Uuid, now: Date, timeZone?: string): TimelineRow[] {
  const messages = data.messages[conversationId] ?? []
  // A send the server already has (same client_id) shows once, as the server's message.
  const delivered = new Set(messages.filter((m) => m.author_id === me && m.client_id).map((m) => m.client_id))
  const pending = outbox.filter((i) => i.conversation_id === conversationId && !delivered.has(i.client_id))
  const items = [
    ...messages.map((m) => ({ authorId: m.author_id, date: new Date(m.created_at), isSystem: m.kind === 'system' })),
    ...pending.map((i) => ({ authorId: me, date: new Date(i.created_at), isSystem: false })),
  ]
  const layout = positions(items, now, timeZone)
  return [
    ...messages.map((message, i): TimelineRow => ({ key: message.id, type: 'message', message, mine: message.author_id === me, position: layout[i] })),
    ...pending.map((item, i): TimelineRow => ({ key: `local:${item.client_id}`, type: 'pending', item, mine: true, position: layout[messages.length + i] })),
  ]
}
