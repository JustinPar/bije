// Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md): the rules and texts every client shares
// (contract/cases/bijoux.json, port of BijeKit's BijouRules), the rights, the badge and the calendar exports.
// Days and months are written here in French; every day computation is made in the zone given (the browser's
// by default), from the parts `Intl.DateTimeFormat` reads, so a summer-time change never moves a day.

import { ApiError } from '../api/client'
import type { Bijou, BijouCounts, BijouEdit, BijouResponse, BijouStatus, Visibility } from '../api/types'

export const MAX_TITLE = 80
export const MAX_LOCATION = 200
export const MAX_DESCRIPTION = 2000
/** How far ahead a Bijou may start (the server's 730 days) and how long it may last. */
const MAX_AHEAD_MS = 730 * 86_400_000
const MAX_LENGTH_MS = 7 * 86_400_000
/** A Bijou without an end is over this long after its start. */
const PAST_AFTER_MS = 6 * 3_600_000
/** The calendar event of a Bijou without an end lasts this long. */
const DEFAULT_LENGTH_MS = 2 * 3_600_000

type When = Date | string
const at = (when: When): Date => (typeof when === 'string' ? new Date(when) : when)

// MARK: Form

export type FormError =
  | 'title_empty' | 'title_too_long' | 'start_missing' | 'start_past' | 'start_too_far'
  | 'end_before_start' | 'end_too_far' | 'location_too_long' | 'description_too_long'

const MESSAGES: Record<FormError, string> = {
  title_empty: 'Donne un nom au Bijou.',
  title_too_long: `${MAX_TITLE} caractères au plus.`,
  start_missing: 'Choisis le début.',
  start_past: 'Le début est déjà passé.',
  start_too_far: 'Le début doit être dans les 2 ans.',
  end_before_start: 'La fin doit être après le début.',
  end_too_far: 'Un Bijou dure 7 jours au plus.',
  location_too_long: `${MAX_LOCATION} caractères au plus.`,
  description_too_long: `${MAX_DESCRIPTION} caractères au plus.`,
}

export function formErrorMessage(error: FormError): string {
  return MESSAGES[error]
}

export interface BijouInput {
  title: string
  startsAt: Date | null
  endsAt: Date | null
  location: string
  description: string
  /** An edit: a start left as it was is not blamed for having passed since. */
  originalStartsAt?: Date | null
}

/** Trimmed, in code points, like the server. */
const length = (text: string) => [...text.trim()].length

/**
 * The errors of a form, in the order title, start, end, location, description; empty when it can be sent.
 */
export function validateBijou(input: BijouInput, now: Date = new Date()): FormError[] {
  const errors: FormError[] = []
  const title = length(input.title)
  if (title === 0) errors.push('title_empty')
  else if (title > MAX_TITLE) errors.push('title_too_long')
  const start = input.startsAt
  if (start) {
    if (start.getTime() !== input.originalStartsAt?.getTime()) {
      if (start < now) errors.push('start_past')
      else if (start.getTime() > now.getTime() + MAX_AHEAD_MS) errors.push('start_too_far')
    }
    const end = input.endsAt
    if (end) {
      if (end <= start) errors.push('end_before_start')
      else if (end.getTime() - start.getTime() > MAX_LENGTH_MS) errors.push('end_too_far')
    }
  } else {
    errors.push('start_missing')
  }
  if (length(input.location) > MAX_LOCATION) errors.push('location_too_long')
  if (length(input.description) > MAX_DESCRIPTION) errors.push('description_too_long')
  return errors
}

// MARK: Dates

const WEEKDAYS = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi']
const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre']
const PILL_DAYS = ['DIM', 'LUN', 'MAR', 'MER', 'JEU', 'VEN', 'SAM']

const capitalized = (text: string) => text.charAt(0).toUpperCase() + text.slice(1)

interface Parts {
  year: number
  /** 1 to 12. */
  month: number
  day: number
  /** 0 for Sunday. */
  weekday: number
  hour: number
  minute: number
}

const formatters = new Map<string, Intl.DateTimeFormat>()

