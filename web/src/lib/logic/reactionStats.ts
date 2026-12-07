// Texts of the group's leaderboard, of the crown and of « Mes stats » (port of Android's ReactionStats.kt,
// iPhone MyStatsView). Contract: « Reaction stats and the conversation king ».

import type { Conversation, StatsPeriod, User, Uuid } from '../api/types'
import { voicePreview } from './voice'
import { videoStarText } from './video'

/** A member not in the local copy yet still gets a row. */
export function personName(user: User | undefined): string {
  return user?.display_name ?? 'Quelqu’un'
}

/** « +4 vs période précédente », « −3 … », « = période précédente »; null without a previous period (`all`). */
export function evolution(current: number, previous: number | undefined): string | null {
  if (previous === undefined) return null
  const delta = current - previous
  if (delta === 0) return '= période précédente'
  return `${delta > 0 ? '+' : '−'}${Math.abs(delta)} vs période précédente`
}

/**
 * The star message as text: a photo shows « 📷 » and its caption, « 📷 Photo » without one; a file « 📎 » and
 * its caption (its name is not in the stats), « 📎 Fichier » without one; a video « 🎬 » and its caption, « 🎬 Vidéo »
 * without one.
 */
export function starText(kind: string, body: string): string {
  if (kind === 'voice') return voicePreview(null)
  if (kind === 'video') return videoStarText(body)
  const caption = body.trim()
  if (kind === 'file') return caption === '' ? '📎 Fichier' : `📎 ${caption}`
  if (kind !== 'image') return body
  return caption === '' ? '📷 Photo' : `📷 ${caption}`
}

export function plural(count: number, word: string): string {
  return `${count} ${word}${count > 1 ? 's' : ''}`
}

export const STATS_PERIODS: { period: StatsPeriod; label: string }[] = [
  { period: 'week', label: '7 jours' },
  { period: 'month', label: 'Ce mois-ci' },
  { period: 'all', label: 'Depuis le début' },
]

/** The crown: only a group has a king. */
export function isKing(conversation: Pick<Conversation, 'kind' | 'king_user_id'> | undefined, userId: Uuid): boolean {
  return conversation?.kind === 'group' && !!conversation.king_user_id && conversation.king_user_id === userId
}

export const STATS_TEXT = {
  title: 'Mes stats',
  empty: 'Pas encore de réactions sur cette période.',
  received: 'Reçues',
  given: 'Données',
  star: 'Ton message star',
  fans: 'Tes fans',
  favorites: 'Tes coups de cœur',
  emojis: 'Emojis',
  topReceived: 'Le plus reçu',
  topGiven: 'Le plus donné',
  crowns: 'Tes couronnes 👑',
  unavailable: 'Ton serveur ne propose pas encore les stats.',
  offline: 'Stats indisponibles hors ligne.',
} as const

export const LEADERBOARD_TEXT = {
  title: 'Classement : depuis le début',
  empty: 'Pas encore de réactions.',
  offline: 'Classement indisponible hors ligne',
} as const
