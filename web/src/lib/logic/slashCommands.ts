// The « / » commands (#267, #285, #319, docs/superpowers/specs/2026-10-21-slash-commands-design.md): the list comes
// from `GET /commands`; the server runs its own commands from the text sent, the app opens its shortcuts (`kind: 'app'`)
// and sends `/rappel` and `/rappelperso` to `POST …/reminders`; `/traduire` and `/reecrire` go as a text message.
// Same rules as BijeKit's `SlashCommands` and the Android kit; shared cases: contract/cases/commands.json.

import type { Message, SlashCommand, Uuid } from '../api/types'
import { AI_NOT_ALLOWED } from './aiConsent'

/** The shortcuts this app knows how to open: any other `app` command is hidden. */
export const SHORTCUTS = ['sondage', 'bijou'] as const
export type Shortcut = (typeof SHORTCUTS)[number]

/** The reminders the app sends to `POST …/reminders` (#285), with no message in the conversation. */
export const HIDDEN_REMINDERS = ['rappel', 'rappelperso'] as const
export type HiddenReminder = (typeof HIDDEN_REMINDERS)[number]

/** The translations (docs/superpowers/specs/2026-11-04-translate-command-design.md): sent as a text message. */
export const TRANSLATIONS = ['traduire', 'reecrire'] as const

/** The reminders and the translations: a command only at the very start of the text. */
const START_ONLY = ['rappel', 'rappelperso', 'rappelatous', ...TRANSLATIONS]

/** The names and their aliases, when no list is given (the shared cases, an older server). */
const KNOWN_NAMES: Pick<SlashCommand, 'name' | 'aliases'>[] = [
  { name: 'qui' }, { name: 'rappel', aliases: ['remind'] }, { name: 'rappelperso' }, { name: 'rappelatous' },
  { name: 'traduire', aliases: ['translate'] }, { name: 'reecrire', aliases: ['réécrire', 'rewrite'] }, { name: 'sondage' }, { name: 'bijou' },
]

/** The `app` commands this app handles. */
const APP_COMMANDS: readonly string[] = [...SHORTCUTS, 'rappelperso']

/** The commands the app shows and knows: the server's, without the `app` ones it cannot open. */
export function shownCommands(commands: SlashCommand[]): SlashCommand[] {
  return commands.filter((c) => c.kind === 'server' || APP_COMMANDS.includes(c.name))
}

function knownCommands(commands?: SlashCommand[]): Pick<SlashCommand, 'name' | 'aliases'>[] {
  // The shortcuts open without the server's list too (an older server, a list not loaded yet).
  return [...(commands ? shownCommands(commands) : KNOWN_NAMES), ...SHORTCUTS.map((name) => ({ name }))]
}

/**
 * The first command in `text` (#319): « / » and a known name or alias (any case) at the start or after whitespace,
 * then whitespace or the end; the reminders and the translations only at the very start. `arg` is the text without the command (and the
 * whitespace after it, or before it when it ends the text), trimmed. Null for an ordinary message (« /quiz »,
 * « /etc/hosts », « 10/11 »).
 */
export function parseCommand(text: string, commands?: SlashCommand[]): { name: string; arg: string } | null {
  const known = knownCommands(commands)
  const pattern = /(^|\s)\/(\S+)/g
  for (let match = pattern.exec(text); match; match = pattern.exec(text)) {
    const start = match.index + match[1].length
    const typed = match[2].toLowerCase()
    // An alias (« /remind ») stands for its command's name.
    const command = known.find((c) => c.name === typed || (c.aliases ?? []).includes(typed))
    if (!command || (start > 0 && START_ONLY.includes(command.name))) continue
    const end = start + 1 + match[2].length
    const before = text.slice(0, start)
    const after = text.slice(end).trimStart()
    return { name: command.name, arg: (after === '' ? before : before + after).trim() }
  }
  return null
}

/** The « / » word the caret ends (the end of `text`): its anchor and what follows « / », or null. */
export function commandQuery(text: string): { anchor: number; prefix: string } | null {
  const match = /(^|\s)\/(\S*)$/.exec(text)
  return match ? { anchor: match.index + match[1].length, prefix: match[2] } : null
}

