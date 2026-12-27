import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { INVITE_CHOICES, INVITE_TEXT, inviteError, inviteLine, withInvite, withoutInvite } from './invites'
import type { Invite } from '../api/types'

const invite = (code: string, uses_left = 1, expires_at = '2027-01-03T09:15:00Z'): Invite => ({
  code, link: `https://bije.example.org/invite/${code}`, uses_left, expires_at, created_at: '2026-12-27T09:15:00Z',
})

describe('« Inviter quelqu’un »', () => {
  it('offers one person (1 sign-up) or several (10)', () => {
    expect(INVITE_CHOICES).toEqual([
      { label: 'Une personne', uses: 1 },
      { label: 'Plusieurs personnes', uses: 10 },
    ])
  })

  it('a line tells the sign-ups left and the last day, in the singular or the plural', () => {
    const now = new Date('2027-01-01T10:00:00Z')
    expect(inviteLine(invite('a', 1), now, 'Europe/Paris')).toBe("1 inscription restante · jusqu'au 3 janvier")
    expect(inviteLine(invite('a', 10), now, 'Europe/Paris')).toBe("10 inscriptions restantes · jusqu'au 3 janvier")
    // The day is the local one: 23:30 UTC is already the next day in Paris.
    expect(inviteLine(invite('a', 2, '2027-01-14T23:30:00Z'), now, 'Europe/Paris')).toBe("2 inscriptions restantes · jusqu'au 15 janvier")
  })

  it('the year comes when it is not the current one, in the local time zone', () => {
    expect(inviteLine(invite('a', 1), new Date('2026-12-27T09:15:00Z'), 'Europe/Paris')).toBe("1 inscription restante · jusqu'au 3 janvier 2027")
    // 23:30 UTC on 31 December is already 2027 in Paris: same year as the 3rd of January.
    expect(inviteLine(invite('a', 1), new Date('2026-12-31T23:30:00Z'), 'Europe/Paris')).toBe("1 inscription restante · jusqu'au 3 janvier")
  })

  it('a new invitation goes first, a withdrawn one goes away', () => {
    const list = [invite('b'), invite('c')]
    expect(withInvite(list, invite('a')).map((i) => i.code)).toEqual(['a', 'b', 'c'])
    expect(withInvite(list, invite('c')).map((i) => i.code)).toEqual(['c', 'b'])
    expect(withoutInvite(list, 'b').map((i) => i.code)).toEqual(['c'])
  })

  it('says the 20-invitation limit, an older server, and anything else', () => {
    expect(inviteError(new ApiError(400, 'bad_request', 'too many active invitations (at most 20)')))
      .toBe('Tu as déjà 20 invitations en cours. Retires-en une.')
    expect(inviteError(new ApiError(404, 'not_found', 'Not Found'))).toBe('Ton serveur ne propose pas encore les invitations.')
    expect(inviteError(new ApiError(0, 'network', 'network unreachable'))).toBe(INVITE_TEXT.failed)
    expect(inviteError(new Error('boom'))).toBe(INVITE_TEXT.failed)
  })
})
