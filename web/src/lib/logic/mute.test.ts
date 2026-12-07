import { describe, expect, it } from 'vitest'
import { MUTE_CHOICES, MUTE_FOREVER, muteSegment, muteState, muteUntil } from './mute'

const now = new Date('2026-10-16T12:00:00Z')

// The choices of the apps' « Sourdine » (ConversationDetailsView): 8 hours, a week, always.
describe('mute', () => {
  it('offers the same choices as the apps', () => {
    expect(MUTE_CHOICES.map((c) => c.title)).toEqual(['Non', '8 heures', '1 semaine', 'Toujours'])
  })
  it('turns a choice into the date to send', () => {
    expect(muteUntil('off', now)).toBeNull()
    expect(muteUntil('hours8', now)).toBe('2026-10-16T20:00:00.000Z')
    expect(muteUntil('week', now)).toBe('2026-10-23T12:00:00.000Z')
    // The iPhone sends Date.distantFuture: year 4001.
    expect(muteUntil('always', now)).toBe(MUTE_FOREVER)
    expect(MUTE_FOREVER).toBe('4001-01-01T00:00:00.000Z')
  })
  it('lights the choice a timed mute fits in', () => {
    expect(muteSegment(null, now)).toBe('off')
    expect(muteSegment('4001-01-01T00:00:00Z', now)).toBe('always')
    expect(muteSegment('2026-10-16T19:59:00Z', now)).toBe('hours8')
    expect(muteSegment('2026-10-16T20:00:00Z', now)).toBe('hours8')
    expect(muteSegment('2026-10-17T09:00:00Z', now)).toBe('week')
    expect(muteSegment('2027-01-01T00:00:00Z', now)).toBe('week')
  })
  it('reads the member’s mute back', () => {
    expect(muteState(null, now)).toEqual({ choice: 'off', label: 'Non' })
    expect(muteState(undefined, now)).toEqual({ choice: 'off', label: 'Non' })
    expect(muteState('2026-10-16T11:00:00Z', now)).toEqual({ choice: 'off', label: 'Non' })
    expect(muteState('4001-01-01T00:00:00Z', now)).toEqual({ choice: 'always', label: 'Toujours' })
    // More than a year ahead counts as always, as on the iPhone.
    expect(muteState('2028-01-01T00:00:00Z', now).choice).toBe('always')
    expect(muteState('2026-10-16T20:00:00Z', now, 'Europe/Paris')).toEqual({ choice: 'until', label: 'Jusqu\'à 22:00' })
  })
})