/**
 * The menu's rows (#319): the word at the caret starts with « / » (at the start or after whitespace), no whitespace
 * yet, the names starting with what follows (never an alias); after the start of the text, without the reminders.
 */
export function commandMenu(text: string, commands: SlashCommand[]): SlashCommand[] {
  const query = commandQuery(text)
  if (!query) return []
  const prefix = query.prefix.toLowerCase()
  return shownCommands(commands).filter((c) => c.name.startsWith(prefix) && (query.anchor === 0 || !START_ONLY.includes(c.name)))
}

/** The text once a row of the menu is chosen: the « / » word becomes `/name `. */
export function completeCommand(text: string, name: string): string {
  const query = commandQuery(text)
  return query ? `${text.slice(0, query.anchor)}/${name} ` : text
}

/** Whether the command is a reminder the app sends to `POST …/reminders`. */
export function isHiddenReminder(command: { name: string } | null): command is { name: HiddenReminder; arg: string } {
  return !!command && (HIDDEN_REMINDERS as readonly string[]).includes(command.name)
}

/** Whether the command opens a screen of the app instead of being sent. */
export function isShortcut(command: { name: string } | null): command is { name: Shortcut; arg: string } {
  return !!command && (SHORTCUTS as readonly string[]).includes(command.name)
}

/** Whether the text is « /traduire … » or « /reecrire … » (or an alias), which the AI answers. */
export function isTranslation(text: string, commands?: SlashCommand[]): boolean {
  const command = parseCommand(text, commands)
  return !!command && (TRANSLATIONS as readonly string[]).includes(command.name)
}

/** The server's message when 50 reminders already wait (#267). */
export const TOO_MANY_REMINDERS = 'too many pending reminders'
/** The server's message for « /traduire klingon … ». */
export const UNKNOWN_LANGUAGE = 'unknown language'
/** A translation the AI could not make (503 `ai_unavailable`, 504 `ai_timeout`). */
export const TRANSLATION_UNAVAILABLE = 'Traduction impossible pour l’instant, réessaie plus tard'

/**
 * The message a refused command answered, put back as the field's reply with its text: « /traduire » in reply, sent
 * again without it, would be incomplete. Null when it answered nothing, or the message is gone or deleted.
 */
export function refusedReplyTarget(replyToId: Uuid | null, messages: Message[]): Message | null {
  if (!replyToId) return null
  return messages.find((m) => m.id === replyToId && !m.deleted_at) ?? null
}

/**
 * The message for a command the server refused: « Commande incomplète : /rappel <délai> <texte> », the reminders'
 * limit, an unknown language, or a translation the AI could not (503, 504) or may not (403) make. `serverMessage` is the error's
 * message, `status` its HTTP status.
 */
export function refusedCommand(text: string, commands: SlashCommand[], serverMessage = '', status = 400): string | null {
  const command = parseCommand(text, commands)
  const translation = !!command && (TRANSLATIONS as readonly string[]).includes(command.name)
  if (translation && (status === 503 || status === 504)) return TRANSLATION_UNAVAILABLE
  // The only 403 passed on: `ai_cloud_disabled`.
  if (translation && status === 403) return AI_NOT_ALLOWED
  if (status !== 400) return null
  if (command?.name.startsWith('rappel') && serverMessage === TOO_MANY_REMINDERS) return 'Tu as déjà 50 rappels en attente.'
  if (translation && serverMessage === UNKNOWN_LANGUAGE) return `Langue inconnue. Exemple : /${command!.name} anglais <texte>`
  if (translation && serverMessage.includes('nothing to translate')) return 'Rien à traduire dans ce message'
  if (translation && serverMessage.includes('already in')) return 'Ce message est déjà dans cette langue'
  const known = command && commands.find((c) => c.name === command.name)
  if (!known) return null
  return `Commande incomplète : /${known.name}${known.usage ? ` ${known.usage}` : ''}`
}
