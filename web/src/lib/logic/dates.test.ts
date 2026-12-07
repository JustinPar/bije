import { describe, expect, it } from 'vitest'
import { dayLabel, formatTime, listTimestamp, mutedUntilLabel, remindLabel, reminderDue, scheduledLabel, spokenTime } from './dates'

// Ported from PresentationTests.swift (testTimesAndDays, testMutedUntilShowsTheTimeOnce).
const TZ = 'Europe/Paris'
const d = (iso: string) => new Date(iso)
const now = d('2026-09-30T12:00:00Z') // Wednesday 14:00 in Paris

describe('dates', () => {
  it('formats times and days', () => {
    expect(formatTime(d('2026-09-30T12:05:00Z'), TZ)).toBe('14:05')
    expect(formatTime(d('2026-09-30T22:05:00Z'), TZ)).toBe('00:05')
    expect(spokenTime(d('2026-09-30T12:05:00Z'), TZ)).toBe('14 h 05')
    expect(spokenTime(d('2026-09-30T07:05:00Z'), TZ)).toBe('9 h 05')
    expect(dayLabel(d('2026-09-30T06:00:00Z'), now, TZ)).toBe("Aujourd'hui")
    expect(dayLabel(d('2026-09-29T06:00:00Z'), now, TZ)).toBe('Hier')
    expect(dayLabel(d('2026-09-28T06:00:00Z'), now, TZ)).toBe('Lundi 28 septembre')
    expect(dayLabel(d('2025-12-24T06:00:00Z'), now, TZ)).toBe('Mercredi 24 décembre 2025')
    expect(listTimestamp(d('2026-09-30T08:00:00Z'), now, TZ)).toBe('10:00')
    expect(listTimestamp(d('2026-09-29T08:00:00Z'), now, TZ)).toBe('Hier')
    expect(listTimestamp(d('2026-09-26T08:00:00Z'), now, TZ)).toBe('samedi')
    expect(listTimestamp(d('2026-09-01T08:00:00Z'), now, TZ)).toBe('01/09/2026')
  })

  it('uses the calendar day of the time zone, not UTC', () => {
    // 23:30 UTC on the 29th is 01:30 on the 30th in Paris.
    expect(dayLabel(d('2026-09-29T23:30:00Z'), now, TZ)).toBe("Aujourd'hui")
    expect(listTimestamp(d('2026-09-29T21:30:00Z'), now, TZ)).toBe('Hier')
  })

  it('shows the mute end time once', () => {
    expect(mutedUntilLabel(d('2026-09-30T20:05:00Z'), now, TZ)).toBe("Jusqu'à 22:05")
    expect(mutedUntilLabel(d('2026-10-01T04:05:00Z'), now, TZ)).toBe("Jusqu'à demain, 06:05")
    expect(mutedUntilLabel(d('2026-10-07T12:00:00Z'), now, TZ)).toBe("Jusqu'au 7 octobre, 14:00")
    expect(mutedUntilLabel(d('2027-01-02T12:00:00Z'), now, TZ)).toBe("Jusqu'au 2 janvier 2027, 13:00")
  })
})

describe('remindLabel (#267)', () => {
  const now = new Date('2026-10-21T10:00:00Z')
  it('says when the message comes back, the year only when it is another one', () => {
    expect(remindLabel(new Date('2026-10-22T10:18:00Z'), now, 'Europe/Paris')).toBe('⏰ Reviendra le 22 octobre à 12 h 18')
    expect(remindLabel(new Date('2026-11-02T08:05:00Z'), now, 'Europe/Paris')).toBe('⏰ Reviendra le 2 novembre à 9 h 05')
    expect(remindLabel(new Date('2027-10-21T12:30:00Z'), now, 'Europe/Paris')).toBe('⏰ Reviendra le 21 octobre 2027 à 14 h 30')
  })
})

describe('reminders (#285)', () => {
  const now = new Date('2026-10-23T10:00:00Z')
  it('confirms a reminder and lists it', () => {
    expect(scheduledLabel(new Date('2026-10-26T07:00:00Z'), now, 'Europe/Paris')).toBe('⏰ Rappel programmé pour le 26 octobre à 8 h 00')
    expect(scheduledLabel(new Date('2027-01-04T07:00:00Z'), now, 'Europe/Paris')).toBe('⏰ Rappel programmé pour le 4 janvier 2027 à 8 h 00')
    expect(reminderDue(new Date('2026-10-23T16:30:00Z'), now, 'Europe/Paris')).toBe('le 23 octobre à 18 h 30')
  })
})
