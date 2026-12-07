// French date and time labels (port of BijeKit's DateLabels.swift). Every function takes an
// optional IANA `timeZone` (the browser's when omitted) so tests do not depend on the machine.

type Parts = { year: number; month: number; day: number; hour: number; minute: number; weekday: string }

const formatters = new Map<string, Intl.DateTimeFormat>()

function formatter(timeZone: string | undefined, options: Intl.DateTimeFormatOptions): Intl.DateTimeFormat {
  const key = `${timeZone ?? ''}|${JSON.stringify(options)}`
  let f = formatters.get(key)
  if (!f) {
    f = new Intl.DateTimeFormat('fr-FR', { ...options, timeZone })
    formatters.set(key, f)
  }
  return f
}

function parts(date: Date, timeZone?: string): Parts {
  const values: Record<string, string> = {}
  for (const p of formatter(timeZone, {
    year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', weekday: 'long', hourCycle: 'h23',
  }).formatToParts(date)) values[p.type] = p.value
  return {
    year: Number(values.year), month: Number(values.month), day: Number(values.day),
    hour: Number(values.hour), minute: Number(values.minute), weekday: values.weekday,
  }
}

/** Calendar days from `date`'s day to `now`'s day in the time zone (1 = yesterday, -1 = tomorrow). */
export function daysBetween(date: Date, now: Date, timeZone?: string): number {
  const a = parts(date, timeZone)
  const b = parts(now, timeZone)
  return Math.round((Date.UTC(b.year, b.month - 1, b.day) - Date.UTC(a.year, a.month - 1, a.day)) / 86_400_000)
}

/** The date's calendar day in the time zone (month 1 to 12). */
export function calendarDay(date: Date, timeZone?: string): { year: number; month: number; day: number } {
  const { year, month, day } = parts(date, timeZone)
  return { year, month, day }
}

/** True when both dates fall on the same calendar day in the time zone. */
export function sameDay(a: Date, b: Date, timeZone?: string): boolean {
  return daysBetween(a, b, timeZone) === 0
}

const pad = (n: number) => String(n).padStart(2, '0')

/** Bubble time: "14:05". */
export function formatTime(date: Date, timeZone?: string): string {
  const p = parts(date, timeZone)
  return `${pad(p.hour)}:${pad(p.minute)}`
}

/** Screen reader time: "14 h 05". */
export function spokenTime(date: Date, timeZone?: string): string {
  const p = parts(date, timeZone)
  return `${p.hour} h ${pad(p.minute)}`
}

/** "28 septembre" or "28 septembre 2025" (with the year), the weekday first when asked. */
function longDate(date: Date, withYear: boolean, withWeekday: boolean, timeZone?: string): string {
  const p = parts(date, timeZone)
  const month = formatter(timeZone, { month: 'long' }).format(date)
  const text = `${p.day} ${month}${withYear ? ` ${p.year}` : ''}`
  return withWeekday ? `${p.weekday} ${text}` : text
}

/** Day separator: "Aujourd'hui", "Hier", "Lundi 28 septembre", "Lundi 28 septembre 2025". */
export function dayLabel(date: Date, now: Date, timeZone?: string): string {
  const days = daysBetween(date, now, timeZone)
  if (days === 0) return "Aujourd'hui"
  if (days === 1) return 'Hier'
  const sameYear = parts(date, timeZone).year === parts(now, timeZone).year
  const text = longDate(date, !sameYear, true, timeZone)
  return text.charAt(0).toUpperCase() + text.slice(1)
}

/** Conversation list: "14:05" today, "Hier", weekday within the last 6 days, else "28/09/2026". */
export function listTimestamp(date: Date, now: Date, timeZone?: string): string {
  const days = daysBetween(date, now, timeZone)
  if (days === 0) return formatTime(date, timeZone)
  if (days === 1) return 'Hier'
  const p = parts(date, timeZone)
  if (days >= 2 && days <= 6) return p.weekday
  return `${pad(p.day)}/${pad(p.month)}/${p.year}`
}

/** Mute end (a future date): "Jusqu'à 22:05", "Jusqu'à demain, 06:05", "Jusqu'au 7 octobre, 22:05". */
export function mutedUntilLabel(until: Date, now: Date, timeZone?: string): string {
  const clock = formatTime(until, timeZone)
  const days = daysBetween(until, now, timeZone)
  if (days === 0) return `Jusqu'à ${clock}`
  if (days === -1) return `Jusqu'à demain, ${clock}`
  const sameYear = parts(until, timeZone).year === parts(now, timeZone).year
  return `Jusqu'au ${longDate(until, !sameYear, false, timeZone)}, ${clock}`
}

/** The confirmation of a « /rappel » or « /rappelperso » (#285): "⏰ Rappel programmé pour le 27 octobre à 8 h". */
export function scheduledLabel(at: Date, now: Date, timeZone?: string): string {
  const sameYear = parts(at, timeZone).year === parts(now, timeZone).year
  return `⏰ Rappel programmé pour le ${longDate(at, !sameYear, false, timeZone)} à ${spokenTime(at, timeZone)}`
}

/** A pending reminder in « Mes rappels » (#285): "le 27 octobre à 8 h". */
export function reminderDue(at: Date, now: Date, timeZone?: string): string {
  const sameYear = parts(at, timeZone).year === parts(now, timeZone).year
  return `le ${longDate(at, !sameYear, false, timeZone)} à ${spokenTime(at, timeZone)}`
}

/** A « /rappel » still waiting (#267), under its bubble: "⏰ Reviendra le 22 octobre à 12 h 18", the year when it is another one. */
export function remindLabel(at: Date, now: Date, timeZone?: string): string {
  const sameYear = parts(at, timeZone).year === parts(now, timeZone).year
  return `⏰ Reviendra le ${longDate(at, !sameYear, false, timeZone)} à ${spokenTime(at, timeZone)}`
}
