// The local copy of the server's data, fed by /sync: a snapshot, then events in id order
// (contract §4-5). Plain objects, mutated in place, so that Svelte's `$state` tracks them.

import type { Bijou, BijouCard, BijouStatus, BijouSuggestion, Conversation, Member, Message, MessagesPage, PrivateTranslation, Reaction, Snapshot, SyncEvent, User, Uuid } from '../api/types'
import { keepsTranslation } from '../logic/privateTranslation'

export interface Data {
  cursor: number
  users: Record<Uuid, User>
  conversations: Record<Uuid, Conversation>
  /** conversation id → user id → member */
  members: Record<Uuid, Record<Uuid, Member>>
  /** conversation id → messages, ascending seq */
  messages: Record<Uuid, Message[]>
  /** message id → reactions, by created_at */
  reactions: Record<Uuid, Reaction[]>
  /** The Bijoux the server answered (`GET /bijoux`, `GET /bijoux/{id}`…): never in a snapshot, kept across one. */
  bijoux: Record<Uuid, Bijou>
  /** My « Qui est chaud ? » suggestions (`GET /bijoux/suggestions`), newest first. */
  bijouSuggestions: BijouSuggestion[]
  /** message id → my private translation of it (« Traduire » in its menu): this browser's only, never from the
   * server's sync; forgotten once the message is edited or deleted. */
  privateTranslations: Record<Uuid, PrivateTranslation>
}

export function emptyData(): Data {
  return { cursor: 0, users: {}, conversations: {}, members: {}, messages: {}, reactions: {}, bijoux: {}, bijouSuggestions: [], privateTranslations: {} }
}

export function messagesOf(data: Data, conversationId: Uuid): Message[] {
  return data.messages[conversationId] ?? []
}

/** An event about a conversation this copy does not know: the caller resyncs from 0. */
export class UnknownConversation extends Error {}

/**
 * Replaces the copy with the snapshot, keeping the older history already loaded for the
 * conversations that are still there (the snapshot has only the last 50 messages of each).
 */
export function applySnapshot(data: Data, snapshot: Snapshot, cursor: number): void {
  const present = new Set(snapshot.conversations.map((c) => c.id))
  const kept: Record<Uuid, Message[]> = {}
  const keptReactions: Record<Uuid, Reaction[]> = {}
  for (const [conversationId, list] of Object.entries(data.messages)) {
    if (!present.has(conversationId)) continue
    kept[conversationId] = list
    for (const message of list) if (data.reactions[message.id]) keptReactions[message.id] = data.reactions[message.id]
  }
  // The snapshot holds no Bijou: the ones loaded stay, and so do the suggestions.
  // Nor my private translations: those of the messages still there stay, until the snapshot's copy differs.
  const { bijoux, bijouSuggestions } = data
  const keptTranslations: Data['privateTranslations'] = {}
  for (const list of Object.values(kept)) for (const message of list) if (data.privateTranslations?.[message.id]) keptTranslations[message.id] = data.privateTranslations[message.id]
  Object.assign(data, emptyData(), { cursor, messages: kept, reactions: keptReactions, bijoux: bijoux ?? {}, bijouSuggestions: bijouSuggestions ?? [], privateTranslations: keptTranslations })
  for (const user of snapshot.users) data.users[user.id] = user
  for (const conversation of snapshot.conversations) data.conversations[conversation.id] = conversation
  for (const member of snapshot.members) upsertMember(data, member)
  for (const message of snapshot.messages) {
    // A snapshot is authoritative (events are not): a reduced card says the Bijou is not mine to see, so the
    // Bijou I held and the full cards of it go, whatever I knew.
    if (message.bijou && !message.bijou.visible) dropBijou(data, message.bijou.id)
    upsertMessage(data, message, true)
    delete data.reactions[message.id]
  }
  for (const reaction of snapshot.reactions) setReaction(data, reaction)
}

