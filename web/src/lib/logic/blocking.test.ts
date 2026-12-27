import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { Message, User } from '../api/types'
import { blockConfirmation, blockError, blockedIds, BLOCK_TEXT, canBlock, composerBlock, hidesMessage, sendRefusedByBlock, visibleReactions, withoutBlocked, youBlocked } from './blocking'

const user = (id: string, fields: Partial<User> = {}): User => ({ id, display_name: id, avatar_media_id: null, kind: 'human', ...fields })
const message = (fields: Partial<Message>): Message => ({
  id: 'm', conversation_id: 'c', seq: 1, author_id: 'max', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-12-26T10:00:00Z', edited_at: null, deleted_at: null, ...fields,
})

describe('blockedIds', () => {
  it('reads my settings; none before they load or from an older server', () => {
    expect([...blockedIds({ blocked_user_ids: ['max', 'lea'] })]).toEqual(['max', 'lea'])
    expect(blockedIds({}).size).toBe(0)
    expect(blockedIds(null).size).toBe(0)
  })
})

describe('canBlock', () => {
  it('a person who is not me only: never the AI, a persona, bije_app, a deleted account', () => {
    expect(canBlock(user('max'), 'me')).toBe(true)
    expect(canBlock(user('me'), 'me')).toBe(false)
    expect(canBlock(user('ia', { kind: 'bot' }), 'me')).toBe(false)
    expect(canBlock(user('bije', { kind: 'system' }), 'me')).toBe(false)
    expect(canBlock(user('gone', { deleted: true }), 'me')).toBe(false)
    expect(canBlock(undefined, 'me')).toBe(false)
  })
})

describe('hidesMessage', () => {
  const blocked = new Set(['max'])
  it('hides the message of a person I blocked in a group, until shown once', () => {
    expect(hidesMessage(message({}), blocked, true, new Set())).toBe(true)
    expect(hidesMessage(message({}), blocked, true, new Set(['m']))).toBe(false)
  })
  it('shows everything else: someone else, a direct conversation, a system line, a deleted message', () => {
    expect(hidesMessage(message({ author_id: 'lea' }), blocked, true, new Set())).toBe(false)
    expect(hidesMessage(message({}), blocked, false, new Set())).toBe(false)
    expect(hidesMessage(message({ kind: 'system' }), blocked, true, new Set())).toBe(false)
    expect(hidesMessage(message({ deleted_at: '2026-12-26T10:01:00Z' }), blocked, true, new Set())).toBe(false)
  })
})

describe('visibleReactions and withoutBlocked', () => {
  it('leaves out the reactions and the people I blocked', () => {
    const reactions = [{ user_id: 'max', emoji: '👍' }, { user_id: 'lea', emoji: '❤️' }]
    expect(visibleReactions(reactions, new Set(['max']))).toEqual([{ user_id: 'lea', emoji: '❤️' }])
    expect(visibleReactions(reactions, new Set())).toBe(reactions)
    expect(withoutBlocked([user('max'), user('lea')], new Set(['max'])).map((u) => u.id)).toEqual(['lea'])
  })
})

describe('composerBlock', () => {
  const max = user('max', { display_name: 'Max' })
  it('a direct conversation with someone I blocked: « Tu as bloqué Max. » and « Débloquer »', () => {
    expect(composerBlock('direct', max, new Set(['max']), false)).toEqual({ kind: 'iBlocked', userId: 'max', text: youBlocked('Max') })
    expect(youBlocked('Max')).toBe('Tu as bloqué Max.')
  })
  it('a send refused `blocked` without a block of mine: « Tu ne peux pas écrire dans cette conversation. »', () => {
    expect(composerBlock('direct', max, new Set(), true)).toEqual({ kind: 'cannotWrite', text: BLOCK_TEXT.cannotWrite })
  })
  it('a block of mine wins over a refusal: « Tu as bloqué Max. » only', () => {
    expect(composerBlock('direct', max, new Set(['max']), true).kind).toBe('iBlocked')
  })
  it('open otherwise; in a group, only a refusal of the server says anything', () => {
    expect(composerBlock('direct', max, new Set(), false)).toEqual({ kind: 'open' })
    expect(composerBlock('group', undefined, new Set(['max']), false)).toEqual({ kind: 'open' })
    expect(composerBlock('group', undefined, new Set(['max']), true)).toEqual({ kind: 'cannotWrite', text: BLOCK_TEXT.cannotWrite })
    expect(composerBlock('direct', undefined, new Set(['max']), false)).toEqual({ kind: 'open' })
  })
})

describe('sendRefusedByBlock', () => {
  it('a 403 `blocked` only', () => {
    expect(sendRefusedByBlock(new ApiError(403, 'blocked', 'blocked'))).toBe(true)
    expect(sendRefusedByBlock(new ApiError(403, 'not_member', 'no'))).toBe(false)
    expect(sendRefusedByBlock(new Error('x'))).toBe(false)
  })
})

describe('blockError', () => {
  it('says what went wrong in French', () => {
    expect(blockError(new ApiError(0, 'network', ''), true)).toBe('Blocage impossible. Vérifie ta connexion internet.')
    expect(blockError(new ApiError(404, 'not_found', ''), false)).toBe('Déblocage impossible. Réessaie.')
    expect(blockError(new ApiError(400, 'bad_request', ''), true)).toBe('Cette personne ne peut pas être bloquée.')
  })
})

describe('blockConfirmation', () => {
  it('« Bloquer Max ? », the help of the settings, « Bloquer » and « Annuler »', () => {
    expect(blockConfirmation('Max')).toEqual({
      title: 'Bloquer Max ?',
      message: "Une personne bloquée ne peut plus t'écrire en privé ni t'ajouter à un groupe, et ses messages de groupe sont masqués. Elle n'est pas prévenue.",
      confirm: 'Bloquer', cancel: 'Annuler',
    })
  })
})