/** The wall clock of `date` in `zone` (the browser's when absent). */
function partsOf(date: Date, zone?: string): Parts {
  const key = zone ?? ''
  let format = formatters.get(key)
  if (!format) {
    format = new Intl.DateTimeFormat('en-US', {
      timeZone: zone, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric',
    })
    formatters.set(key, format)
  }
  const get = (type: string) => Number(format.formatToParts(date).find((p) => p.type === type)?.value ?? 0)
  const year = get('year')
  const month = get('month')
  const day = get('day')
  return { year, month, day, weekday: new Date(Date.UTC(year, month - 1, day)).getUTCDay(), hour: get('hour') % 24, minute: get('minute') }
}

/** Calendar days from `now`'s date to `date`'s, in the zone. */
function dayDistance(date: Parts, now: Parts): number {
  return Math.round((Date.UTC(date.year, date.month - 1, date.day) - Date.UTC(now.year, now.month - 1, now.day)) / 86_400_000)
}

/** « 21 h », « 21 h 30 », « 9 h 05 ». */
function hour(p: Parts): string {
  return p.minute === 0 ? `${p.hour} h` : `${p.hour} h ${String(p.minute).padStart(2, '0')}`
}

/** « samedi 24 octobre » (« 1er » for the first), the year when it is not `now`'s. */
function day(p: Parts, now: Parts): string {
  const text = `${WEEKDAYS[p.weekday]} ${p.day === 1 ? '1er' : p.day} ${MONTHS[p.month - 1]}`
  return p.year === now.year ? text : `${text} ${p.year}`
}

/**
 * List and card line: « Aujourd'hui, 21 h 30 », « Demain, 9 h », « Hier, 18 h », « Samedi, 21 h » (within 6 days),
 * « Samedi 8 novembre, 21 h » (+ year when it is another one).
 */
export function whenLine(start: When, now: Date = new Date(), zone?: string): string {
  const s = partsOf(at(start), zone)
  const n = partsOf(now, zone)
  const distance = dayDistance(s, n)
  let when: string
  if (distance === 0) when = "Aujourd'hui"
  else if (distance === 1) when = 'Demain'
  else if (distance === -1) when = 'Hier'
  else if (Math.abs(distance) <= 6) when = capitalized(WEEKDAYS[s.weekday])
  else when = capitalized(day(s, n))
  return `${when}, ${hour(s)}`
}

/** The list row: the line, then « · 8 participent » when someone goes. */
export function rowLabel(start: When, going: number, now: Date = new Date(), zone?: string): string {
  const line = whenLine(start, now, zone)
  return going > 0 ? `${line} · ${goingLabel(going)}` : line
}

/**
 * Detail page: « Samedi 24 octobre, 21 h – 2 h » (end less than 24 h after the start), or
 * « Samedi 24 octobre, 21 h – lundi 26 octobre, 14 h ».
 */
export function dateLine(start: When, end: When | null, now: Date = new Date(), zone?: string): string {
  const s = partsOf(at(start), zone)
  const n = partsOf(now, zone)
  const first = `${capitalized(day(s, n))}, ${hour(s)}`
  if (!end || at(end) <= at(start)) return first
  const e = partsOf(at(end), zone)
  if (at(end).getTime() - at(start).getTime() < 86_400_000) return `${first} – ${hour(e)}`
  return `${first} – ${day(e, n)}, ${hour(e)}`
}

/** The day pill: « SAM » and « 24 ». */
export function pill(start: When, zone?: string): { weekday: string; day: string } {
  const s = partsOf(at(start), zone)
  return { weekday: PILL_DAYS[s.weekday], day: String(s.day) }
}

/** Heading of an upcoming Bijou: « Aujourd'hui » (started earlier too), « Cette semaine » (up to Sunday), then the month. */
export function section(start: When, now: Date = new Date(), zone?: string): string {
  const s = partsOf(at(start), zone)
  const n = partsOf(now, zone)
  const distance = dayDistance(s, n)
  if (distance <= 0) return "Aujourd'hui"
  // Weeks start on Monday: days left before next Monday.
  const isoWeekday = n.weekday === 0 ? 7 : n.weekday
  if (distance < 8 - isoWeekday) return 'Cette semaine'
  const name = capitalized(MONTHS[s.month - 1])
  return s.year === n.year ? name : `${name} ${s.year}`
}

