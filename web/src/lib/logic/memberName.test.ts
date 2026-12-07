import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { cleanNickname, memberName, memberNameIn, nicknameError, nicknameProblem } from './memberName'
import { ApiError } from '../api/client'
import { emptyData } from '../sync/data'
import type { Conversation, Member } from '../api/types'

// Shared with the server and the other clients: contract/cases/nicknames.json.
const cases: {
  display: { name: string; display_name: string; nickname: string | null; title: string | null; primary: string; real: string | null; text: string; member_subtitle: string | null }[]
} = JSON.parse(readFileSync(new URL('../../../../contract/cases/nicknames.json', import.meta.url), 'utf8'))

describe('memberName', () => {
  for (const c of cases.display) {
    it(c.name, () => {
      const name = memberName(c.display_name, c.nickname, c.title)
      expect(name.primary).toBe(c.primary)
      expect(name.real).toBe(c.real)
      expect(name.title).toBe(c.title)
      expect(name.text).toBe(c.text)
      expect(name.memberSubtitle).toBe(c.member_subtitle)
    })
  }
})

describe('memberNameIn', () => {
  const data = emptyData()
  data.users.rob = { id: 'rob', display_name: 'Rob' } as never
  data.users.ana = { id: 'ana', display_name: 'Ana' } as never
  data.conversations.g = { id: 'g', kind: 'group' } as Conversation
  data.conversations.d = { id: 'd', kind: 'direct' } as Conversation
  data.members.g = { rob: { user_id: 'rob', nickname: 'Le Baron', title: 'Mec incroyable' } as Member }
  data.members.d = { rob: { user_id: 'rob', nickname: 'Le Baron', title: null } as Member }

  it('a current member of a group shows the nickname', () => {
    expect(memberNameIn(data, 'g', 'rob').text).toBe('Le Baron @Rob')
  })

  it('a member who left keeps the real name alone', () => {
    expect(memberNameIn(data, 'g', 'ana').text).toBe('Ana')
  })

  it('a direct conversation has no nickname', () => {
    expect(memberNameIn(data, 'd', 'rob').text).toBe('Rob')
  })

  it('an older server (fields absent) shows the real name', () => {
    data.members.g.ana = { user_id: 'ana' } as Member
    expect(memberNameIn(data, 'g', 'ana')).toMatchObject({ text: 'Ana', title: null, memberSubtitle: null })
  })

  it('an unknown user gets the fallback', () => {
    expect(memberNameIn(data, 'g', 'zoe').text).toBe('Quelqu’un')
  })
})

describe('editing', () => {
  it('cleans the fields as the server stores them', () => {
    expect(cleanNickname('Rob', '  Le Baron ', ' ')).toEqual({ nickname: 'Le Baron', title: null })
    expect(cleanNickname('Rob', 'ROB', 'Mec incroyable')).toEqual({ nickname: null, title: 'Mec incroyable' })
  })

  it('refuses an @ before sending', () => {
    expect(nicknameProblem('Le @Baron')).toBe('Pas de « @ » dans un surnom.')
    expect(nicknameProblem('Le Baron')).toBeNull()
  })

  it('says a nickname is taken, the usual message otherwise', () => {
    expect(nicknameError(new ApiError(400, 'bad_request', 'nickname already taken'))).toBe('Ce surnom est déjà pris dans ce groupe.')
    expect(nicknameError(new ApiError(0, 'network', 'network unreachable'))).toBe('Enregistrement impossible. Vérifie ta connexion internet.')
    expect(nicknameError(new ApiError(400, 'bad_request', 'nickname too long'))).toBe('Enregistrement impossible. Réessaie.')
  })
})
