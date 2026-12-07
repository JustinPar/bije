// The external AI agents switch of a conversation (spec 2026-10-20-conversation-settings-redesign-design.md),
// same rules as BijeKit's `ConversationDetails.agentsState`.
import type { Conversation, Member, Uuid } from '../api/types'

export const AGENTS_TITLE = 'Agents IA externes'

export type AgentsState =
  | { kind: 'allowed' }
  | { kind: 'blockedByGroup' }
  /** I refuse them in this direct conversation (the other side may too). */
  | { kind: 'blockedByMe' }
  /** Only the other side of the direct conversation refuses them: my switch stays on. */
  | { kind: 'blockedByOther'; name: string }

/** null from an older server (nothing shown). */
export function agentsState(conversation: Conversation, members: Record<Uuid, Member> | undefined, me: Uuid,
                            nameOf: (id: Uuid) => string): AgentsState | null {
  if (conversation.agents_blocked === undefined) return null
  if (conversation.kind === 'group') return { kind: conversation.agents_blocked ? 'blockedByGroup' : 'allowed' }
  if (members?.[me]?.agents_blocked) return { kind: 'blockedByMe' }
  const other = Object.values(members ?? {}).find((m) => m.user_id !== me && m.agents_blocked)
  if (other) return { kind: 'blockedByOther', name: nameOf(other.user_id) }
  return { kind: conversation.agents_blocked ? 'blockedByMe' : 'allowed' }
}

/** Group admins switch the group's flag; either side of a direct conversation switches their own refusal. */
export function canSwitchAgents(conversation: Conversation, members: Record<Uuid, Member> | undefined, me: Uuid): boolean {
  return conversation.kind === 'direct' || members?.[me]?.role === 'admin'
}

/** My switch is on while I do not refuse them. */
export function agentsSwitchOn(state: AgentsState): boolean {
  return state.kind === 'allowed' || state.kind === 'blockedByOther'
}

/** `selfChat`: the conversation with myself (« Toi »), where only my own agent could read. */
export function agentsFooter(state: AgentsState, isGroup: boolean, canSwitch: boolean, other: string, selfChat = false): string | null {
  if (isGroup) {
    if (canSwitch) return "Désactivé : les agents (Claude, ChatGPT…) branchés par les membres ne voient plus cette conversation. @ia n'est pas concernée."
    return state.kind === 'allowed' ? null : 'Bloqués par un admin : les agents branchés par les membres ne voient pas cette conversation.'
  }
  if (selfChat) return state.kind === 'blockedByMe' ? 'Ton agent ne voit pas cette conversation.' : 'Désactivé : ton agent ne verra pas cette conversation.'
  switch (state.kind) {
    case 'blockedByMe': return `Ni ton agent ni celui de ${other} ne voient cette conversation.`
    case 'blockedByOther': return `${state.name} a bloqué les agents IA externes : ni ton agent ni le sien ne voient cette conversation.`
    default: return `Désactivé : ni ton agent ni celui de ${other} ne verront cette conversation.`
  }
}