export interface ListSection {
  title: string
  bijoux: Bijou[]
}

/** Upcoming Bijoux under their headings, in the order given (soonest first). */
export function listSections(upcoming: Bijou[], now: Date = new Date(), zone?: string): ListSection[] {
  const sections: ListSection[] = []
  for (const bijou of upcoming) {
    const title = section(bijou.starts_at, now, zone)
    const last = sections[sections.length - 1]
    if (last?.title === title) last.bijoux.push(bijou)
    else sections.push({ title, bijoux: [bijou] })
  }
  return sections
}

/** Over: the end has passed, or 6 hours after the start when there is no end. */
export function isPast(start: When, end: When | null, now: Date = new Date()): boolean {
  const over = end ? at(end).getTime() : at(start).getTime() + PAST_AFTER_MS
  return now.getTime() >= over
}

export const isOver = (b: Bijou, now: Date = new Date()) => isPast(b.starts_at, b.ends_at, now)

/** The two lists of the tab: upcoming soonest first, past latest start first (ties by id, like the server). */
export function upcomingOf(bijoux: Bijou[], now: Date = new Date()): Bijou[] {
  return bijoux.filter((b) => !isOver(b, now)).sort((a, b) => byStart(a, b))
}

export function pastOf(bijoux: Bijou[], now: Date = new Date()): Bijou[] {
  return bijoux.filter((b) => isOver(b, now)).sort((a, b) => byStart(b, a))
}

function byStart(a: Bijou, b: Bijou): number {
  return at(a.starts_at).getTime() - at(b.starts_at).getTime() || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
}

// MARK: Labels

/** « Aucun participant », « 1 participe », « 8 participent ». */
export function goingLabel(count: number): string {
  if (count === 0) return 'Aucun participant'
  return count === 1 ? '1 participe' : `${count} participent`
}

export type NamesVerb = 'participate' | 'isKeen'

/**
 * « Justin participe », « Justin et Gabou participent », « Justin, Gabou et 6 autres sont chauds ». `list` holds the
 * first names, `total` the number of people.
 */
export function names(list: string[], total: number, verb: NamesVerb): string {
  const count = Math.max(total, list.length)
  if (count === 0) return ''
  const others = count - list.length
  let subject: string
  if (list.length === 0) subject = `${count} personne${count === 1 ? '' : 's'}`
  else {
    const tail = others > 0 ? `${others} autre${others === 1 ? '' : 's'}` : list[list.length - 1]
    const head = others > 0 ? list : list.slice(0, -1)
    subject = head.length === 0 ? tail : `${head.join(', ')} et ${tail}`
  }
  const plural = count > 1
  if (verb === 'participate') return `${subject} ${plural ? 'participent' : 'participe'}`
  return `${subject} ${plural ? 'sont chauds' : 'est chaud'}`
}

/**
 * The names line of the card, the page and the suggestion: every name up to three people, past three the first two
 * and « N autres » (« Justin, Gabou et 6 autres participent »). `shown`: the first names (up to three).
 */
export function namesLine(shown: string[], total: number, verb: NamesVerb): string {
  return names(Math.max(total, shown.length) > 3 ? shown.slice(0, 2) : shown, total, verb)
}

/**
 * The list tag: « Annulé », « ✓ J'y vais », « Peut-être », « Non » (#245), « À répondre » (not once over), else null.
 */
export function tag(myStatus: BijouStatus | null | undefined, cancelled: boolean, past: boolean): string | null {
  if (cancelled) return 'Annulé'
  switch (myStatus) {
    case 'going': return "✓ J'y vais"
    case 'maybe': return 'Peut-être'
    case 'declined': return 'Non'
    case 'invited': return past ? null : 'À répondre'
    default: return null
  }
}

