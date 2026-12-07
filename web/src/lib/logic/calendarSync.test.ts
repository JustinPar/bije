// @vitest-environment jsdom
import { afterEach, describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import type { Bijou } from '../api/types'
import { calendarEvent, googleTemplateUrl, ics, uid } from './bijou'
import {
  CALENDAR_SYNC_TEXT, bannerText, bijouState, calendarRecords, clearCalendarRecords, fingerprint, forgetCalendarRecord, recordCalendarAdd,
  updatedEvent, webBanner, type BannerState,
} from './calendarSync'

const contract = join(dirname(fileURLToPath(import.meta.url)), '../../../../contract')
// contract/cases/calendar_sync.json: shared with the other clients (#255).
type State = { cancelled: boolean; my_status: Bijou['my_status']; fingerprint: string } | null
const cases: { web_banner: { name: string; added: { fingerprint: string } | null; bijou: State; banner: BannerState }[] } =
  JSON.parse(readFileSync(join(contract, 'cases/calendar_sync.json'), 'utf8'))

const fixture: Bijou = JSON.parse(readFileSync(join(contract, 'fixtures/bijou.json'), 'utf8'))
const bijou = (changes: Partial<Bijou> = {}): Bijou => ({ ...fixture, starts_at: '2026-11-14T18:00:00Z', ends_at: null, ...changes })
const origin = 'https://bije.pariente.org'
const ME = 'u1'

afterEach(() => localStorage.clear())

describe('web banner (shared cases)', () => {
  for (const c of cases.web_banner) {
    it(c.name, () => {
      const state = c.bijou && { cancelled: c.bijou.cancelled, myStatus: c.bijou.my_status, fingerprint: c.bijou.fingerprint }
      expect(webBanner(c.added, state)).toBe(c.banner)
    })
  }
})

describe('fingerprint', () => {
  it('follows the tracked fields only', () => {
    const base = fingerprint(calendarEvent(bijou(), origin))
    expect(fingerprint(calendarEvent(bijou(), origin))).toBe(base)
    for (const change of [{ title: 'Autre' }, { starts_at: '2026-11-14T19:00:00Z' }, { ends_at: '2026-11-15T01:00:00Z' }, { location: 'Ailleurs' }, { description: 'Autre chose' }]) {
      expect(fingerprint(calendarEvent(bijou(change), origin))).not.toBe(base)
    }
    // An end equal to the default (start + 2 h) is the same event.
    expect(fingerprint(calendarEvent(bijou({ ends_at: '2026-11-14T20:00:00Z' }), origin))).toBe(base)
    expect(fingerprint(calendarEvent(bijou({ banner: { kind: 'emoji', emoji: '🎉', color: '#000000' } } as unknown as Partial<Bijou>), origin))).toBe(base)
    expect(fingerprint(calendarEvent(bijou({ my_status: 'maybe', sequence: 9 } as Partial<Bijou>), origin))).toBe(base)
  })

  it('the state of a Bijou', () => {
    const b = bijou({ my_status: 'declined', cancelled_at: '2026-10-21T10:00:00Z' })
    expect(bijouState(b, origin)).toEqual({ cancelled: true, myStatus: 'declined', fingerprint: fingerprint(calendarEvent(b, origin)) })
  })
})

describe('records', () => {
  it('first add: sequence 1, then +1 on each add, the way kept', () => {
    expect(calendarRecords(ME)).toEqual({})
    expect(recordCalendarAdd(ME, 'b1', 'f1', 'ics')).toEqual({ fingerprint: 'f1', sequence: 1, via: 'ics' })
    expect(recordCalendarAdd(ME, 'b1', 'f2', 'google')).toEqual({ fingerprint: 'f2', sequence: 2, via: 'google' })
    recordCalendarAdd(ME, 'b2', 'g', 'google')
    expect(calendarRecords(ME)).toEqual({ b1: { fingerprint: 'f2', sequence: 2, via: 'google' }, b2: { fingerprint: 'g', sequence: 1, via: 'google' } })
    expect(calendarRecords('someone else')).toEqual({})
  })

  it('« C’est fait » forgets one Bijou, the others stay', () => {
    recordCalendarAdd(ME, 'b1', 'f1', 'ics')
    recordCalendarAdd(ME, 'b2', 'f2', 'google')
    expect(forgetCalendarRecord(ME, 'b1')).toEqual({ b2: { fingerprint: 'f2', sequence: 1, via: 'google' } })
    expect(calendarRecords(ME)).toEqual({ b2: { fingerprint: 'f2', sequence: 1, via: 'google' } })
    expect(forgetCalendarRecord(ME, 'unknown')).toEqual({ b2: { fingerprint: 'f2', sequence: 1, via: 'google' } })
  })

  it('bad stored values are skipped; signing out forgets them', () => {
    localStorage.setItem(`bije.calendarAdded.${ME}`, JSON.stringify({ b1: { fingerprint: 'f', sequence: 3, via: 'ics' }, b2: { fingerprint: 1 }, b3: null }))
    expect(calendarRecords(ME)).toEqual({ b1: { fingerprint: 'f', sequence: 3, via: 'ics' } })
    localStorage.setItem(`bije.calendarAdded.${ME}`, 'not json')
    expect(calendarRecords(ME)).toEqual({})
    recordCalendarAdd(ME, 'b1', 'f', 'ics')
    clearCalendarRecords(ME)
    expect(calendarRecords(ME)).toEqual({})
  })

  it('blocked storage: nothing kept, nothing thrown', () => {
    const original = Object.getOwnPropertyDescriptor(globalThis, 'localStorage')!
    Object.defineProperty(globalThis, 'localStorage', { configurable: true, get: () => { throw new Error('blocked') } })
    try {
      expect(calendarRecords(ME)).toEqual({})
      expect(recordCalendarAdd(ME, 'b1', 'f', 'ics')).toEqual({ fingerprint: 'f', sequence: 1, via: 'ics' })
      expect(() => clearCalendarRecords(ME)).not.toThrow()
      expect(forgetCalendarRecord(ME, 'b1')).toEqual({})
    } finally {
      Object.defineProperty(globalThis, 'localStorage', original)
    }
  })
})

describe('re-adding', () => {
  it('the .ics carries the SEQUENCE; Google gets « (mis à jour) » in the title, once', () => {
    const e = calendarEvent(bijou(), origin)
    expect(ics(e, uid('b1', origin), new Date('2026-10-20T10:00:00Z'), 3)).toContain('DTSTAMP:20261020T100000Z\r\nSEQUENCE:3\r\n')
    expect(ics(e, uid('b1', origin))).not.toContain('SEQUENCE')
    const updated = updatedEvent(e)
    expect(updated.title).toBe('💎 Les 30 ans de Rob (mis à jour)')
    expect(updatedEvent(updated).title).toBe('💎 Les 30 ans de Rob (mis à jour)')
    expect(googleTemplateUrl(updated)).toContain('text=%F0%9F%92%8E%20Les%2030%20ans%20de%20Rob%20%28mis%20%C3%A0%20jour%29')
  })

  it('texts', () => {
    expect(bannerText('changed', bijou())).toBe('Ce Bijou a changé depuis que tu l’as ajouté à ton agenda')
    expect(bannerText('remove', bijou({ cancelled_at: '2026-10-21T10:00:00Z', my_status: 'declined' }))).toBe('Ce Bijou est annulé : retire-le de ton agenda')
    expect(bannerText('remove', bijou({ my_status: 'declined' }))).toBe('Tu as répondu « Non » : retire-le de ton agenda')
    expect(CALENDAR_SYNC_TEXT.update).toBe('Mettre à jour dans mon agenda')
    expect(CALENDAR_SYNC_TEXT.done).toBe('C’est fait')
  })
})
