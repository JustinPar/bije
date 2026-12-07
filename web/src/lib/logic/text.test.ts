import { describe, expect, it } from 'vitest'
import { listPreview, memberCount, messagePreview, previewText, typingLine, viaAgentLabel } from './text'
import type { Message } from '../api/types'

// Ported from PresentationTests.swift and QueriesTests.swift (previews).
describe('viaAgentLabel', () => {
  it("names the author's AI, or mine", () => {
    expect(viaAgentLabel('Martin', false)).toBe('via l’IA de Martin')
    expect(viaAgentLabel('Martin', true)).toBe('via ton IA')
  })
})

describe('typingLine', () => {
  it('names who is typing', () => {
    expect(typingLine([], [])).toBeNull()
    expect(typingLine([], ['ia'])).toBe('ia réfléchit…')
    expect(typingLine([], ['iavener'])).toBe('iavener réfléchit…')
    expect(typingLine([], ['iada', 'ia'])).toBe('iada et ia réfléchissent…')
    expect(typingLine([], ['iada', 'ia', 'iapoete'])).toBe('Plusieurs IA réfléchissent…')
    expect(typingLine(['Léa'], [])).toBe('Léa écrit…')
    expect(typingLine(['Léa', 'Tom'], [])).toBe('Léa et Tom écrivent…')
    expect(typingLine(['Léa'], ['ia'])).toBe('Léa et ia écrivent…')
    expect(typingLine(['Léa', 'Tom', 'Max'], [])).toBe('Plusieurs personnes écrivent…')
  })
})

describe('previewText', () => {
  it('handles deleted, photo, system and Markdown messages', () => {
    expect(previewText('text', '', true)).toBe('Message supprimé')
    expect(previewText('image', '', false)).toBe('📷 Photo')
    expect(previewText('poll', '📊 Sondage : Où dîner ?\n• Pizza\n• Sushis\n(Mets Bije à jour pour voter.)', false)).toBe('📊 Où dîner ?')
    expect(previewText('bijou', '💎 Bijou : Les 30 ans de Rob\nSamedi 24 octobre à 21 h · Le Perchoir\n(Mets Bije à jour pour répondre.)', false)).toBe('💎 Les 30 ans de Rob')
    expect(previewText('image', 'La plage', false)).toBe('📷 La plage')
    expect(previewText('image', 'Trop drôle', false, null, null, true)).toBe('GIF')
    expect(previewText('image', '', true, null, null, true)).toBe('Message supprimé')
    expect(previewText('system', '**Léa** a rejoint', false)).toBe('**Léa** a rejoint')
    expect(previewText('text', 'c’est **gras**', false)).toBe('c’est gras')
  })
  it('previews a voice message with its length', () => {
    expect(previewText('voice', '', false, 42_000)).toBe('🎤 Message vocal (0:42)')
    expect(previewText('voice', '', false)).toBe('🎤 Message vocal')
    expect(previewText('voice', '', true, 42_000)).toBe('Message supprimé')
  })
  it('previews a file with its name, not its caption', () => {
    expect(previewText('file', 'Le compte rendu', false, null, 'rapport.pdf')).toBe('📎 rapport.pdf')
    expect(previewText('file', '', false)).toBe('📎 fichier')
    expect(previewText('file', '', true, null, 'rapport.pdf')).toBe('Message supprimé')
  })
  it('previews a video with its length, or its caption', () => {
    expect(previewText('video', '', false, 42_000)).toBe('🎬 Vidéo (0:42)')
    expect(previewText('video', 'Le premier pas de **Jules**', false, 42_000)).toBe('🎬 Le premier pas de Jules')
    expect(previewText('video', '', false)).toBe('🎬 Vidéo')
    expect(previewText('video', '', true, 42_000)).toBe('Message supprimé')
  })
  it('previews a message the server sent, a video by its length', () => {
    const base = { body: '', deleted_at: null, voice: null, file: null, image: null, video: null }
    const video = { duration_ms: 65_400, width: 0, height: 0, size: 1, mime: 'video/mp4', poster: false }
    expect(messagePreview({ ...base, kind: 'video', video })).toBe('🎬 Vidéo (1:05)')
    // An older server sends no `video`.
    expect(messagePreview({ ...base, kind: 'video', video: undefined } as Pick<Message, 'kind' | 'body' | 'deleted_at' | 'voice' | 'file' | 'image' | 'video'>)).toBe('🎬 Vidéo')
    expect(messagePreview({ ...base, kind: 'voice', voice: { duration_ms: 42_000, status: 'done', transcript: '', summary: null, audio_expired: false } })).toBe('🎤 Message vocal (0:42)')
    expect(messagePreview({ ...base, kind: 'file', file: { name: 'a.pdf', size: 1, mime: 'application/pdf' } })).toBe('📎 a.pdf')
    expect(messagePreview({ ...base, kind: 'image', deleted_at: '2026-11-12T10:00:00Z' })).toBe('Message supprimé')
  })
})

describe('listPreview', () => {
  it('prefixes mine and group authors', () => {
    expect(listPreview("J'arrive", { isMine: true, authorName: 'Moi', isGroup: true })).toBe("Toi : J'arrive")
    expect(listPreview('Ok', { isMine: false, authorName: 'Léa', isGroup: true })).toBe('Léa : Ok')
    expect(listPreview('Ok', { isMine: false, authorName: 'Léa', isGroup: false })).toBe('Ok')
    // A system line has no author: no prefix.
    expect(listPreview('Moi a rejoint la conversation', { isMine: false, authorName: null, isGroup: true })).toBe(
      'Moi a rejoint la conversation',
    )
  })
})

describe('memberCount', () => {
  it('is singular for one', () => {
    expect(memberCount(1)).toBe('1 membre')
    expect(memberCount(4)).toBe('4 membres')
  })
})