/** The colour of a list tag: pink for « À répondre », green for « ✓ J'y vais », grey otherwise. */
export type TagTone = 'invite' | 'going' | 'neutral'

export function tagTone(myStatus: BijouStatus | null | undefined, cancelled: boolean): TagTone {
  if (cancelled) return 'neutral'
  if (myStatus === 'invited') return 'invite'
  return myStatus === 'going' ? 'going' : 'neutral'
}

/** « 8 participent · 3 peut-être · 5 sans réponse » (the three always shown). */
export function countsLine(counts: BijouCounts): string {
  return `${counts.going} ${counts.going > 1 ? 'participent' : 'participe'} · ${counts.maybe} peut-être · ${counts.invited} sans réponse`
}

/** The words under the detail page's three numbers. */
export function counterLabels(counts: BijouCounts): [string, string, string] {
  return [counts.going > 1 ? 'participent' : 'participe', 'peut-être', 'sans réponse']
}

/** « Organisé par Tony · Privé », « Tony et Rob », « Tony, Rob et 2 autres ». */
export function organizersLine(list: string[], visibility: Visibility): string {
  const kind = visibility === 'public' ? 'Public' : 'Privé'
  if (list.length === 0) return kind
  let who: string
  if (list.length === 1) who = list[0]
  else if (list.length === 2) who = `${list[0]} et ${list[1]}`
  else {
    const others = list.length - 2
    who = `${list[0]}, ${list[1]} et ${others} autre${others === 1 ? '' : 's'}`
  }
  return `Organisé par ${who} · ${kind}`
}

/** The answer button: « Participer » until answered. */
export function responseButton(status: BijouStatus | null | undefined): string {
  switch (status) {
    case 'going': return '✓ Je participe ▾'
    case 'maybe': return 'Peut-être ▾'
    case 'declined': return 'Non ▾'
    default: return 'Participer'
  }
}

export type Answer = Exclude<BijouStatus, 'invited'>

/** « Je participe », « Peut-être », « Non », « Sans réponse ». */
export function choiceLabel(status: BijouStatus): string {
  switch (status) {
    case 'going': return 'Je participe'
    case 'maybe': return 'Peut-être'
    case 'declined': return 'Non'
    default: return 'Sans réponse'
  }
}

/** The answers of the response menu, « Non » left out for the owner. */
export function responseChoices(b: Bijou, me: string): Answer[] {
  return canDecline(b, me) ? ['going', 'maybe', 'declined'] : ['going', 'maybe']
}

/** An organizer who is not the owner loses the role by answering « Non »: confirmed first. */
export function declineNeedsConfirmation(b: Bijou, me: string): boolean {
  return b.owner_id !== me && b.organizer_ids.includes(me)
}

export const DECLINE_CONFIRMATION = { message: 'Tu ne seras plus organisateur de ce Bijou.', confirm: 'Répondre Non', cancel: 'Annuler' }

/** The discussion opens to those who answered « Je participe » or « Peut-être » (its members). */
export function canOpenDiscussion(status: BijouStatus | null | undefined): boolean {
  return status === 'going' || status === 'maybe'
}

export interface PeopleSection {
  status: BijouStatus
  title: string
  userIds: string[]
}

/** The people by answer: « Je participe », « Peut-être », « Sans réponse », « Non », empty ones left out. */
export function peopleSections(responses: BijouResponse[]): PeopleSection[] {
  return (['going', 'maybe', 'invited', 'declined'] as const).flatMap((status) => {
    const userIds = responses.filter((r) => r.status === status).map((r) => r.user_id)
    return userIds.length ? [{ status, title: choiceLabel(status), userIds }] : []
  })
}

/** The faces under the counters: the first three who go (like a card's `going_preview`). */
export function goingFaces(b: Bijou): string[] {
  return b.responses.filter((r) => r.status === 'going').slice(0, 3).map((r) => r.user_id)
}

/**
 * « 💎 Tony a créé un Bijou », « 💎 Bijou partagé par Tony », and for my own cards « 💎 Tu as créé un Bijou »,
 * « 💎 Tu as partagé un Bijou ».
 */
