import { describe, expect, it } from 'vitest'
import type { User } from '../api/types'
import { BIJE_APP_USER_ID, BOT_USER_ID } from './people'
import { ApiError } from '../api/client'
import { addableUsers, canCreateGroup, directory, groupActionError, groupTitleError, MAX_GROUP_TITLE } from './newConversation'

const user = (id: string, display_name: string, over: Partial<User> = {}): User => ({ id, display_name, avatar_media_id: null, kind: 'human', ...over })
const me = user('me', 'Gérard')
const users = [
  user('t', 'tom'), me, user('l', 'Léa'), user(BOT_USER_ID, 'ia', { kind: 'bot' }), user('v', 'venAIr', { kind: 'bot' }),
  user('x', 'Compte supprimé', { deleted: true }), user('a', 'Anne'), user(BIJE_APP_USER_ID, 'bije_app', { kind: 'system' }),
]

// Queries.directory: never me, a deleted account nor the system account (#213); ia first, then the other AIs, then people by name.
describe('directory', () => {
  it('lists the AIs first, then the people by name', () => {
    expect(directory(users, 'me', 'group').map((u) => u.id)).toEqual([BOT_USER_ID, 'v', 'a', 'l', 't'])
  })
  it('offers only people for a direct message (the server refuses the AI there)', () => {
    expect(directory(users, 'me', 'direct').map((u) => u.id)).toEqual(['a', 'l', 't'])
  })
  it('never offers the system account bije_app, nor to add it (#213)', () => {
    expect(addableUsers(users, 'me', new Set(['t'])).map((u) => u.id)).toEqual([BOT_USER_ID, 'v', 'a', 'l'])
  })
  it('leaves out the people I blocked (#3)', () => {
    expect(directory(users, 'me', 'direct', new Set(['l'])).map((u) => u.id)).toEqual(['a', 't'])
    expect(addableUsers(users, 'me', new Set(['t']), new Set(['a'])).map((u) => u.id)).toEqual([BOT_USER_ID, 'v', 'l'])
  })
})

describe('canCreateGroup', () => {
  it('needs a name, and someone else unless the group is public', () => {
    expect(canCreateGroup('Famille', 1, false)).toBe(true)
    expect(canCreateGroup('  ', 1, false)).toBe(false)
    expect(canCreateGroup('Famille', 0, false)).toBe(false)
    expect(canCreateGroup('Famille', 0, true)).toBe(true)
  })
  it('refuses a name over the server’s limit', () => {
    expect(canCreateGroup('x'.repeat(MAX_GROUP_TITLE), 1, false)).toBe(true)
    expect(canCreateGroup('x'.repeat(MAX_GROUP_TITLE + 1), 1, false)).toBe(false)
  })
})

describe('groupTitleError', () => {
  it('says what is wrong with a group name', () => {
    expect(groupTitleError('Famille')).toBeNull()
    expect(groupTitleError('   ')).toBe('Choisis un nom pour le groupe.')
    expect(groupTitleError('x'.repeat(81))).toBe('80 caractères maximum pour le nom du groupe.')
    expect(groupTitleError('😀'.repeat(80))).toBeNull()
  })
})

describe('groupActionError', () => {
  it('an addition refused because the person blocked me (#3)', () => {
    expect(groupActionError(new ApiError(403, 'blocked', 'x'), 'add')).toBe('Tu ne peux pas ajouter cette personne.')
  })
  it('maps errors to French messages', () => {
    expect(groupActionError(new ApiError(0, 'network', 'x'), 'create')).toBe('Création impossible. Vérifie ta connexion internet.')
    expect(groupActionError(new ApiError(403, 'not_admin', 'x'), 'rename')).toBe('Seuls les admins du groupe peuvent le faire.')
    expect(groupActionError(new ApiError(400, 'media_invalid', 'x'), 'photo')).toBe('Cette image n’est pas prise en charge.')
    expect(groupActionError(new ApiError(400, 'bad_request', 'x'), 'emoji')).toBe('Emoji impossible à enregistrer. Réessaie.')
    expect(groupActionError(new Error('Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.'), 'emoji'))
      .toBe('Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.')
    expect(groupActionError(new ApiError(500, 'internal', 'x'), 'add')).toBe('Ajout impossible. Réessaie.')
    expect(groupActionError(new Error('x'), 'mute')).toBe('Sourdine impossible à changer. Réessaie.')
  })
})

describe('addableUsers', () => {
  it('offers everyone of the directory who is not a member yet', () => {
    expect(addableUsers(users, 'me', new Set(['me', 't', BOT_USER_ID])).map((u) => u.id)).toEqual(['v', 'a', 'l'])
  })
})
