import { ApiError } from '../api/client'
import type { PublicConversation } from '../api/types'
import { calendarDay, daysBetween } from './dates'

// The « Groupes publics » panel (#15): the list of public groups to join, with each group's activity
// (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md, cases in contract/cases/public_groups.json).

/** « 0 membre », « 1 membre », « 12 membres » (French: 0 and 1 are singular). */
export function memberCountText(count: number): string {
  return `${count.toLocaleString('fr-FR')} ${count > 1 ? 'membres' : 'membre'}`
}

/** French message for a failed join. A 404: the group became private (or was never public). */
export function joinError(e: unknown): string {
  if (e instanceof ApiError) {
    if (e.status === 0) return 'Impossible de rejoindre le groupe. Vérifie ta connexion internet.'
    if (e.code === 'not_found') return 'Ce groupe n’est plus public.'
  }
  return 'Impossible de rejoindre le groupe. Réessaie.'
}

/** « ≈ 12 messages par mois » (plain digits); « Aucun message depuis 2 mois », « Aucun message pour l'instant ». */
export function activityText(messagesPerMonth: number, lastMessageAt: Date | null): string {
  if (lastMessageAt === null) return "Aucun message pour l'instant"
  if (messagesPerMonth === 0) return 'Aucun message depuis 2 mois'
  return `≈ ${messagesPerMonth} ${messagesPerMonth === 1 ? 'message' : 'messages'} par mois`
}

/** Written out here rather than by the browser's locale, so that every client says the same. */
const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre']

/**
 * By calendar day in the time zone (the browser's when omitted): « dernier message aujourd'hui » (also a date in
 * the future), « … hier », « … il y a 3 jours » up to 6, then « … le 1er août », « … le 31 décembre 2025 ».
 */
export function lastMessageText(lastMessageAt: Date, now: Date, timeZone?: string): string {
  const days = daysBetween(lastMessageAt, now, timeZone)
  if (days <= 0) return "dernier message aujourd'hui"
  if (days === 1) return 'dernier message hier'
  if (days <= 6) return `dernier message il y a ${days} jours`
  const { year, month, day } = calendarDay(lastMessageAt, timeZone)
  const otherYear = year !== calendarDay(now, timeZone).year
  return `dernier message le ${day === 1 ? '1er' : day} ${MONTHS[month - 1]}${otherYear ? ` ${year}` : ''}`
}

/** The least height of a week with messages: a lone message stays visible beside a busy week. */
const MIN_BAR = 0.15

/** Heights of the weekly bars, 0 to 1, against the busiest week; an empty week is 0 (drawn as a stub). */
export function activityBars(activity: number[]): number[] {
  const max = Math.max(0, ...activity)
  return activity.map((count) => (max === 0 || count <= 0 ? 0 : Math.max(MIN_BAR, count / max)))
}

/** The line under the description: « 12 membres · dernier message hier », the count alone without a last message or from an older server. */
export function detailsText(group: PublicConversation, now: Date, timeZone?: string): string {
  const count = memberCountText(group.member_count)
  if (group.messages_per_month == null || !group.last_message_at) return count
  return `${count} · ${lastMessageText(new Date(group.last_message_at), now, timeZone)}`
}

/** The activity line (chart and text), shown only when the server sends it. */
export function showsActivity(group: PublicConversation): boolean {
  return group.messages_per_month != null
}