export function cardHeader(header: string | null | undefined, authorName: string, mine: boolean): string {
  const shared = header === 'shared'
  if (mine) return shared ? '💎 Tu as partagé un Bijou' : '💎 Tu as créé un Bijou'
  return shared ? `💎 Bijou partagé par ${authorName}` : `💎 ${authorName} a créé un Bijou`
}

/** « 💎 Les 30 ans de Rob ». */
export function bijouPreview(title: string): string {
  return `💎 ${title}`
}

/** A card in the list or a quote, from its fallback body (« 💎 Bijou : <title> » on its first line). */
export function bijouPreviewFromBody(body: string): string {
  const first = body.split('\n')[0]
  const prefix = '💎 Bijou : '
  return first.startsWith(prefix) ? bijouPreview(first.slice(prefix.length)) : first
}

export const HIDDEN_CARD = { label: '🔒 Sur invitation', touched: 'Demande à un organisateur de t’inviter' }

// MARK: Rights

export function isOrganizer(b: Bijou, me: string): boolean {
  return b.owner_id === me || b.organizer_ids.includes(me)
}

/** Answering: neither cancelled nor over. */
export function canRespond(b: Bijou, now: Date = new Date()): boolean {
  return b.cancelled_at === null && !isOver(b, now)
}

/**
 * Inviting and sharing (one right): a public Bijou, an organizer, or, when guests may invite, someone invited who
 * has not said « Non ». A closed Bijou (cancelled or over) refuses them all (409): no one may then.
 */
export function canInvite(b: Bijou, me: string, now: Date = new Date()): boolean {
  if (!canRespond(b, now)) return false
  if (b.visibility === 'public' || isOrganizer(b, me)) return true
  return b.guests_can_invite && (b.my_status === 'invited' || b.my_status === 'going' || b.my_status === 'maybe')
}

/**
 * Uninviting someone from the list of people (#271): an organizer, on anyone but the owner and themself, while the
 * Bijou is neither cancelled nor over.
 */
export function canUninvite(b: Bijou, me: string, target: string, now: Date = new Date()): boolean {
  if (!(canRespond(b, now) && isOrganizer(b, me) && target !== b.owner_id && target !== me)) return false
  // A « Non » on a public Bijou is already all an uninvitation would do (the server answers 404).
  return !(b.visibility === 'public' && b.responses.some((r) => r.user_id === target && r.status === 'declined'))
}

/** Someone who said « Je participe » or « Peut-être » is told: confirmed first. Otherwise, at once. */
export function uninviteNeedsConfirmation(status: BijouStatus | null | undefined): boolean {
  return status === 'going' || status === 'maybe'
}

export function uninviteConfirmation(name: string) {
  return { title: `Retirer ${name} du Bijou ?`, message: `${name} sera prévenu.`, confirm: 'Désinviter', cancel: 'Annuler' }
}

/** « Non » is not offered to the owner. */
export function canDecline(b: Bijou, me: string): boolean {
  return b.owner_id !== me
}

/**
 * The « Inviter tous les membres » switch when sharing: on for an organizer, off for a guest who may invite, null
 * (no switch) for a public Bijou or someone who cannot share.
 */
export function inviteAllDefault(b: Bijou, me: string, now: Date = new Date()): boolean | null {
  if (b.visibility === 'public' || !canInvite(b, me, now)) return null
  return isOrganizer(b, me)
}

/** Tab badge: Bijoux I am invited to and have not answered, not cancelled, not over. */
export function badgeCount(bijoux: Bijou[], now: Date = new Date()): number {
  return bijoux.filter((b) => b.my_status === 'invited' && b.cancelled_at === null && !isOver(b, now)).length
}

export const BIJOU_GONE = 'Ce Bijou n’est plus disponible.'

/**
 * What a Bijou route's error says to the person. `answer`: an answer (409 « n'accepte plus de réponses »); any other
 * route (share, invite, edit, cancel) says the Bijou is over or cancelled.
 */
