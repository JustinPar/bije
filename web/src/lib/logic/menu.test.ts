import { describe, expect, it } from 'vitest'
import type { Message } from '../api/types'
import { canSaveEdit, menuActions, savedPhotoName } from './menu'

const message = (fields: Partial<Message>): Message => ({
  id: 'm', conversation_id: 'c', seq: 1, author_id: 'me', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-10-06T10:00:00Z', edited_at: null, deleted_at: null, ...fields,
})

describe('menuActions', () => {
  it('ends an open poll for its author or a group admin, never edits or copies it', () => {
    const poll = { question: 'Où ?', multiple: false, anonymous: false, allow_add: false, closes_at: null, closed_at: null, voter_count: 0, options: [] }
    const mine = menuActions(message({ kind: 'poll', poll }), 'me')!
    expect([mine.closePoll, mine.edit, mine.copy]).toEqual([true, false, false])
    expect(menuActions(message({ kind: 'poll', poll, author_id: 'tom' }), 'me')!.closePoll).toBe(false)
    expect(menuActions(message({ kind: 'poll', poll, author_id: 'tom' }), 'me', false, true)!.closePoll).toBe(true)
    expect(menuActions(message({ kind: 'poll', poll: { ...poll, closed_at: '2026-10-17T10:00:00Z' } }), 'me')!.closePoll).toBe(false)
  })
  it('leaves « Qui a lu » out of the conversation with myself (« Toi »)', () => {
    expect(menuActions(message({}), 'me')!.readBy).toBe(true)
    expect(menuActions(message({}), 'me', false, false, false, true)!.readBy).toBe(false)
  })
  it("a Bijou's card: reactions, reply and deletion, never edited or copied (its body is the fallback text)", () => {
    const mine = menuActions(message({ kind: 'bijou', body: '💎 Bijou : Les 30 ans de Rob' }), 'me')!
    expect([mine.react, mine.reply, mine.delete, mine.edit, mine.copy]).toEqual([true, true, true, false, false])
  })
  it('offers everything on my text', () => {
    expect(menuActions(message({}), 'me')).toEqual({ react: true, reply: true, copy: true, readBy: true, save: false, saveFile: false, edit: true, delete: true, closePoll: false, translate: true, hideTranslation: false, report: false })
  })
  it('offers reactions, reply, copy and « Qui a lu » on the message of someone else', () => {
    expect(menuActions(message({ author_id: 'tom' }), 'me')).toEqual({ react: true, reply: true, copy: true, readBy: true, save: false, saveFile: false, edit: false, delete: false, closePoll: false, translate: true, hideTranslation: false, report: true })
  })
  it('has nothing to copy on a photo without caption', () => {
    expect(menuActions(message({ kind: 'image', body: '' }), 'me')?.copy).toBe(false)
    expect(menuActions(message({ kind: 'image', body: '' }), 'me')?.edit).toBe(true)
  })
  it('saves an uploaded photo only', () => {
    expect(menuActions(message({ kind: 'image', media_id: 'p1' }), 'me')?.save).toBe(true)
    expect(menuActions(message({ kind: 'image', media_id: null }), 'me')?.save).toBe(false)
  })
  it('no longer offers to save a photo already saved in this browser', () => {
    const photo = message({ kind: 'image', media_id: 'p1', author_id: 'tom' })
    expect(menuActions(photo, 'me', false, false, true)?.save).toBe(false)
    expect(menuActions(photo, 'me', false, false, false)?.save).toBe(true)
  })
  it('saves and edits the caption of an uploaded file', () => {
    const file = { name: 'rapport.pdf', size: 1_234_567, mime: 'application/pdf' }
    expect(menuActions(message({ kind: 'file', body: '', media_id: 'f1', file }), 'me')).toEqual(
      { react: true, reply: true, copy: false, readBy: true, save: false, saveFile: true, edit: true, delete: true, closePoll: false, translate: false, hideTranslation: false, report: false })
    expect(menuActions(message({ kind: 'file', media_id: 'f1', file, author_id: 'tom' }), 'me')?.saveFile).toBe(true)
    expect(menuActions(message({ kind: 'file', media_id: null, file }), 'me')?.saveFile).toBe(false)
    expect(menuActions(message({ kind: 'file', media_id: 'f1', file: null }), 'me')?.saveFile).toBe(false)
  })
  it('edits the caption of my video, saves it from the viewer only', () => {
    const video = { duration_ms: 42_000, width: 720, height: 1280, size: 1, mime: 'video/mp4', poster: true }
    expect(menuActions(message({ kind: 'video', body: '', media_id: 'v1', video }), 'me')).toEqual(
      { react: true, reply: true, copy: false, readBy: true, save: false, saveFile: false, edit: true, delete: true, closePoll: false, translate: false, hideTranslation: false, report: false })
    expect(menuActions(message({ kind: 'video', media_id: 'v1', video, author_id: 'tom' }), 'me')?.edit).toBe(false)
  })
  it('offers no « Modifier » while the composer holds a voice take', () => {
    expect(menuActions(message({}), 'me', true)).toEqual({ react: true, reply: true, copy: true, readBy: true, save: false, saveFile: false, edit: false, delete: true, closePoll: false, translate: true, hideTranslation: false, report: false })
    expect(menuActions(message({ kind: 'image', body: '' }), 'me', true)?.edit).toBe(false)
  })
  it("« Signaler »: anyone else's message, the AI's and bije_app's too, never mine (#3)", () => {
    expect(menuActions(message({ author_id: 'ia' }), 'me')?.report).toBe(true)
    expect(menuActions(message({ kind: 'poll', author_id: 'tom', poll: { question: 'Où ?', multiple: false, anonymous: false, allow_add: false, closes_at: null, closed_at: null, voter_count: 0, options: [] } }), 'me')?.report).toBe(true)
    expect(menuActions(message({}), 'me')?.report).toBe(false)
  })
  it('has no menu on deleted, system or unsent messages', () => {
    expect(menuActions(message({ deleted_at: '2026-10-06T10:01:00Z' }), 'me')).toBeNull()
    expect(menuActions(message({ kind: 'system' }), 'me')).toBeNull()
    expect(menuActions(null, 'me')).toBeNull()
  })
})

