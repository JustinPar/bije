import { mutedUntilLabel } from './dates'

// « Sourdine » of a conversation (`PUT /conversations/{id}/mute`): the same choices as the apps.

export type MuteChoice = 'off' | 'hours8' | 'week' | 'always'

export const MUTE_CHOICES: readonly { choice: MuteChoice; title: string }[] = [
  { choice: 'off', title: 'Non' },
  { choice: 'hours8', title: '8 heures' },
  { choice: 'week', title: '1 semaine' },
  { choice: 'always', title: 'Toujours' },
]

/** « Toujours »: the iPhone sends `Date.distantFuture`, year 4001; Android the same date. */
export const MUTE_FOREVER = '4001-01-01T00:00:00.000Z'

const HOUR = 3_600_000
const YEAR = 365 * 24 * HOUR

/** The `muted_until` to send for a choice; null unmutes. */
export function muteUntil(choice: MuteChoice, now: Date): string | null {
  switch (choice) {
    case 'off': return null
    case 'hours8': return new Date(now.getTime() + 8 * HOUR).toISOString()
    case 'week': return new Date(now.getTime() + 7 * 24 * HOUR).toISOString()
    case 'always': return MUTE_FOREVER
  }
}

/**
 * The choice lit in the panel: a timed mute shows « 8 heures » while at most 8 hours are left, « 1 semaine »
 * beyond (the exact end is said under it). The server keeps only the date, not the choice.
 */
export function muteSegment(mutedUntil: string | null | undefined, now: Date): MuteChoice {
  const state = muteState(mutedUntil, now)
  if (state.choice !== 'until') return state.choice
  return new Date(mutedUntil!).getTime() - now.getTime() <= 8 * HOUR ? 'hours8' : 'week'
}

/** My mute as the panel shows it: off, always (over a year ahead), or until a date. */
export function muteState(mutedUntil: string | null | undefined, now: Date, timeZone?: string): { choice: 'off' | 'always' | 'until'; label: string } {
  const until = mutedUntil ? new Date(mutedUntil) : null
  if (!until || until <= now) return { choice: 'off', label: 'Non' }
  if (until.getTime() > now.getTime() + YEAR) return { choice: 'always', label: 'Toujours' }
  return { choice: 'until', label: mutedUntilLabel(until, now, timeZone) }
}