export function bijouErrorMessage(error: unknown, fallback = 'Action impossible. Réessaie.', action: 'answer' | 'change' = 'change'): string {
  if (error instanceof ApiError) {
    if (error.status === 409 && error.code === 'bijou_closed') return action === 'answer' ? 'Ce Bijou n’accepte plus de réponses.' : 'Ce Bijou est terminé ou annulé.'
    if (error.status === 404) return BIJOU_GONE
    if (error.status === 0) return 'Hors ligne'
  }
  return fallback
}

// MARK: Calendar export

/** What the 📅 button hands to a calendar (same fields as the Agenda Bije feed). */
export interface CalendarEvent {
  title: string
  start: Date
  end: Date
  location: string | null
  notes: string
  url: string
}

const nonBlank = (text: string | null | undefined) => (text && text.trim() !== '' ? text : null)

/** « 💎 title », end (or start + 2 h), place, then the description, a blank line and the Bijou's link. */
export function calendarEvent(b: Bijou, origin: string): CalendarEvent {
  const url = `${origin.replace(/\/$/, '')}/b/${b.id}`
  const description = nonBlank(b.description)
  const start = at(b.starts_at)
  const end = b.ends_at && at(b.ends_at) > start ? at(b.ends_at) : new Date(start.getTime() + DEFAULT_LENGTH_MS)
  return { title: `💎 ${b.title}`, start, end, location: nonBlank(b.location), notes: description ? `${description}\n\n${url}` : url, url }
}

/** `<id>@host[:port]`, the UID the feed uses, so a Bijou added by hand and the subscription agree. */
export function uid(bijouId: string, origin: string): string {
  return `${bijouId}@${new URL(origin).host || 'bije'}`
}

/** TEXT values: `\`, `;` and `,` escaped, line breaks as `\n` (RFC 5545). */
export function icsEscape(text: string): string {
  return text.replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r\n|\r|\n/g, '\\n')
}

const encoder = new TextEncoder()

/** Physical lines of at most 75 octets, never inside a UTF-8 sequence; a continuation starts with one space. */
export function icsFold(line: string): string {
  let out = ''
  let used = 0
  for (const c of line) {
    const size = encoder.encode(c).length
    if (used + size > 75) {
      out += '\r\n '
      used = 1
    }
    out += c
    used += size
  }
  return `${out}\r\n`
}

/** 20261024T190000Z. */
function utcStamp(date: Date): string {
  return date.toISOString().replace(/\.\d{3}/, '').replace(/[-:]/g, '')
}

/**
 * One VEVENT in a VCALENDAR, written like the feed (`server/src/bijoux/feed.rs`). `sequence`: kept by the browser
 * (#255), so that Apple Calendar and Outlook replace an event added before under the same UID.
 */
export function ics(e: CalendarEvent, eventUid: string, now: Date = new Date(), sequence?: number): string {
  const lines = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Bije//Bijoux//FR', 'CALSCALE:GREGORIAN', 'METHOD:PUBLISH',
    'BEGIN:VEVENT', `UID:${eventUid}`, `DTSTAMP:${utcStamp(now)}`]
  if (sequence !== undefined) lines.push(`SEQUENCE:${sequence}`)
  lines.push(`DTSTART:${utcStamp(e.start)}`, `DTEND:${utcStamp(e.end)}`, `SUMMARY:${icsEscape(e.title)}`)
  if (e.location) lines.push(`LOCATION:${icsEscape(e.location)}`)
  lines.push(`DESCRIPTION:${icsEscape(e.notes)}`, `URL:${e.url}`, 'STATUS:CONFIRMED', 'END:VEVENT', 'END:VCALENDAR')
  return lines.map(icsFold).join('')
}

/** Percent-encoding of everything but the unreserved characters (RFC 3986). */
function encode(text: string): string {
  return encodeURIComponent(text).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`)
}

/** Google Calendar's « add an event » page. */
export function googleTemplateUrl(e: CalendarEvent): string {
  let query = `action=TEMPLATE&text=${encode(e.title)}&dates=${utcStamp(e.start)}/${utcStamp(e.end)}`
  if (e.location) query += `&location=${encode(e.location)}`
  return `https://calendar.google.com/calendar/render?${query}&details=${encode(e.notes)}`
}

