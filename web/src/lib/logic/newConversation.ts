import { ApiError } from '../api/client'
import type { User, Uuid } from '../api/types'
import { BOT_USER_ID, isSystem } from './people'

// « Nouvelle conversation » and « Ajouter un membre » (port of NewConversationView and Queries.directory).

/** The server's limit on a group's name, after trimming. */
export const MAX_GROUP_TITLE = 80

/**
 * The people I can write to or add: never me, a deleted account nor the system account (#213); ia first, the other AIs next,
 * then everyone by name. A direct message offers no AI (the server refuses it there). Nor the people I blocked (#3).
 */
export function directory(users: User[], me: Uuid, kind: 'direct' | 'group', blocked: ReadonlySet<Uuid> = new Set()): User[] {
  const rank = (u: User) => (u.id === BOT_USER_ID ? 0 : u.kind === 'bot' ? 1 : 2)
  return users
    .filter((u) => u.id !== me && !u.deleted && !isSystem(u) && !blocked.has(u.id) && (kind === 'group' || u.kind !== 'bot'))
    .sort((a, b) => rank(a) - rank(b) || a.display_name.toLowerCase().localeCompare(b.display_name.toLowerCase(), 'fr'))
}

/** « Ajouter un membre »: the directory without the members. */
export function addableUsers(users: User[], me: Uuid, memberIds: Set<Uuid>, blocked: ReadonlySet<Uuid> = new Set()): User[] {
  return directory(users, me, 'group', blocked).filter((u) => !memberIds.has(u.id))
}

/** What is wrong with a group's name, null when it is fine. */
export function groupTitleError(title: string): string | null {
  const trimmed = title.trim()
  if (trimmed === '') return 'Choisis un nom pour le groupe.'
  if ([...trimmed].length > MAX_GROUP_TITLE) return `${MAX_GROUP_TITLE} caractères maximum pour le nom du groupe.`
  return null
}

/** « Créer »: a group needs a name, and someone else unless it is public (others will join it). */
export function canCreateGroup(title: string, memberCount: number, isPublic: boolean): boolean {
  return groupTitleError(title) === null && (memberCount > 0 || isPublic)
}

/** French message for a refused creation, rename, photo or addition. */
export function groupActionError(e: unknown, action: 'create' | 'rename' | 'photo' | 'emoji' | 'add' | 'mute' | 'save'): string {
  const what = {
    create: 'Création impossible',
    rename: 'Renommage impossible',
    photo: 'Photo impossible à enregistrer',
    emoji: 'Emoji impossible à enregistrer',
    add: 'Ajout impossible',
    mute: 'Sourdine impossible à changer',
    save: 'Enregistrement impossible',
  }[action]
  if (e instanceof ApiError) {
    if (e.status === 0) return `${what}. Vérifie ta connexion internet.`
    if (e.code === 'not_admin') return 'Seuls les admins du groupe peuvent le faire.'
    if (e.code === 'blocked') return 'Tu ne peux pas ajouter cette personne.'
    if (e.code === 'media_invalid') return 'Cette image n’est pas prise en charge.'
    if (e.code === 'media_too_large') return 'Cette image est trop lourde (20 Mo au plus).'
  }
  // A server older than the setting (the group emoji).
  if (e instanceof Error && e.message.startsWith('Le serveur ne gère pas')) return e.message
  return `${what}. Réessaie.`
}
