// Reactions under a bubble (port of ReactionSummary.group and .capsules in Reactions.swift).
//
// - `reactionChips(reactions, me)`: one chip per emoji. Chips: most reactors first, then the
//   earliest first reaction, then the order the emojis first appear. Inside a chip, `userIds` has
//   me first if I reacted, then by reaction time.
// - `ReactionChip.showsAvatars`: up to `AVATAR_LIMIT` reactors the chip shows their mini avatars,
//   above that the count.
// - `reactionCapsules(chips, limit)`: the first `limit` chips, and how many are left for a « +N ».
// - `chipTapRemoves(message, chip)`: what a click on a chip does (port of ReactionSummary.tapRemoves).
// - `reactionFilters(chips)`, `reactionEntries(reactions, me, emoji)`: the « Réactions » list (port of
//   ReactionDetails.filters and .entries).

export const AVATAR_LIMIT = 3

export interface ReactionInput {
  user_id: string
  emoji: string
  created_at: string
}

export interface ReactionChip {
  emoji: string
  count: number
  includesMe: boolean
  /** Me first, then by reaction time. */
  userIds: string[]
  showsAvatars: boolean
}

export function reactionChips(reactions: ReactionInput[], me: string): ReactionChip[] {
  const byEmoji = new Map<string, ReactionInput[]>()
  for (const r of reactions) {
    const list = byEmoji.get(r.emoji)
    if (list) list.push(r)
    else byEmoji.set(r.emoji, [r])
  }
  const time = (r: ReactionInput) => Date.parse(r.created_at)
  const chips = [...byEmoji].map(([emoji, records], offset) => {
    const sorted = [...records].sort(
      (a, b) => (a.user_id === me ? 0 : 1) - (b.user_id === me ? 0 : 1) || time(a) - time(b),
    )
    const chip: ReactionChip = {
      emoji,
      count: records.length,
      includesMe: records.some((r) => r.user_id === me),
      userIds: sorted.map((r) => r.user_id),
      showsAvatars: records.length <= AVATAR_LIMIT,
    }
    return { chip, first: Math.min(...records.map(time)), offset }
  })
  chips.sort((l, r) => r.chip.count - l.chip.count || l.first - r.first || l.offset - r.offset)
  return chips.map((c) => c.chip)
}

export function reactionCapsules(chips: ReactionChip[], limit: number): { shown: ReactionChip[]; hidden: number } {
  const shown = chips.slice(0, Math.max(limit, 0))
  return { shown, hidden: chips.length - shown.length }
}

/** What a click on a chip does (Telegram style): `true` takes my reaction with its emoji off, `false` puts it
 * on, `null` opens the « Réactions » list instead, where the message takes no reaction (deleted, system line,
 * not sent yet: `message` null). A long press or a right click always opens the list. Cases shared with the
 * iPhone and Android: contract/cases/reaction_capsule_tap.json. */
export function chipTapRemoves(
  message: { kind: string; deleted_at: string | null } | null,
  chip: Pick<ReactionChip, 'includesMe'>,
): boolean | null {
  if (!message || message.deleted_at || message.kind === 'system') return null
  return chip.includesMe
}

export interface ReactionFilter {
  /** null: « Toutes ». */
  emoji: string | null
  count: number
}

/** « Toutes » (every reaction), then one filter per emoji in the chips' order. */
export function reactionFilters(chips: ReactionChip[]): ReactionFilter[] {
  return [{ emoji: null, count: chips.reduce((sum, c) => sum + c.count, 0) }, ...chips.map((c) => ({ emoji: c.emoji, count: c.count }))]
}

export interface ReactionEntry {
  userId: string
  emoji: string
  isMine: boolean
}

/** My reactions first, then everyone's by reaction time; `emoji` null for all of them. */
export function reactionEntries(reactions: ReactionInput[], me: string, emoji: string | null): ReactionEntry[] {
  const time = (r: ReactionInput) => Date.parse(r.created_at)
  return reactions
    .filter((r) => emoji === null || r.emoji === emoji)
    .sort((a, b) => (a.user_id === me ? 0 : 1) - (b.user_id === me ? 0 : 1) || time(a) - time(b))
    .map((r) => ({ userId: r.user_id, emoji: r.emoji, isMine: r.user_id === me }))
}