describe('canSaveEdit', () => {
  it('needs text for a text, not for a caption', () => {
    expect(canSaveEdit('text', '  ')).toBe(false)
    expect(canSaveEdit('text', 'ok')).toBe(true)
    expect(canSaveEdit('image', '')).toBe(true)
    expect(canSaveEdit('file', '')).toBe(true)
    expect(canSaveEdit('video', '')).toBe(true)
  })
})

describe('savedPhotoName gif', () => {
  it('names a saved GIF after its type', () => {
    const date = new Date(2026, 9, 12, 16, 30, 5)
    expect(savedPhotoName(date, 'image/gif')).toBe('Bije-2026-10-12-163005.gif')
    expect(savedPhotoName(date, 'image/webp')).toBe('Bije-2026-10-12-163005.webp')
    expect(savedPhotoName(date, null)).toBe('Bije-2026-10-12-163005.jpg')
  })
})

describe('savedPhotoName', () => {
  it('names the file after the local date, padded', () => {
    expect(savedPhotoName(new Date(2026, 9, 12, 16, 30, 5))).toBe('Bije-2026-10-12-163005.jpg')
    expect(savedPhotoName(new Date(2026, 0, 2, 3, 3, 4))).toBe('Bije-2026-01-02-030304.jpg')
  })
})

describe('menuActions, private translation', () => {
  it('offers « Traduire » on a message with words, mine too, and « Masquer la traduction » once translated', () => {
    expect(menuActions(message({ author_id: 'tom' }), 'me')?.translate).toBe(true)
    const translated = menuActions(message({}), 'me', false, false, false, false, true)
    expect(translated?.translate).toBe(false)
    expect(translated?.hideTranslation).toBe(true)
  })

  it('offers nothing to translate on a poll or an empty caption', () => {
    expect(menuActions(message({ kind: 'poll' }), 'me')?.translate).toBe(false)
    expect(menuActions(message({ kind: 'image', body: '', media_id: 'p' }), 'me')?.translate).toBe(false)
  })
})
