import { describe, expect, it } from 'vitest'
import type { Conversation, Member } from '../api/types'
import { agentsFooter, agentsState, agentsSwitchOn, canSwitchAgents } from './agents'

const conversation = (kind: 'group' | 'direct', agents_blocked?: boolean): Conversation => ({
  id: 'c', kind, title: kind === 'group' ? 'G' : null, avatar_media_id: null, last_seq: 0, created_at: '2026-10-20T10:00:00Z',
  ...(agents_blocked === undefined ? {} : { agents_blocked }),
})
const member = (user_id: string, role: 'admin' | 'member' = 'admin', agents_blocked = false): Member => ({
  conversation_id: 'c', user_id, role, joined_at: '2026-10-20T10:00:00Z', last_read_seq: 0, muted_until: null, agents_blocked,
})
const members = (...list: Member[]) => Object.fromEntries(list.map((m) => [m.user_id, m]))
const name = (id: string) => (id === 'lea' ? 'Léa' : '?')

describe('external agents switch', () => {
  it('shows nothing with an older server', () => {
    expect(agentsState(conversation('group'), members(member('me')), 'me', name)).toBeNull()
  })

  it('reads a group flag', () => {
    expect(agentsState(conversation('group', false), members(member('me')), 'me', name)).toEqual({ kind: 'allowed' })
    expect(agentsState(conversation('group', true), members(member('me')), 'me', name)).toEqual({ kind: 'blockedByGroup' })
  })

  it('reads the refusals of a direct conversation', () => {
    const direct = (mine: boolean, theirs: boolean) =>
      agentsState(conversation('direct', mine || theirs), members(member('me', 'member', mine), member('lea', 'member', theirs)), 'me', name)
    expect(direct(false, false)).toEqual({ kind: 'allowed' })
    expect(direct(true, false)).toEqual({ kind: 'blockedByMe' })
    expect(direct(true, true)).toEqual({ kind: 'blockedByMe' })
    expect(direct(false, true)).toEqual({ kind: 'blockedByOther', name: 'Léa' })
  })

  it('lets group admins and either side of a direct conversation switch it', () => {
    expect(canSwitchAgents(conversation('group', false), members(member('me')), 'me')).toBe(true)
    expect(canSwitchAgents(conversation('group', false), members(member('me', 'member')), 'me')).toBe(false)
    expect(canSwitchAgents(conversation('direct', false), members(member('me', 'member')), 'me')).toBe(true)
  })

  it('keeps my switch on while only the other side refuses', () => {
    expect(agentsSwitchOn({ kind: 'allowed' })).toBe(true)
    expect(agentsSwitchOn({ kind: 'blockedByOther', name: 'Léa' })).toBe(true)
    expect(agentsSwitchOn({ kind: 'blockedByMe' })).toBe(false)
    expect(agentsSwitchOn({ kind: 'blockedByGroup' })).toBe(false)
  })

  it('explains each state', () => {
    expect(agentsFooter({ kind: 'allowed' }, true, true, 'G')).toBe(
      "Désactivé : les agents (Claude, ChatGPT…) branchés par les membres ne voient plus cette conversation. @ia n'est pas concernée.")
    expect(agentsFooter({ kind: 'allowed' }, true, false, 'G')).toBeNull()
    expect(agentsFooter({ kind: 'blockedByGroup' }, true, false, 'G')).toBe(
      'Bloqués par un admin : les agents branchés par les membres ne voient pas cette conversation.')
    expect(agentsFooter({ kind: 'allowed' }, false, true, 'Léa')).toBe('Désactivé : ni ton agent ni celui de Léa ne verront cette conversation.')
    expect(agentsFooter({ kind: 'blockedByMe' }, false, true, 'Léa')).toBe('Ni ton agent ni celui de Léa ne voient cette conversation.')
    expect(agentsFooter({ kind: 'blockedByOther', name: 'Léa' }, false, true, 'Léa')).toBe(
      'Léa a bloqué les agents IA externes : ni ton agent ni le sien ne voient cette conversation.')
  })
  it('speaks of my agent only in the conversation with myself (« Toi »)', () => {
    expect(agentsFooter({ kind: 'allowed' }, false, true, 'Toi', true)).toBe('Désactivé : ton agent ne verra pas cette conversation.')
    expect(agentsFooter({ kind: 'blockedByMe' }, false, true, 'Toi', true)).toBe('Ton agent ne voit pas cette conversation.')
  })
})
