// The long-press emoji row (port of QuickReactions.resolve). Four levels, most specific first: my
// list for this conversation, the group's list, my general list, the built-in emojis. An empty
// list counts as absent.

export const BUILT_IN_QUICK_REACTIONS: readonly string[] = ['👍', '❤️', '😂', '😮', '😢', '🙏']

export const MAX_QUICK_REACTIONS = 8

export function resolveQuickReactions(levels: {
  mineInConversation?: string[] | null
  group?: string[] | null
  mine?: string[] | null
}): string[] {
  for (const list of [levels.mineInConversation, levels.group, levels.mine]) {
    if (list && list.length > 0) return list
  }
  return [...BUILT_IN_QUICK_REACTIONS]
}

/** The server limit on one reaction: at most 16 Unicode scalars. */
export const MAX_EMOJI_SCALARS = 16

const segmenter = new Intl.Segmenter(undefined, { granularity: 'grapheme' })

/**
 * One emoji character (EmojiInput.isEmoji): an emoji-presentation scalar (🙂, flags), or an emoji
 * scalar made graphic by what follows it (❤️ with VS16, keycaps, ZWJ sequences). Plain digits,
 * `#` and `©` are not.
 */
export function isEmoji(text: string): boolean {
  const parts = [...segmenter.segment(text)]
  if (parts.length !== 1) return false
  const scalars = [...text]
  if (scalars.length > MAX_EMOJI_SCALARS) return false
  if (/^\p{Emoji_Presentation}/u.test(scalars[0])) return true
  return /^\p{Emoji}/u.test(scalars[0]) && scalars.length > 1
}

/** A list ready to send: one emoji each, no repeat (the first wins), at most MAX_QUICK_REACTIONS. */
export function sanitizedQuickReactions(list: string[]): string[] {
  const out: string[] = []
  for (const emoji of list) if (!out.includes(emoji) && isEmoji(emoji)) out.push(emoji)
  return out.slice(0, MAX_QUICK_REACTIONS)
}

/** The list with `emoji` added at the end, unchanged when it is there already or full. */
export function addingQuickReaction(emoji: string, list: string[]): string[] {
  return list.includes(emoji) || list.length >= MAX_QUICK_REACTIONS ? list : [...list, emoji]
}

/** A list somebody can edit: my general list, my own list for one conversation, the group's (admins). */
export type QuickScope = 'mine' | 'mineIn' | 'group'

export type QuickSource = 'mineInConversation' | 'group' | 'mine' | 'builtIn'

export interface QuickResolved {
  emojis: string[]
  source: QuickSource
}

export interface QuickLevels {
  mineInConversation?: string[] | null
  group?: string[] | null
  mine?: string[] | null
}

/** What an editor shows for one scope (QuickReactions.EditState). */
export interface QuickEditState {
  /** The list set at this level, null when it has none. */
  own: string[] | null
  /** Its own list, or, while it has none, the list it would start from. Editing always starts from this. */
  shown: QuickResolved
  /** What a reset gives back: the level below. */
  fallback: QuickResolved
}

const present = (list: string[] | null | undefined) => (list && list.length > 0 ? list : null)

function resolved(levels: QuickLevels): QuickResolved {
  const here = present(levels.mineInConversation)
  if (here) return { emojis: here, source: 'mineInConversation' }
  const group = present(levels.group)
  if (group) return { emojis: group, source: 'group' }
  const mine = present(levels.mine)
  if (mine) return { emojis: mine, source: 'mine' }
  return { emojis: [...BUILT_IN_QUICK_REACTIONS], source: 'builtIn' }
}

const SCOPE_SOURCE: Record<QuickScope, QuickSource> = { mine: 'mine', mineIn: 'mineInConversation', group: 'group' }

/** For `group` the fallback is the list each member would then see, seen from my own general list. */
export function quickEditState(scope: QuickScope, levels: QuickLevels): QuickEditState {
  let own: string[] | null
  let below: QuickLevels
  switch (scope) {
    case 'mine':
      own = present(levels.mine)
      // The general list belongs to no conversation: only the built-in emojis are below it.
      below = {}
      break
    case 'mineIn':
      own = present(levels.mineInConversation)
      below = { ...levels, mineInConversation: null }
      break
    case 'group':
      own = present(levels.group)
      // Seen from the group, my own list for it is not what members get.
      below = { ...levels, group: null, mineInConversation: null }
      break
  }
  const fallback = resolved(below)
  return { own, shown: own ? { emojis: own, source: SCOPE_SOURCE[scope] } : fallback, fallback }
}

const APPLIES: Record<QuickSource, string> = {
  mineInConversation: 'ma liste pour cette conversation s’applique',
  group: 'la liste du groupe s’applique',
  mine: 'ma liste générale s’applique',
  builtIn: 'les emojis par défaut s’appliquent',
}

/** The editor's texts (QuickReactionsView). */
export function quickWording(scope: QuickScope, state: QuickEditState): { title: string; header: string; explanation: string; reset: string } {
  const has = state.own !== null
  switch (scope) {
    case 'mine':
      return {
        title: 'Mes réactions rapides',
        header: has ? 'Ma liste' : 'Emojis par défaut',
        explanation: 'S’applique à toutes tes conversations, sauf aux groupes dont un admin a choisi une liste et aux conversations où tu as choisi la tienne. Modifier la liste en crée une.',
        reset: 'Revenir aux emojis par défaut',
      }
    case 'mineIn':
      return {
        title: 'Mes réactions',
        header: has ? 'Ma liste pour cette conversation' : `Aucune liste à moi ici · ${APPLIES[state.shown.source]}`,
        explanation: 'Remplace, pour toi seul, la liste du groupe et ta liste générale dans cette conversation. Modifier la liste en crée une.',
        reset: state.fallback.source === 'group' ? 'Revenir à la liste du groupe'
          : state.fallback.source === 'mine' ? 'Revenir à ma liste générale' : 'Revenir aux emojis par défaut',
      }
    case 'group':
      return {
        title: 'Réactions du groupe',
        header: has ? 'Liste du groupe' : 'Aucune liste du groupe : chacun voit la sienne',
        explanation: 'Tous les membres voient ces emojis, sauf ceux qui ont choisi leur propre liste pour ce groupe. Modifier la liste en crée une.',
        reset: 'Retirer la liste du groupe',
      }
  }
}
