// « Nom dans cette conversation » (#261, spec docs/superpowers/specs/2026-10-21-nickname-title-design.md,
// cases in contract/cases/nicknames.json): a member's nickname, then `@real name`; the real name alone without one.

import type { Data } from '../sync/data'
import type { Uuid } from '../api/types'
import { ApiError } from '../api/client'
import { groupActionError } from './newConversation'

/** Longest nickname and title, in characters (code points), as the server checks them. */
export const MAX_NICKNAME = 32
export const MAX_MEMBER_TITLE = 30

export interface MemberName {
  /** The nickname, or the real name. */
  primary: string
  /** `@real name` when a nickname is shown before it. */
  real: string | null
  title: string | null
  /** `Le Baron @Rob`, or `Rob`. */
  text: string
  /** Under a name in the members' list: `@Rob · Mec incroyable`, each part only when it exists. */
  memberSubtitle: string | null
}

export function memberName(displayName: string, nickname: string | null, title: string | null): MemberName {
  const nick = nickname?.trim() ? nickname : null
  const label = title?.trim() ? title : null
  const real = nick ? `@${displayName}` : null
  const subtitle = [real, label].filter((part): part is string => part !== null).join(' · ')
  return {
    primary: nick ?? displayName,
    real,
    title: label,
    text: real ? `${nick} ${real}` : displayName,
    memberSubtitle: subtitle === '' ? null : subtitle,
  }
}

/**
 * The name of `userId` in this conversation: nickname and title only for a current member of a group (a member
 * who left shows the real name alone, as everywhere outside a group). `fallback` when the user is unknown.
 */
export function memberNameIn(data: Data, conversationId: Uuid, userId: Uuid, fallback = 'Quelqu’un'): MemberName {
  const user = data.users[userId]
  const member = data.conversations[conversationId]?.kind === 'group' ? data.members[conversationId]?.[userId] : undefined
  return memberName(user?.display_name ?? fallback, member?.nickname ?? null, member?.title ?? null)
}

/** The fields as the server stores them: trimmed, empty is none, a nickname equal to my own name (any case) is none. */
export function cleanNickname(myName: string, nickname: string | null, title: string | null): { nickname: string | null; title: string | null } {
  const nick = nickname?.trim() || null
  return {
    nickname: nick && nick.toLocaleLowerCase('fr') !== myName.toLocaleLowerCase('fr') ? nick : null,
    title: title?.trim() || null,
  }
}

/** Checked before sending; the server says the rest (a name taken, a reserved one). */
export function nicknameProblem(nickname: string): string | null {
  return nickname.includes('@') ? 'Pas de « @ » dans un surnom.' : null
}

/** What the sheet says when the server refuses. */
export function nicknameError(e: unknown): string {
  if (e instanceof ApiError && e.code === 'bad_request' && e.message.includes('nickname already taken')) {
    return 'Ce surnom est déjà pris dans ce groupe.'
  }
  return groupActionError(e, 'save')
}
