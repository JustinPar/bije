// My settings, the same on every device (`GET /settings`): their defaults, « Afficher les styles des autres »
// resolved for one conversation (two levels: my choice there, then my general one), and the key where this
// browser kept that setting before (#32), forgotten once the server's settings are known.

import type { Settings, SettingsResp, Uuid } from '../api/types'

/** A new account's settings; they also apply while the server's are unknown (not loaded, older server). */
export const DEFAULT_SETTINGS: Readonly<Settings> = { show_others_styles: false, conversations: [] }

/** The `localStorage` key that held « Afficher les styles des autres » when it was this browser's only. */
export const LEGACY_SHOW_OTHERS_KEY = 'showOthersMessageStyles'

/** The server's answer, with no choice per conversation when it is older than them (the field is absent). */
export function normalizedSettings(server: SettingsResp): Settings {
  return { ...server, conversations: server.conversations ?? [] }
}

/** My choice for this conversation; null: none, the general one applies. */
export function conversationShowOthersStyles(settings: Settings | null, conversationId: Uuid): boolean | null {
  return settings?.conversations.find((c) => c.conversation_id === conversationId)?.show_others_styles ?? null
}

/** Whether other people's bubbles keep their style in this conversation: my choice there, else my general one. */
export function showOthersStylesIn(settings: Settings | null, conversationId: Uuid): boolean {
  return conversationShowOthersStyles(settings, conversationId) ?? (settings ?? DEFAULT_SETTINGS).show_others_styles
}

/** The settings with my choice for this conversation set, or removed (null). */
export function withConversationShowOthersStyles(settings: Settings, conversationId: Uuid, show: boolean | null): Settings {
  const others = settings.conversations.filter((c) => c.conversation_id !== conversationId)
  return { ...settings, conversations: show === null ? others : [...others, { conversation_id: conversationId, show_others_styles: show }] }
}

/** The three choices of « Styles des autres » in a conversation's infos; `general` removes mine. */
export type OthersStylesChoice = 'general' | 'shown' | 'hidden'

export const OTHERS_STYLES_VALUE: Readonly<Record<OthersStylesChoice, boolean | null>> = { general: null, shown: true, hidden: false }

export function othersStylesChoice(settings: Settings | null, conversationId: Uuid): OthersStylesChoice {
  const mine = conversationShowOthersStyles(settings, conversationId)
  return mine === null ? 'general' : mine ? 'shown' : 'hidden'
}

/** The choices in their order; the first one says what the general setting gives. */
export function othersStylesOptions(general: boolean): { choice: OthersStylesChoice; label: string }[] {
  return [
    { choice: 'general', label: `Comme dans Réglages (${general ? 'affichés' : 'masqués'})` },
    { choice: 'shown', label: 'Affichés' },
    { choice: 'hidden', label: 'Masqués' },
  ]
}
