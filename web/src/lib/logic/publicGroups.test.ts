import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { PublicConversation } from '../api/types'
import { activityBars, activityText, detailsText, joinError, lastMessageText, memberCountText, showsActivity } from './publicGroups'

// Shared with the server and the other clients: contract/cases/public_groups.json (`messages_per_month` is the server's).
const cases: {
  activity_text: { name: string; messages_per_month: number; last_message_at: string | null; text: string }[]
  last_message_text: { name: string; now: string; time_zone: string; last_message_at: string; text: string }[]
  bars: { name: string; activity: number[]; heights: number[] }[]
} = JSON.parse(readFileSync(new URL('../../../../contract/cases/public_groups.json', import.meta.url), 'utf8'))

describe('memberCountText', () => {
  it('is singular for 0 and 1, plural above', () => {
    expect(memberCountText(0)).toBe('0 membre')
    expect(memberCountText(1)).toBe('1 membre')
    expect(memberCountText(2)).toBe('2 membres')
    expect(memberCountText(1234)).toBe(`${(1234).toLocaleString('fr-FR')} membres`)
  })
})

describe('joinError', () => {
  it('maps errors to French messages', () => {
    expect(joinError(new ApiError(0, 'network', 'x'))).toBe('Impossible de rejoindre le groupe. Vérifie ta connexion internet.')
    expect(joinError(new ApiError(404, 'not_found', 'x'))).toBe('Ce groupe n’est plus public.')
    expect(joinError(new ApiError(500, 'internal', 'x'))).toBe('Impossible de rejoindre le groupe. Réessaie.')
    expect(joinError(new Error('boom'))).toBe('Impossible de rejoindre le groupe. Réessaie.')
  })
})

describe('a public group\'s activity (shared cases)', () => {
  it('activity text', () => {
    expect(cases.activity_text.length).toBeGreaterThan(0)
    for (const c of cases.activity_text) {
      expect(activityText(c.messages_per_month, c.last_message_at === null ? null : new Date(c.last_message_at)), c.name).toBe(c.text)
    }
  })

  it('last message text, by calendar day in the time zone', () => {
    expect(cases.last_message_text.length).toBeGreaterThan(0)
    for (const c of cases.last_message_text) {
      expect(lastMessageText(new Date(c.last_message_at), new Date(c.now), c.time_zone), c.name).toBe(c.text)
    }
  })

  it('bars', () => {
    expect(cases.bars.length).toBeGreaterThan(0)
    for (const c of cases.bars) {
      const heights = activityBars(c.activity)
      expect(heights, c.name).toHaveLength(c.heights.length)
      heights.forEach((h, i) => expect(Math.abs(h - c.heights[i]), `${c.name} #${i}`).toBeLessThan(1e-9))
    }
    expect(activityBars([])).toEqual([])
  })
})

describe('a public group\'s lines', () => {
  const group: PublicConversation = { id: 'p', title: 'Voisins', avatar_media_id: null, description: null, member_count: 12, is_member: false }
  const now = new Date('2026-10-20T10:00:00Z')

  it('the count, then the last message when the server sends the activity', () => {
    const active = { ...group, is_new: true, last_message_at: '2026-10-19T12:00:00Z', messages_per_month: 30, activity: [0, 1, 2, 3, 4, 5, 6, 7] }
    expect(detailsText(active, now, 'Europe/Paris')).toBe('12 membres · dernier message hier')
    expect(showsActivity(active)).toBe(true)
    // No message yet: the count alone, the activity line says so.
    const silent = { ...active, last_message_at: null, messages_per_month: 0, activity: [0, 0, 0, 0, 0, 0, 0, 0] }
    expect(detailsText(silent, now, 'Europe/Paris')).toBe('12 membres')
    expect(showsActivity(silent)).toBe(true)
  })

  it('an older server: the count alone, no activity', () => {
    expect(detailsText(group, now, 'Europe/Paris')).toBe('12 membres')
    expect(showsActivity(group)).toBe(false)
  })
})
