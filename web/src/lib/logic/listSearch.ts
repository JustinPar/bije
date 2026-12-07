// The search field of the conversation list (#46, BijeKit's ConversationSearch): people first (my direct
// conversations, then the people I have none with yet), then the groups whose name, or one of whose
// members' names, contains the text. Shared cases: contract/cases/list_search.json.

import type { User, Uuid } from '../api/types'

/** Case- and accent-insensitive (« lea » finds « Léa »). */
export function fold(text: string): string {
  return text.normalize('NFD').replace(/\p{M}/gu, '').toLocaleLowerCase('fr')
}

export interface SearchContext {
  /** Names of the other human members, per conversation (the AI never matches). */
  memberNames: Record<Uuid, string[]>
  /** People I already have a direct conversation with. */
  directPartners: Set<Uuid>
  /** Everyone but me. */
  directory: User[]
}

export interface ListSearchResults<C> {
  /** My direct conversations with a matching person, in the list's order (most recent first). */
  directs: C[]
  /** Matching people I have no direct conversation with yet, by name (a click starts one). */
  people: User[]
  /** In the list's order, with the members whose name matched, by name (« avec Martin D., Martin L. »). */
  groups: { conversation: C; members: string[] }[]
}

const byName = (a: string, b: string) => (fold(a) < fold(b) ? -1 : fold(a) > fold(b) ? 1 : 0)

/** `conversations` are the list, most recent first. A blank query finds nothing. */
export function listSearch<C extends { id: Uuid; kind: 'direct' | 'group'; title: string }>(
  query: string,
  conversations: C[],
  context: SearchContext,
): ListSearchResults<C> {
  const wanted = fold(query.trim())
  if (wanted === '') return { directs: [], people: [], groups: [] }
  const matches = (text: string) => fold(text).includes(wanted)
  const directs = conversations.filter((c) => c.kind === 'direct' && matches(c.title))
  const people = context.directory
    .filter((u) => u.kind === 'human' && !u.deleted && !context.directPartners.has(u.id) && matches(u.display_name))
    .sort((a, b) => byName(a.display_name, b.display_name))
  const groups = conversations
    .filter((c) => c.kind === 'group')
    .map((conversation) => ({ conversation, members: (context.memberNames[conversation.id] ?? []).filter(matches).sort(byName) }))
    .filter((g) => g.members.length > 0 || matches(g.conversation.title))
  return { directs, people, groups }
}
