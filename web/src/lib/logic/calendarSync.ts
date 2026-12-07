// The Bijou added to a calendar follows the Bijou (#255, docs/superpowers/specs/2026-10-21-bijou-calendar-sync-design.md).
// A site cannot write in a calendar: this browser remembers which Bijoux it added with 📅 (by which way, and at
// which version of the tracked fields), and the Bijou's page offers « Mettre à jour dans mon agenda » once the Bijou
// changed, or asks to remove it once cancelled or answered « Non ». Shared cases: contract/cases/calendar_sync.json.
// The records live in localStorage (`bije.calendarAdded.<user id>`); blocked storage keeps nothing, and the page
// then shows no banner.

import type { Bijou, BijouStatus } from '../api/types'
import { calendarEvent, type CalendarEvent } from './bijou'

export type CalendarVia = 'google' | 'ics'

/** What this browser wrote last for a Bijou: the tracked fields' fingerprint, the `.ics` SEQUENCE, the way. */
export interface CalendarRecord {
  fingerprint: string
  sequence: number
  via: CalendarVia
}

/** The Bijou as the calendar rules see it. */
export interface BijouCalendarState {
  cancelled: boolean
  myStatus: BijouStatus | null | undefined
  fingerprint: string
}

export type BannerState = 'none' | 'changed' | 'remove'

export const CALENDAR_SYNC_TEXT = {
  changed: 'Ce Bijou a changé depuis que tu l’as ajouté à ton agenda',
  cancelled: 'Ce Bijou est annulé : retire-le de ton agenda',
  declined: 'Tu as répondu « Non » : retire-le de ton agenda',
  gone: 'S’il est dans ton agenda, retire-le.',
  update: 'Mettre à jour dans mon agenda',
  done: 'C’est fait',
}

/** Google cannot replace an event: the re-added one says it is the newer. */
const UPDATED_SUFFIX = ' (mis à jour)'

/** The tracked fields only (title, start, end, place, notes with the link): a banner or an answer never counts. */
export function fingerprint(e: CalendarEvent): string {
  return JSON.stringify([e.title, e.start.getTime(), e.end.getTime(), e.location, e.notes])
}

export function bijouState(b: Bijou, origin: string): BijouCalendarState {
  return { cancelled: b.cancelled_at !== null, myStatus: b.my_status, fingerprint: fingerprint(calendarEvent(b, origin)) }
}

/**
 * The banner of a Bijou's page: nothing when not added from this browser; « remove » once cancelled, answered « Non »
 * or gone; « changed » when the tracked fields moved since the last add.
 */
export function webBanner(added: Pick<CalendarRecord, 'fingerprint'> | null | undefined, bijou: BijouCalendarState | null): BannerState {
  if (!added) return 'none'
  if (!bijou || bijou.cancelled || bijou.myStatus === 'declined') return 'remove'
  return bijou.fingerprint === added.fingerprint ? 'none' : 'changed'
}

export function bannerText(state: Exclude<BannerState, 'none'>, b: Bijou | null): string {
  if (state === 'changed') return CALENDAR_SYNC_TEXT.changed
  if (!b) return CALENDAR_SYNC_TEXT.gone
  return b.cancelled_at !== null ? CALENDAR_SYNC_TEXT.cancelled : CALENDAR_SYNC_TEXT.declined
}

/** The event re-added to Google Calendar: « 💎 Les 30 ans de Rob (mis à jour) ». */
export function updatedEvent(e: CalendarEvent): CalendarEvent {
  return e.title.endsWith(UPDATED_SUFFIX) ? e : { ...e, title: e.title + UPDATED_SUFFIX }
}

// MARK: Records

const PREFIX = 'bije.calendarAdded.'

function isRecord(value: unknown): value is CalendarRecord {
  const r = value as CalendarRecord | null
  return !!r && typeof r === 'object' && typeof r.fingerprint === 'string' && Number.isInteger(r.sequence) && (r.via === 'google' || r.via === 'ics')
}

/** The Bijoux added from this browser by this account; empty when the storage is blocked or holds something else. */
export function calendarRecords(userId: string): Record<string, CalendarRecord> {
  try {
    const stored: unknown = JSON.parse(localStorage.getItem(PREFIX + userId) ?? '{}')
    if (!stored || typeof stored !== 'object' || Array.isArray(stored)) return {}
    return Object.fromEntries(Object.entries(stored).filter(([, r]) => isRecord(r))) as Record<string, CalendarRecord>
  } catch {
    return {}
  }
}

/** 📅 used (first add or update): the SEQUENCE goes up by one (1 the first time). Returns the record written. */
export function recordCalendarAdd(userId: string, bijouId: string, fingerprint: string, via: CalendarVia): CalendarRecord {
  const records = calendarRecords(userId)
  const record = { fingerprint, sequence: (records[bijouId]?.sequence ?? 0) + 1, via }
  records[bijouId] = record
  try {
    localStorage.setItem(PREFIX + userId, JSON.stringify(records))
  } catch {
    // Storage blocked or full: the event was added all the same, it just will not be followed.
  }
  return record
}

/**
 * « C'est fait » on a « remove » banner: the Bijou is out of the calendar, this browser stops following it. Returns
 * the records left.
 */
export function forgetCalendarRecord(userId: string, bijouId: string): Record<string, CalendarRecord> {
  const records = calendarRecords(userId)
  if (!(bijouId in records)) return records
  delete records[bijouId]
  try {
    localStorage.setItem(PREFIX + userId, JSON.stringify(records))
  } catch {
    // Storage blocked: nothing was kept there either.
  }
  return records
}

/** Signed out: this browser forgets the account's records. */
export function clearCalendarRecords(userId: string): void {
  try {
    localStorage.removeItem(PREFIX + userId)
  } catch {
    // Storage blocked: nothing was kept there either.
  }
}