/** Applies one event; returns the new messages of others it brought (for notifications). */
export function applyEvent(data: Data, event: SyncEvent, me: Uuid): Message[] {
  if (NEEDS_CONVERSATION.has(event.type) && event.conversation_id && !data.conversations[event.conversation_id]) {
    throw new UnknownConversation(event.conversation_id)
  }
  switch (event.type) {
    case 'message.new': {
      const { message } = event.payload as { message: Message }
      const known = messagesOf(data, message.conversation_id).some((m) => m.id === message.id)
      upsertMessage(data, message)
      return !known && message.author_id !== me && message.kind !== 'system' ? [message] : []
    }
    case 'message.updated': {
      const { message } = event.payload as { message: Message }
      if (messagesOf(data, message.conversation_id).some((m) => m.id === message.id)) upsertMessage(data, message)
      return []
    }
    case 'reaction.set': {
      const p = event.payload as { conversation_id: Uuid; message_id: Uuid; user_id: Uuid; emoji: string }
      if (!messagesOf(data, p.conversation_id).some((m) => m.id === p.message_id)) return []
      setReaction(data, { message_id: p.message_id, user_id: p.user_id, emoji: p.emoji, created_at: (event as { created_at?: string }).created_at ?? new Date().toISOString() })
      return []
    }
    case 'reaction.unset': {
      const p = event.payload as { message_id: Uuid; user_id: Uuid; emoji: string }
      const list = data.reactions[p.message_id]
      if (list) data.reactions[p.message_id] = list.filter((r) => !(r.user_id === p.user_id && r.emoji === p.emoji))
      return []
    }
    case 'read.updated': {
      const p = event.payload as { conversation_id: Uuid; user_id: Uuid; seq: number }
      const member = data.members[p.conversation_id]?.[p.user_id]
      if (member && p.seq > member.last_read_seq) member.last_read_seq = p.seq
      return []
    }
    case 'conversation.updated': {
      const p = event.payload as { conversation: Conversation; members?: Member[]; users?: User[]; messages?: Message[]; reactions?: Reaction[] }
      data.conversations[p.conversation.id] = p.conversation
      for (const user of p.users ?? []) data.users[user.id] = user
      for (const member of p.members ?? []) upsertMember(data, member)
      for (const message of p.messages ?? []) upsertMessage(data, message)
      for (const reaction of p.reactions ?? []) setReaction(data, reaction)
      return []
    }
    case 'member.added': {
      const p = event.payload as { member: Member; user?: User }
      if (p.user) data.users[p.user.id] = p.user
      upsertMember(data, p.member)
      return []
    }
    case 'member.updated':
      upsertMember(data, (event.payload as { member: Member }).member)
      return []
    case 'member.removed': {
      const p = event.payload as { conversation_id: Uuid; user_id: Uuid }
      if (p.user_id === me) dropConversation(data, p.conversation_id)
      else if (data.members[p.conversation_id]) delete data.members[p.conversation_id][p.user_id]
      return []
    }
    case 'poll.voted': {
      // Private to me (no conversation id): my answers, also for an anonymous poll.
      const p = event.payload as { message_id: Uuid; option_ids: Uuid[] }
      for (const list of Object.values(data.messages)) {
        const message = list.find((m) => m.id === p.message_id)
        if (message?.poll) message.poll.my_votes = p.option_ids
      }
      return []
    }
    case 'user.updated': {
      const { user } = event.payload as { user: User }
      data.users[user.id] = user
      return []
    }
    default:
      // quick_reactions.changed, settings.changed, server.updated, bijou.changed, bijou_suggestion.changed (the session
      // refetches them) and types this client does not know yet.
      return []
  }
}

const NEEDS_CONVERSATION = new Set(['message.new', 'message.updated', 'reaction.set', 'reaction.unset', 'read.updated', 'member.updated'])

export function addHistory(data: Data, page: MessagesPage): void {
  for (const message of page.messages) upsertMessage(data, message)
  for (const reaction of page.reactions) setReaction(data, reaction)
}

/**
 * The record's value for `key`, created if missing. Read back after the assignment: inside Svelte's
 * `$state` the stored value is a proxy of the one assigned, and only changes made through that proxy
 * are seen (`(record[key] ??= [])` would hand back the raw array).
 */
function entry<T>(record: Record<string, T>, key: string, make: () => T): T {
  if (!(key in record)) record[key] = make()
  return record[key]
}

function upsertMember(data: Data, member: Member): void {
  entry<Record<Uuid, Member>>(data.members, member.conversation_id, () => ({}))[member.user_id] = member
}

function upsertMessage(data: Data, message: Message, fromSnapshot = false): void {
  // A card from a shared event carries no `my_status`; with nothing known for it, the Bijou I hold says it (the
  // creator of a public Bijou never sees « Participer » on their own card).
  const held = message.bijou ? data.bijoux[message.bijou.id] : undefined
  if (message.bijou && held && !('my_status' in message.bijou) && !knownStatus(data, message)) {
    message = { ...message, bijou: { ...message.bijou, my_status: held.my_status } }
  }
  const conversation = data.conversations[message.conversation_id]
  if (conversation && message.seq > conversation.last_seq) conversation.last_seq = message.seq
  const list = entry(data.messages, message.conversation_id, () => [])
  const index = list.findIndex((m) => m.id === message.id)
  if (index >= 0) {
    // Edited or deleted: my private translation no longer says what it says.
    if (data.privateTranslations?.[message.id] && !keepsTranslation(list[index], message)) delete data.privateTranslations[message.id]
    // A shared event carries no `my_votes`: keep the ones I knew.
    const known = list[index].poll?.my_votes
    if (message.poll && message.poll.my_votes === undefined && known) message.poll.my_votes = known
    const card = list[index].bijou
    // Copies, not changes: the session reads the event's own card after this (a reduced one asks for the Bijou).
    if (message.bijou && card && card.id === message.bijou.id) {
      // A shared event always carries the reduced card of a private Bijou: a full one I hold stays (the session
      // asks for the Bijou, which refreshes it or reduces it on a 404). A snapshot is mine: its card is the truth.
      if (!fromSnapshot && !message.bijou.visible && card.visible) message = { ...message, bijou: card }
      // It carries no `my_status` either: keep mine.
      else if (!('my_status' in message.bijou) && 'my_status' in card) message = { ...message, bijou: { ...message.bijou, my_status: card.my_status } }
    }
    list[index] = message
    return
  }
  let at = list.length
  while (at > 0 && list[at - 1].seq > message.seq) at--
  list.splice(at, 0, message)
}

