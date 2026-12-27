import { describe, expect, it } from 'vitest'
import { alertContent } from './alert'

// Ported from LocalAlertTests.swift (feat/mac-2), content cases.
const ME = 'me'
const now = new Date('2026-09-30T12:00:00Z')
const group = { kind: 'group', title: 'Famille', mutedUntil: null }
const direct = { kind: 'direct', title: null, mutedUntil: null }

function message(opts: { body?: string; kind?: string; author?: string; age?: number } = {}) {
  return {
    id: 'm1',
    conversation_id: 'g',
    author_id: opts.author ?? 'tom',
    kind: opts.kind ?? 'text',
    body: opts.body ?? 'Salut',
    deleted_at: null,
    created_at: new Date(now.getTime() - (opts.age ?? 5) * 1000).toISOString(),
  }
}

function content(
  msg: ReturnType<typeof message> & { via_agent?: boolean; voice?: { duration_ms: number } | null; file?: { name: string } | null; video?: { duration_ms: number } | null; image?: { mime: string; width: number; height: number; animated: boolean } | null; poll?: { question: string } | null },
  conversation: { kind: string; title: string | null; mutedUntil: Date | null },
  authorIsHuman = true,
  memberNames = ['Tom', 'Marie Claire'],
) {
  return alertContent({ message: msg, me: ME, myName: 'Marie', memberNames, authorName: 'Tom', authorIsHuman, conversation, now })
}

