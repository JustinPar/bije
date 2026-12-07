// Conversation titles, initials and author name colours (port of Queries.titleAndAvatar,
// AvatarView.initials and BijeKit's AuthorColor.swift).

export const BOT_USER_ID = '00000000-0000-4000-8000-000000000001'

/** The server's own account « bije_app » (#213); apps recognise it by `kind`, not by this id. */
export const BIJE_APP_USER_ID = '00000000-0000-4000-8000-000000000100'

/** The system account (`kind == "system"`): signs the server's messages, never offered nor mentioned, « Bije » tag. */
export function isSystem(user: { kind?: string } | null | undefined): boolean {
  return user?.kind === 'system'
}

/** Group: its title or « Groupe ». Direct: the other member's name (the bot's too), else « Conversation ». */
export function conversationTitle(conv: { kind: 'direct' | 'group'; title: string | null }, otherNames: string[]): string {
  if (conv.kind === 'group') return conv.title ?? 'Groupe'
  return otherNames[0] ?? 'Conversation'
}

/** « Toi » (contract/cases/self_conversation.json): its title, and the subtitle of its row in Nouvelle conversation. */
export const SELF_TITLE = 'Toi'
export const SELF_SUBTITLE = 'Notes et rappels perso'

/** A direct conversation whose only member is me: the conversation with oneself, « Toi ». */
export function isSelfConversation(kind: 'direct' | 'group', memberIds: readonly string[], me: string): boolean {
  return kind === 'direct' && memberIds.length === 1 && memberIds[0] === me
}

const graphemes = new Intl.Segmenter('fr', { granularity: 'grapheme' })

/** First letter of the first two words, uppercased; « ? » when there is none. */
export function initials(name: string): string {
  const letters = name
    .split(' ')
    .filter((w) => w !== '')
    .slice(0, 2)
    .map((w) => graphemes.segment(w)[Symbol.iterator]().next().value?.segment ?? '')
    .join('')
  return letters === '' ? '?' : letters.toUpperCase()
}

/** 8 pairs readable as text on the screen background (light: on white, dark: on black, WCAG AA). */
export const AUTHOR_COLORS: readonly { light: string; dark: string }[] = [
  { light: '#C62828', dark: '#FF8A80' }, // red
  { light: '#B45309', dark: '#FFB74D' }, // orange
  { light: '#2E7D32', dark: '#81C784' }, // green
  { light: '#00796B', dark: '#4DB6AC' }, // teal
  { light: '#1565C0', dark: '#64B5F6' }, // blue
  { light: '#4527A0', dark: '#9FA8DA' }, // indigo
  { light: '#8E24AA', dark: '#CE93D8' }, // purple
  { light: '#AD1457', dark: '#F48FB1' }, // pink
]

/** FNV-1a 32-bit hash of the lowercased id's UTF-8 bytes, modulo the palette size. */
export function authorColorIndex(userId: string): number {
  let hash = 2166136261
  for (const byte of new TextEncoder().encode(userId.toLowerCase())) {
    hash ^= byte
    hash = Math.imul(hash, 16777619) >>> 0
  }
  return hash % AUTHOR_COLORS.length
}

export function authorColor(userId: string): { light: string; dark: string } {
  return AUTHOR_COLORS[authorColorIndex(userId)]
}
