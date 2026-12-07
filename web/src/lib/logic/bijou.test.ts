import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import type { Bijou } from '../api/types'
import { ApiError } from '../api/client'
import {
  badgeCount, bijouErrorMessage, defaultStart, editChanges, bijouPreview, bijouPreviewFromBody, calendarEvent, canDecline, canInvite, canOpenDiscussion, canRespond, canUninvite, uninviteConfirmation, uninviteNeedsConfirmation,
  cardHeader, countsLine, dateLine, declineNeedsConfirmation, formErrorMessage, goingLabel, googleSubscribeUrl, googleTemplateUrl, ics,
  icsFold, inviteAllDefault, isOrganizer, isPast, listSections, mapsUrl, names, organizersLine, pastOf, peopleSections, pill,
  namesLine, responseButton, responseChoices, rowLabel, section, tag, tagTone, toMinute, uid, upcomingOf, validateBijou, whenLine, type FormError,
} from './bijou'

// contract/cases/bijoux.json: the texts every client shares. Times named *_local are naive, read in the device's
// zone: here Europe/Paris, given explicitly to every call.
type Case = Record<string, any>
const cases: Record<string, Case[]> & { validation_messages: Record<string, string> } =
  JSON.parse(readFileSync(new URL('../../../../contract/cases/bijoux.json', import.meta.url), 'utf8'))
const ZONE = 'Europe/Paris'