/** Google Calendar's « subscribe to a calendar » link for the Agenda Bije (`webcal://` address). */
export function googleSubscribeUrl(webcal: string): string {
  return `https://calendar.google.com/calendar/r?cid=${encode(webcal)}`
}

/** Google Maps search for a place. */
export function mapsUrl(location: string): string {
  return `https://www.google.com/maps/search/?api=1&query=${encode(location)}`
}

/** Texts of the Agenda Bije (Réglages). */
export const CALENDAR_FEED_TEXT = {
  title: 'Agenda Bije',
  help: 'Tes Bijoux où tu participes apparaissent tout seuls dans ton agenda.',
  google: 'Ajouter à Google Agenda',
  copy: 'Copier le lien',
  copied: 'Lien copié',
  reset: 'Changer de lien',
  resetConfirm: 'L’ancien lien cessera de fonctionner. Il faudra te réabonner.',
  cancel: 'Annuler',
  googleHelp: 'Dans Google Agenda sur ordinateur : Autres agendas › + › À partir de l’URL, puis colle le lien.',
}

// MARK: Form fields

const pad = (n: number) => String(n).padStart(2, '0')

/** The value of an `<input type="datetime-local">` for an instant, in the browser's zone: « 2026-10-24T21:00 ». */
export function localInputValue(when: When | null): string {
  if (!when) return ''
  const d = at(when)
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`
}

/** The instant an `<input type="datetime-local">` value stands for (the browser's zone); null when empty or invalid. */
export function fromLocalInput(value: string): Date | null {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}/.test(value)) return null
  const date = new Date(value)
  return Number.isNaN(date.getTime()) ? null : date
}

/** An instant to the minute (a `datetime-local` field has no seconds): an unchanged start compares equal. */
export function toMinute(when: When): Date {
  const d = new Date(at(when).getTime())
  d.setSeconds(0, 0)
  return d
}

/** A text field as sent: trimmed, blank as null. */
export function optionalText(text: string): string | null {
  const trimmed = text.trim()
  return trimmed === '' ? null : trimmed
}

export interface BijouFields {
  title: string
  description: string
  location: string
  startsAt: Date
  endsAt: Date | null
  visibility: Visibility
  guestsCanInvite: boolean
}

/**
 * The body of `PATCH /bijoux/{id}` from the edit form: what changed only (like iOS and Android), an emptied
 * description or place and a removed end as null. Times are compared to the minute (the field has no seconds): an
 * end left alone is not rewritten. `{}` when nothing changed (the banner is handled apart).
 */
export function editChanges(original: Bijou, fields: BijouFields): BijouEdit {
  const changes: BijouEdit = {}
  const title = fields.title.trim()
  if (title !== original.title) changes.title = title
  const description = optionalText(fields.description)
  if (description !== optionalText(original.description ?? '')) changes.description = description
  const location = optionalText(fields.location)
  if (location !== optionalText(original.location ?? '')) changes.location = location
  if (fields.startsAt.getTime() !== toMinute(original.starts_at).getTime()) changes.starts_at = fields.startsAt.toISOString()
  const originalEnd = original.ends_at ? toMinute(original.ends_at).getTime() : null
  if ((fields.endsAt?.getTime() ?? null) !== originalEnd) changes.ends_at = fields.endsAt ? fields.endsAt.toISOString() : null
  if (fields.visibility !== original.visibility) changes.visibility = fields.visibility
  if (fields.visibility === 'private' && fields.guestsCanInvite !== original.guests_can_invite) changes.guests_can_invite = fields.guestsCanInvite
  return changes
}

/** What a new Bijou's start field holds: the next full hour, plus one hour (iOS and Android do the same). */
export function defaultStart(now: Date = new Date()): Date {
  const start = new Date(now.getTime())
  start.setMinutes(0, 0, 0)
  start.setHours(start.getHours() + 2)
  return start
}