describe('alertContent', () => {
  it('reads like the push', () => {
    expect(content(message(), group)).toEqual({ messageId: 'm1', conversationId: 'g', title: 'Tom dans Famille', body: 'Salut' })
    expect(content(message(), direct)?.title).toBe('Tom')
    expect(content(message({ kind: 'image' }), direct)?.body).toBe('📷 Photo')
    expect(content({ ...message({ kind: 'image' }), image: { mime: 'image/gif', width: 1, height: 1, animated: true } }, direct)?.body).toBe('GIF')
    expect(content(message({ body: 'a'.repeat(200) }), direct)?.body).toBe('a'.repeat(180) + '…')
    expect(content(message({ body: 'a'.repeat(180) }), direct)?.body).toBe('a'.repeat(180))
  })

  it('reads a poll by its question, not its fallback body', () => {
    const body = '📊 Sondage : Où dîner ?\n• Pizza\n• Sushis\n(Mets Bije à jour pour voter.)'
    expect(content({ ...message({ kind: 'poll', body }), poll: { question: 'Où dîner ?' } }, group)?.body).toBe('📊 Où dîner ?')
    // Without its poll object (an older server): the question from the fallback body.
    expect(content(message({ kind: 'poll', body }), group)?.body).toBe('📊 Où dîner ?')
  })

  it("names the author's agent like the push", () => {
    const sent = { ...message(), via_agent: true }
    expect(content(sent, group)?.title).toBe('Tom (via son IA) dans Famille')
    expect(content(sent, direct)?.title).toBe('Tom (via son IA)')
    expect(content({ ...sent, body: 'Coucou @Marie' }, group)?.title).toBe('Tom (via son IA) te mentionne dans Famille')
  })

  it('a voice message reads as its preview (#14)', () => {
    const voice = { ...message({ kind: 'voice', body: '' }), voice: { duration_ms: 42_000 } }
    expect(content(voice, direct)?.body).toBe('🎤 Message vocal (0:42)')
  })

  it('a file reads as its name, cut like a text', () => {
    const file = { ...message({ kind: 'file', body: 'Le compte rendu' }), file: { name: 'rapport.pdf' } }
    expect(content(file, direct)?.body).toBe('📎 rapport.pdf')
    expect(content({ ...file, file: null }, direct)?.body).toBe('📎 fichier')
    expect(content({ ...file, file: { name: 'a'.repeat(200) } }, direct)?.body).toBe(`📎 ${'a'.repeat(178)}…`)
  })

  it('a video reads as its length, or its caption', () => {
    const video = { ...message({ kind: 'video', body: '' }), video: { duration_ms: 42_000 } }
    expect(content(video, direct)?.body).toBe('🎬 Vidéo (0:42)')
    expect(content({ ...video, body: 'Le premier pas de Jules' }, direct)?.body).toBe('🎬 Le premier pas de Jules')
    expect(content({ ...video, video: null }, direct)?.body).toBe('🎬 Vidéo')
  })

  it('counts characters as graphemes', () => {
    const body = '👍🏽'.repeat(181)
    expect(content(message({ body }), direct)?.body).toBe('👍🏽'.repeat(180) + '…')
    expect(content(message({ body: '👍🏽'.repeat(180) }), direct)?.body).toBe('👍🏽'.repeat(180))
  })

  it('never alerts for mine, system, deleted or old messages', () => {
    expect(content(message({ author: ME }), group)).toBeNull()
    expect(content(message({ kind: 'system' }), group)).toBeNull()
    expect(content({ ...message(), deleted_at: now.toISOString() } as never, group)).toBeNull()
    expect(content(message({ age: 121 }), group)).toBeNull()
    expect(content(message({ age: 120 }), group)).not.toBeNull()
  })

  it('stays silent when muted unless I am mentioned', () => {
    const muted = { kind: 'group', title: 'Famille', mutedUntil: new Date(now.getTime() + 60_000) }
    expect(content(message(), muted)).toBeNull()
    expect(content(message({ body: '@Marie tu viens ?' }), muted)?.title).toBe('Tom te mentionne dans Famille')
    expect(content(message({ body: '@marie.' }), direct)?.title).toBe('Tom te mentionne')
    const past = { kind: 'group', title: 'Famille', mutedUntil: new Date(now.getTime() - 60_000) }
    expect(content(message(), past)).not.toBeNull()
  })

  it('does not take a longer name for mine', () => {
    const muted = { kind: 'group', title: 'Famille', mutedUntil: new Date(8.64e15) }
    expect(content(message({ body: '@Marie Claire tu viens ?' }), muted)).toBeNull()
  })

  it('never counts a mention from the bot', () => {
    const muted = { kind: 'group', title: 'Famille', mutedUntil: new Date(8.64e15) }
    expect(content(message({ body: '@Marie voilà' }), muted, false)).toBeNull()
  })

  it('needs my name to see a mention', () => {
    const muted = { kind: 'group', title: 'Famille', mutedUntil: new Date(8.64e15) }
    const input = { message: message({ body: '@Marie' }), me: ME, myName: null, memberNames: ['Tom'], authorName: 'Tom',
      authorIsHuman: true, conversation: muted, now }
    expect(alertContent(input)).toBeNull()
  })

  // #261: `@Le Baron` mentions me too, but not when someone else's real name is that word.
  it('counts a mention of my nickname', () => {
    const muted = { kind: 'group', title: 'Famille', mutedUntil: new Date(8.64e15) }
    const input = (body: string, memberNames: string[]) => ({ message: message({ body }), me: ME, myName: 'Marie', myNickname: 'La Reine',
      memberNames, authorName: 'Tom', authorIsHuman: true, conversation: muted, now })
    expect(alertContent(input('@la reine tu viens ?', ['Marie', 'Tom']))?.title).toBe('Tom te mentionne dans Famille')
    expect(alertContent(input('@La Reine tu viens ?', ['Marie', 'Tom', 'La Reine']))).toBeNull()
  })
})

describe('alertContent and blocking (#3)', () => {
  it('nothing for a message of a person I blocked, even one mentioning me', () => {
    const input = { me: ME, myName: 'Marie', memberNames: ['Tom'], authorName: 'Tom', authorIsHuman: true, conversation: group, now }
    expect(alertContent({ ...input, message: message({ body: '@Marie viens' }), authorBlocked: true })).toBeNull()
    expect(alertContent({ ...input, message: message({ body: '@Marie viens' }), authorBlocked: false })).not.toBeNull()
  })
})