/** The instant a naive local time stands for in `zone` (the offset read back once more across a change). */
function local(naive: string, zone = ZONE): Date {
  const [date, time] = naive.split('T')
  const [y, m, d] = date.split('-').map(Number)
  const [hh, mm] = time.split(':').map(Number)
  const wall = Date.UTC(y, m - 1, d, hh, mm)
  const offset = (instant: number) => {
    const parts = new Intl.DateTimeFormat('en-US', { timeZone: zone, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric' })
      .formatToParts(new Date(instant))
    const get = (t: string) => Number(parts.find((p) => p.type === t)!.value)
    return Date.UTC(get('year'), get('month') - 1, get('day'), get('hour') % 24, get('minute')) - instant
  }
  let instant = wall - offset(wall)
  instant = wall - offset(instant)
  return new Date(instant)
}

const token = (text: string | undefined): string => {
  const match = text?.match(/^(TITLE|LOCATION|DESCRIPTION)_(\d+)$/)
  return match ? 'a'.repeat(Number(match[2])) : text ?? ''
}

const bijou = (changes: Partial<Bijou> = {}): Bijou => ({
  ...JSON.parse(readFileSync(new URL('../../../../contract/fixtures/bijou.json', import.meta.url), 'utf8')),
  ...changes,
})

describe('shared cases (contract/cases/bijoux.json)', () => {
  it.each(cases.validation)('validation %#', (c) => {
    const errors = validateBijou({
      title: token(c.title), startsAt: c.starts_at ? new Date(c.starts_at) : null, endsAt: c.ends_at ? new Date(c.ends_at) : null,
      location: token(c.location), description: token(c.description),
    }, new Date(c.now))
    expect(errors).toEqual(c.errors)
    expect(errors.length === 0).toBe(c.ok)
  })

  it.each(cases.validation_edit)('validation_edit %#', (c) => {
    expect(validateBijou({
      title: c.title, startsAt: new Date(c.starts_at), endsAt: null, location: '', description: '', originalStartsAt: new Date(c.original_starts_at),
    }, new Date(c.now))).toEqual(c.errors)
  })

  it('validation_messages', () => {
    for (const [code, text] of Object.entries(cases.validation_messages)) expect(formErrorMessage(code as FormError)).toBe(text)
  })

  it.each(cases.past)('past %#', (c) => {
    expect(isPast(c.starts_at, c.ends_at, new Date(c.now))).toBe(c.past)
  })

  it.each(cases.row_label)('row_label $label', (c) => {
    expect(rowLabel(local(c.starts_local), c.going, local(c.now_local), ZONE)).toBe(c.label)
  })

  it.each(cases.date_badge)('date_badge $badge', (c) => {
    const p = pill(local(c.starts_local), ZONE)
    expect(`${p.weekday} ${p.day}`).toBe(c.badge)
  })

  it.each(cases.detail_label)('detail_label $label', (c) => {
    expect(dateLine(local(c.starts_local), c.ends_local ? local(c.ends_local) : null, local(c.now_local), ZONE)).toBe(c.label)
  })

  it.each(cases.section)('section $section', (c) => {
    expect(section(local(c.starts_local), local(c.now_local), ZONE)).toBe(c.section)
  })

  it.each(cases.going)('going $label', (c) => expect(goingLabel(c.count)).toBe(c.label))

  it.each(cases.names)('names $label', (c) => {
    expect(names(c.names, c.total, c.verb === 'keen' ? 'isKeen' : 'participate')).toBe(c.label)
  })

  it.each(cases.tag)('tag %#', (c) => expect(tag(c.my_status, c.cancelled, c.past)).toBe(c.tag))

  it.each(cases.counts_line)('counts_line $label', (c) => expect(countsLine({ going: c.going, maybe: c.maybe, invited: c.invited })).toBe(c.label))

  it.each(cases.organizers_line)('organizers_line $label', (c) => expect(organizersLine(c.names, c.visibility)).toBe(c.label))

  it.each(cases.response_button)('response_button $label', (c) => expect(responseButton(c.my_status)).toBe(c.label))

  it.each(cases.card_header)('card_header $label', (c) => expect(cardHeader(c.header, c.author, c.mine)).toBe(c.label))

  it.each(cases.preview)('preview $label', (c) => expect(bijouPreview(c.title)).toBe(c.label))
})

describe('local rules', () => {
  it('start_missing (no shared case: the server needs a start)', () => {
    expect(validateBijou({ title: 'A', startsAt: null, endsAt: null, location: '', description: '' })).toEqual(['start_missing'])
    expect(formErrorMessage('description_too_long')).toBe('2000 caractères au plus.')
  })

  it('a UTC instant reads in the device zone', () => {
    // Saturday 24 October 2026, 19:00 UTC: 21 h in Paris, 15 h in New York; the night of the change keeps SAM 24.
    expect(whenLine('2026-10-24T19:00:00Z', new Date('2026-10-20T10:00:00Z'), ZONE)).toBe('Samedi, 21 h')
    expect(whenLine('2026-10-24T19:00:00Z', new Date('2026-10-20T10:00:00Z'), 'America/New_York')).toBe('Samedi, 15 h')
    expect(pill('2026-10-24T19:00:00Z', ZONE)).toEqual({ weekday: 'SAM', day: '24' })
    expect(dateLine('2026-10-24T19:00:00Z', '2026-10-25T01:00:00Z', new Date('2026-10-20T10:00:00Z'), ZONE)).toBe('Samedi 24 octobre, 21 h – 2 h')
  })

  it('the list: upcoming soonest first under headings, past latest first', () => {
    const now = new Date('2026-10-20T08:00:00Z')
    const a = bijou({ id: 'a', starts_at: '2026-11-14T18:00:00Z', ends_at: null })
    const b = bijou({ id: 'b', starts_at: '2026-10-22T18:00:00Z', ends_at: null })
    const c = bijou({ id: 'c', starts_at: '2026-10-01T18:00:00Z', ends_at: null })
    const d = bijou({ id: 'd', starts_at: '2026-10-10T18:00:00Z', ends_at: null })
    expect(upcomingOf([a, b, c, d], now).map((x) => x.id)).toEqual(['b', 'a'])
    expect(pastOf([a, b, c, d], now).map((x) => x.id)).toEqual(['d', 'c'])
    expect(listSections(upcomingOf([a, b], now), now, ZONE).map((s) => [s.title, s.bijoux.length])).toEqual([['Cette semaine', 1], ['Novembre', 1]])
  })

  it('rights', () => {
    const owner = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
    const guest = '9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c'
    const priv = bijou({ visibility: 'private', my_status: 'invited' })
    const now = new Date('2026-10-20T10:00:00Z')
    expect(isOrganizer(priv, owner)).toBe(true)
    expect(isOrganizer(priv, guest)).toBe(false)
    expect(canInvite(priv, owner, now)).toBe(true)
    expect(canInvite(priv, guest, now)).toBe(false)
    expect(canInvite({ ...priv, guests_can_invite: true }, guest, now)).toBe(true)
    expect(canInvite({ ...priv, guests_can_invite: true, my_status: 'declined' }, guest, now)).toBe(false)
    expect(canInvite(bijou({ visibility: 'public', my_status: null }), guest, now)).toBe(true)
    // A closed Bijou (cancelled or over) refuses everyone, the owner too.
    const cancelled = { ...priv, cancelled_at: '2026-10-20T09:00:00Z' }
    const over = new Date('2026-11-15T00:00:00Z')
    expect(canInvite(cancelled, owner, now)).toBe(false)
    expect(canInvite({ ...cancelled, visibility: 'public' }, guest, now)).toBe(false)
    expect(canInvite(priv, owner, over)).toBe(false)
    expect(canInvite(bijou({ visibility: 'public' }), guest, over)).toBe(false)
    expect(inviteAllDefault(priv, owner, now)).toBe(true)
    expect(inviteAllDefault(priv, owner, over)).toBeNull()
    expect(inviteAllDefault({ ...priv, guests_can_invite: true }, guest, now)).toBe(false)
    expect(inviteAllDefault(priv, guest, now)).toBeNull()
    expect(inviteAllDefault(bijou({ visibility: 'public' }), owner, now)).toBeNull()
    expect(canDecline(priv, owner)).toBe(false)
    expect(responseChoices(priv, owner)).toEqual(['going', 'maybe'])
    expect(responseChoices(priv, guest)).toEqual(['going', 'maybe', 'declined'])
    expect(declineNeedsConfirmation({ ...priv, organizer_ids: [owner, guest] }, guest)).toBe(true)
    expect(declineNeedsConfirmation(priv, owner)).toBe(false)
    expect(canRespond(priv, now)).toBe(true)
    expect(canRespond({ ...priv, cancelled_at: '2026-10-20T09:00:00Z' }, now)).toBe(false)
    expect(canRespond(priv, new Date('2026-11-15T00:00:00Z'))).toBe(false)
    expect(canOpenDiscussion('going')).toBe(true)
    expect(canOpenDiscussion('maybe')).toBe(true)
    expect(canOpenDiscussion('invited')).toBe(false)
    expect(canOpenDiscussion(null)).toBe(false)
  })

  it('uninviting (#271): an organizer, not on the owner nor themself, while open', () => {
    const owner = '8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b'
    const coOrganizer = '9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c'
    const guest = 'c3d4e5f6-0000-4000-8000-000000000001'
    const b = bijou({ owner_id: owner, organizer_ids: [owner, coOrganizer] })
    const now = new Date('2026-10-20T10:00:00Z')
    expect(canUninvite(b, owner, guest, now)).toBe(true)
    expect(canUninvite(b, owner, coOrganizer, now)).toBe(true)
    expect(canUninvite(b, coOrganizer, guest, now)).toBe(true)
    expect(canUninvite(b, coOrganizer, owner, now)).toBe(false)
    expect(canUninvite(b, owner, owner, now)).toBe(false)
    expect(canUninvite(b, coOrganizer, coOrganizer, now)).toBe(false)
    expect(canUninvite(b, guest, coOrganizer, now)).toBe(false)
    expect(canUninvite({ ...b, cancelled_at: '2026-10-20T09:00:00Z' }, owner, guest, now)).toBe(false)
    expect(canUninvite(b, owner, guest, new Date('2026-11-15T00:00:00Z'))).toBe(false)
    const declined = [{ user_id: guest, status: 'declined' as const, invited_by: owner }]
    expect(canUninvite({ ...b, visibility: 'private', responses: declined }, owner, guest, now)).toBe(true)
    expect(canUninvite({ ...b, visibility: 'public', responses: declined }, owner, guest, now)).toBe(false)
    expect(uninviteNeedsConfirmation('going')).toBe(true)
    expect(uninviteNeedsConfirmation('maybe')).toBe(true)
    expect(uninviteNeedsConfirmation('invited')).toBe(false)
    expect(uninviteNeedsConfirmation('declined')).toBe(false)
    expect(uninviteConfirmation('Gabou')).toEqual({ title: 'Retirer Gabou du Bijou ?', message: 'Gabou sera prévenu.', confirm: 'Désinviter', cancel: 'Annuler' })
  })

  it('a declined answer is tagged « Non », in grey, past or not (#245)', () => {
    expect(tag('declined', false, false)).toBe('Non')
    expect(tag('declined', false, true)).toBe('Non')
    expect(tag('declined', true, false)).toBe('Annulé')
    expect(tagTone('declined', false)).toBe('neutral')
  })

  it('an unknown status reads as no answer', () => {
    const odd = 'later' as never
    expect(responseButton(odd)).toBe('Participer')
    expect(tag(odd, false, false)).toBeNull()
    expect(tagTone(odd, false)).toBe('neutral')
    expect(canInvite(bijou({ visibility: 'private', guests_can_invite: true, my_status: odd }), 'x', new Date('2026-10-20T10:00:00Z'))).toBe(false)
    // An unknown visibility reads as private.
    expect(organizersLine(['Tony'], 'secret' as never)).toBe('Organisé par Tony · Privé')
  })

  it('badge: invited, not answered, not cancelled, not over', () => {
    const now = new Date('2026-10-20T10:00:00Z')
    const list = [
      bijou({ id: '1', my_status: 'invited' }),
      bijou({ id: '2', my_status: 'going' }),
      bijou({ id: '3', my_status: 'invited', cancelled_at: '2026-10-20T09:00:00Z' }),
      bijou({ id: '4', my_status: 'invited', starts_at: '2026-10-01T18:00:00Z', ends_at: null }),
    ]
    expect(badgeCount(list, now)).toBe(1)
  })

  it('the names line: every name up to three people, past three the first two and « N autres »', () => {
    expect(namesLine(['Justin', 'Gabou', 'Rom1'], 8, 'participate')).toBe('Justin, Gabou et 6 autres participent')
    expect(namesLine(['Justin', 'Gabou', 'Rom1'], 4, 'participate')).toBe('Justin, Gabou et 2 autres participent')
    expect(namesLine(['Justin', 'Gabou', 'Rom1'], 3, 'isKeen')).toBe('Justin, Gabou et Rom1 sont chauds')
    expect(namesLine(['Justin', 'Gabou'], 2, 'participate')).toBe('Justin et Gabou participent')
    expect(namesLine(['Justin'], 1, 'isKeen')).toBe('Justin est chaud')
  })

  it('people by answer, « Non » last, empty sections left out', () => {
    const responses = [
      { user_id: 'a', status: 'declined' as const, invited_by: null },
      { user_id: 'b', status: 'going' as const, invited_by: null },
      { user_id: 'c', status: 'invited' as const, invited_by: 'b' },
    ]
    expect(peopleSections(responses).map((s) => [s.title, s.userIds])).toEqual([['Je participe', ['b']], ['Sans réponse', ['c']], ['Non', ['a']]])
  })

  it('previews and errors', () => {
    expect(bijouPreviewFromBody('💎 Bijou : Les 30 ans de Rob\nSamedi 24 octobre à 21 h\n(Mets Bije à jour pour répondre.)')).toBe('💎 Les 30 ans de Rob')
    expect(bijouErrorMessage(new ApiError(409, 'bijou_closed', 'closed'), 'x', 'answer')).toBe('Ce Bijou n’accepte plus de réponses.')
    expect(bijouErrorMessage(new ApiError(409, 'bijou_closed', 'closed'))).toBe('Ce Bijou est terminé ou annulé.')
    expect(bijouErrorMessage(new ApiError(404, 'not_found', 'gone'))).toBe('Ce Bijou n’est plus disponible.')
    expect(bijouErrorMessage(new ApiError(0, 'network', 'down'))).toBe('Hors ligne')
  })
})

describe('calendar export', () => {
  const origin = 'https://bije.pariente.org'

  it('the event: « 💎 title », the description, a blank line and the link; an absent end is start + 2 h', () => {
    const e = calendarEvent(bijou(), origin)
    expect(e.title).toBe('💎 Les 30 ans de Rob')
    expect(e.notes).toBe('Apportez un gâteau.\n\nhttps://bije.pariente.org/b/b0000000-0000-4000-8000-000000000001')
    expect(e.end.toISOString()).toBe('2026-11-14T23:00:00.000Z')
    const bare = calendarEvent(bijou({ ends_at: null, description: '  ', location: null }), origin)
    expect(bare.end.toISOString()).toBe('2026-11-14T20:00:00.000Z')
    expect(bare.notes).toBe(bare.url)
    expect(bare.location).toBeNull()
    expect(uid('b1', 'http://localhost:8399')).toBe('b1@localhost:8399')
  })

  it('the .ics: CRLF lines of at most 75 octets, never cut inside a character', () => {
    const e = calendarEvent(bijou({ title: 'é'.repeat(60), description: 'Ligne 1\nLigne 2; avec, des \\ signes' }), origin)
    const text = ics(e, uid('b0000000-0000-4000-8000-000000000001', origin), new Date('2026-10-20T10:00:00Z'))
    expect(text.startsWith('BEGIN:VCALENDAR\r\nVERSION:2.0\r\n')).toBe(true)
    expect(text).toContain('BEGIN:VEVENT\r\nUID:b0000000-0000-4000-8000-000000000001@bije.pariente.org\r\nDTSTAMP:20261020T100000Z\r\n')
    expect(text).toContain('DTSTART:20261114T180000Z\r\nDTEND:20261114T230000Z\r\n')
    expect(text).toContain('LOCATION:Le Perchoir\r\n')
    expect(text.endsWith('END:VEVENT\r\nEND:VCALENDAR\r\n')).toBe(true)
    const encoder = new TextEncoder()
    for (const line of text.split('\r\n')) expect(encoder.encode(line).length).toBeLessThanOrEqual(75)
    const unfolded = text.replace(/\r\n /g, '')
    expect(unfolded).toContain(`SUMMARY:💎 ${'é'.repeat(60)}\r\n`)
    expect(unfolded).toContain('DESCRIPTION:Ligne 1\\nLigne 2\\; avec\\, des \\\\ signes\\n\\nhttps://bije.pariente.org/b/')
    expect(icsFold('a'.repeat(75))).toBe(`${'a'.repeat(75)}\r\n`)
    expect(icsFold('a'.repeat(76))).toBe(`${'a'.repeat(75)}\r\n a\r\n`)
  })

  it('Google links and the map', () => {
    const url = googleTemplateUrl(calendarEvent(bijou(), origin))
    expect(url).toBe('https://calendar.google.com/calendar/render?action=TEMPLATE&text=%F0%9F%92%8E%20Les%2030%20ans%20de%20Rob'
      + '&dates=20261114T180000Z/20261114T230000Z&location=Le%20Perchoir'
      + '&details=Apportez%20un%20g%C3%A2teau.%0A%0Ahttps%3A%2F%2Fbije.pariente.org%2Fb%2Fb0000000-0000-4000-8000-000000000001')
    expect(googleSubscribeUrl('webcal://bije.pariente.org/agenda/x.ics')).toBe('https://calendar.google.com/calendar/r?cid=webcal%3A%2F%2Fbije.pariente.org%2Fagenda%2Fx.ics')
    expect(mapsUrl("Le Perchoir (Paris 11e) l'été")).toBe('https://www.google.com/maps/search/?api=1&query=Le%20Perchoir%20%28Paris%2011e%29%20l%27%C3%A9t%C3%A9')
  })
})

describe('form fields', async () => {
  const { fromLocalInput, localInputValue, optionalText } = await import('./bijou')
  it('a datetime-local value and back, in the browser zone', () => {
    const date = new Date(2026, 9, 24, 21, 5)
    expect(localInputValue(date)).toBe('2026-10-24T21:05')
    expect(fromLocalInput('2026-10-24T21:05')?.getTime()).toBe(date.getTime())
    expect(fromLocalInput('')).toBeNull()
    expect(localInputValue(null)).toBe('')
    expect(optionalText('  Le Perchoir ')).toBe('Le Perchoir')
    expect(toMinute('2026-10-24T19:00:42.5Z').toISOString()).toBe('2026-10-24T19:00:00.000Z')
    expect(optionalText('   ')).toBeNull()
  })
})

describe('edit form', () => {
  const original = bijou({ starts_at: '2026-11-14T18:00:30Z', ends_at: '2026-11-14T23:00:45Z', location: 'Le Perchoir', description: 'Apportez un gâteau.', visibility: 'private', guests_can_invite: false })
  const same = {
    title: 'Les 30 ans de Rob', description: 'Apportez un gâteau.', location: 'Le Perchoir',
    startsAt: toMinute(original.starts_at), endsAt: toMinute(original.ends_at!), visibility: 'private' as const, guestsCanInvite: false,
  }

  it('sends nothing when nothing changed, and never rewrites an unchanged end or start to the minute', () => {
    expect(editChanges(original, same)).toEqual({})
    expect(editChanges(original, { ...same, title: '  Les 30 ans de Rob ', description: ' Apportez un gâteau. ', location: ' Le Perchoir' })).toEqual({})
  })

  it('sends only the fields that changed, cleared ones as null', () => {
    expect(editChanges(original, { ...same, title: 'Les 31 ans de Rob' })).toEqual({ title: 'Les 31 ans de Rob' })
    expect(editChanges(original, { ...same, location: '', description: '  ', endsAt: null })).toEqual({ location: null, description: null, ends_at: null })
    const moved = new Date('2026-11-14T19:00:00Z')
    expect(editChanges(original, { ...same, startsAt: moved, endsAt: new Date('2026-11-15T00:00:00Z') }))
      .toEqual({ starts_at: moved.toISOString(), ends_at: '2026-11-15T00:00:00.000Z' })
    expect(editChanges(original, { ...same, visibility: 'public' })).toEqual({ visibility: 'public' })
  })

  it('« Les invités peuvent inviter » counts only for a private Bijou', () => {
    expect(editChanges(original, { ...same, guestsCanInvite: true })).toEqual({ guests_can_invite: true })
    expect(editChanges(original, { ...same, visibility: 'public', guestsCanInvite: true })).toEqual({ visibility: 'public' })
  })

  it('an end added to a Bijou without one is sent', () => {
    const open = { ...original, ends_at: null }
    expect(editChanges(open, { ...same, endsAt: new Date('2026-11-14T23:00:00Z') })).toEqual({ ends_at: '2026-11-14T23:00:00.000Z' })
    expect(editChanges(open, { ...same, endsAt: null })).toEqual({})
  })

  it('a new Bijou starts at the next full hour plus one', () => {
    const at = (iso: string) => defaultStart(new Date(iso)).toISOString()
    // Whole hours in the browser's zone: 10 h 20 → 12 h, 23 h 40 → 2 h the next day.
    const local = new Date(2026, 9, 20, 10, 20, 30)
    expect(defaultStart(local)).toEqual(new Date(2026, 9, 20, 12, 0, 0))
    expect(defaultStart(new Date(2026, 9, 20, 23, 40))).toEqual(new Date(2026, 9, 21, 1, 0, 0))
    expect(at('2026-10-20T10:20:00Z')).toMatch(/:00:00\.000Z$/)
  })
})