/** The card of this message I hold already says my answer. */
function knownStatus(data: Data, message: Message): boolean {
  const card = (data.messages[message.conversation_id] ?? []).find((m) => m.id === message.id)?.bijou
  return !!card && card.id === message.bijou?.id && 'my_status' in card
}

function setReaction(data: Data, reaction: Reaction): void {
  const list = entry(data.reactions, reaction.message_id, () => [])
  if (!list.some((r) => r.user_id === reaction.user_id && r.emoji === reaction.emoji)) list.push(reaction)
}

function dropConversation(data: Data, conversationId: Uuid): void {
  for (const message of data.messages[conversationId] ?? []) {
    delete data.reactions[message.id]
    if (data.privateTranslations) delete data.privateTranslations[message.id]
  }
  delete data.messages[conversationId]
  delete data.members[conversationId]
  delete data.conversations[conversationId]
}

// Bijoux. Their cards live in the messages; a Bijou the server answered is the reader's view, so its cards follow it.

/** The Bijoux of reduced cards an event brought: the session asks for each (200 fills the card, 404 leaves it). */
export function reducedCardBijoux(event: SyncEvent): Uuid[] {
  let messages: Message[] = []
  if (event.type === 'message.new' || event.type === 'message.updated') messages = [(event.payload as { message: Message }).message]
  else if (event.type === 'conversation.updated') messages = (event.payload as { messages?: Message[] }).messages ?? []
  return messages.flatMap((m) => (m.bijou && !m.bijou.visible ? [m.bijou.id] : []))
}

/** Applies `change` to every card held; null leaves a card as it is. */
function rewriteCards(data: Data, change: (card: BijouCard) => BijouCard | null): void {
  for (const list of Object.values(data.messages)) {
    for (const message of list) {
      const changed = message.bijou ? change(message.bijou) : null
      if (changed) message.bijou = changed
    }
  }
}

/** A Bijou the server answered: kept, and its cards filled in from it (a reduced one becomes full). */
export function applyBijou(data: Data, bijou: Bijou): void {
  data.bijoux[bijou.id] = bijou
  rewriteCards(data, (card) => card.id !== bijou.id ? null : {
    ...card,
    title: bijou.title,
    starts_at: bijou.starts_at,
    ends_at: bijou.ends_at,
    location: bijou.location,
    banner: bijou.banner,
    visibility: bijou.visibility,
    cancelled: bijou.cancelled_at !== null,
    counts: bijou.counts,
    going_preview: bijou.responses.filter((r) => r.status === 'going').slice(0, 3).map((r) => r.user_id),
    visible: true,
    my_status: bijou.my_status,
  })
}

/** The Bijou is gone for me (404): forgotten, and its cards fall back to « 🔒 Sur invitation ». */
export function dropBijou(data: Data, bijouId: Uuid): void {
  delete data.bijoux[bijouId]
  rewriteCards(data, (card) => card.id !== bijouId || !card.visible ? null : {
    ...card, visible: false, ends_at: null, location: null, counts: null, going_preview: [], my_status: null,
  })
}

/**
 * A fresh first page of a list: the cached Bijoux of that list (`inList`) it does not hold are forgotten, then
 * each one is applied.
 */
export function replaceBijoux(data: Data, bijoux: Bijou[], inList: (bijou: Bijou) => boolean): void {
  const kept = new Set(bijoux.map((b) => b.id))
  for (const old of Object.values(data.bijoux)) if (inList(old) && !kept.has(old.id)) delete data.bijoux[old.id]
  for (const bijou of bijoux) applyBijou(data, bijou)
}

/** My answer, at once on the Bijou and on every card of it (events carry no `my_status`). */
export function setMyBijouStatus(data: Data, bijouId: Uuid, status: BijouStatus | null): void {
  const bijou = data.bijoux[bijouId]
  if (bijou) bijou.my_status = status
  rewriteCards(data, (card) => (card.id === bijouId ? { ...card, my_status: status } : null))
}
