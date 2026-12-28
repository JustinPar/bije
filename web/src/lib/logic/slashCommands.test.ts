import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import type { Message, SlashCommand } from '../api/types'
import { commandMenu, completeCommand, isHiddenReminder, isShortcut, isTranslation, parseCommand, refusedCommand, refusedReplyTarget, shownCommands } from './slashCommands'
import { AI_NOT_ALLOWED } from './aiConsent'

// Shared with the server and the other clients: contract/cases/commands.json.
const cases = JSON.parse(readFileSync(new URL('../../../../contract/cases/commands.json', import.meta.url), 'utf8'))

// The list `GET /commands` returns (the contract's fixture).
const commands: SlashCommand[] = JSON.parse(readFileSync(new URL('../../../../contract/fixtures/commands.json', import.meta.url), 'utf8'))

describe('parseCommand (shared cases)', () => {
  for (const c of cases.parse) {
    it(JSON.stringify(c.text), () => {
      expect(parseCommand(c.text, commands)).toEqual(c.command === null ? null : { name: c.command, arg: c.arg })
    })
  }
})

describe('commandMenu (shared cases)', () => {
  for (const c of cases.menu) {
    it(JSON.stringify(c.text), () => {
      expect(commandMenu(c.text, commands).map((command) => command.name)).toEqual(c.names)
    })
  }
})

describe('the app side', () => {
  it('hides the shortcuts the app cannot open', () => {
    const later = [...commands, { name: 'note', usage: '', description: 'Une note', kind: 'app' as const }]
    expect(shownCommands(later).map((c) => c.name)).toEqual(['qui', 'rappel', 'rappelperso', 'rappelatous', 'traduire', 'reecrire', 'sondage', 'bijou'])
    expect(commandMenu('/n', later)).toEqual([])
  })

  it('knows a new server command without an update', () => {
    const later = [...commands, { name: 'de', usage: '', description: 'Lance un dé', kind: 'server' as const }]
    expect(parseCommand('/de', later)).toEqual({ name: 'de', arg: '' })
  })

  it('tells the shortcuts apart', () => {
    expect(isShortcut(parseCommand('/Sondage Où ?', commands))).toBe(true)
    expect(isShortcut(parseCommand('/qui', commands))).toBe(false)
    expect(isShortcut(null)).toBe(false)
  })

  it('opens no menu without the list (an older server), but still knows the shortcuts', () => {
    expect(commandMenu('/', [])).toEqual([])
    expect(parseCommand('/sondage Où ?', [])).toEqual({ name: 'sondage', arg: 'Où ?' })
    expect(parseCommand('/qui', [])).toBeNull()
  })

  it('words a usage error', () => {
    expect(refusedCommand('/remind 2h', commands)).toBe('Commande incomplète : /rappel <quand> <texte>')
    expect(refusedCommand('/quiz', commands)).toBeNull()
    expect(refusedCommand('/traduire anglais Salut', commands, 'not allowed', 403)).toBe(AI_NOT_ALLOWED)
    expect(refusedCommand('/rappel 2h Appeler', commands, 'too many pending reminders')).toBe('Tu as déjà 50 rappels en attente.')
    expect(refusedCommand('/rappelperso 2h Appeler', commands, 'too many pending reminders')).toBe('Tu as déjà 50 rappels en attente.')
  })

  it('completes the « / » word at the caret', () => {
    expect(completeCommand('/ra', 'rappel')).toBe('/rappel ')
    expect(completeCommand('À /q', 'qui')).toBe('À /qui ')
    expect(completeCommand('salut', 'qui')).toBe('salut')
  })

  it('tells the reminders sent to POST …/reminders apart', () => {
    expect(isHiddenReminder(parseCommand('/remind demain Pain', commands))).toBe(true)
    expect(isHiddenReminder(parseCommand('/rappelperso demain Pain', commands))).toBe(true)
    expect(isHiddenReminder(parseCommand('/rappelatous demain Pain', commands))).toBe(false)
    expect(isHiddenReminder(parseCommand('salut /rappel demain Pain', commands))).toBe(false)
  })

  it('tells the translations apart, at the very start only, without the list too', () => {
    expect(isTranslation('/traduire anglais Salut', commands)).toBe(true)
    expect(isTranslation('/Translate en', commands)).toBe(true)
    expect(isTranslation('/réécrire de Hallo')).toBe(true)
    expect(isTranslation('/rewrite it Ciao')).toBe(true)
    expect(isTranslation('salut /traduire anglais', commands)).toBe(false)
    expect(isTranslation('/qui', commands)).toBe(false)
    expect(isTranslation('//traduire anglais')).toBe(false)
  })

  it('words a translation the server refused', () => {
    expect(refusedCommand('/traduire', commands, 'bad request', 400)).toBe('Commande incomplète : /traduire <langue> [texte]')
    expect(refusedCommand('/reecrire anglais', commands, 'bad request', 400)).toBe('Commande incomplète : /reecrire <langue> <texte>')
    expect(refusedCommand('/traduire klingon Salut', commands, 'unknown language', 400)).toBe('Langue inconnue. Exemple : /traduire anglais <texte>')
    expect(refusedCommand('/rewrite klingon Salut', commands, 'unknown language', 400)).toBe('Langue inconnue. Exemple : /reecrire anglais <texte>')
    expect(refusedCommand('/traduire', commands, 'nothing to translate in this message', 400)).toBe('Rien à traduire dans ce message')
    expect(refusedCommand('/traduire', commands, 'this message is already in fr', 400)).toBe('Ce message est déjà dans cette langue')
    expect(refusedCommand('/translate anglais Salut', commands, 'AI unavailable', 503)).toBe('Traduction impossible pour l’instant, réessaie plus tard')
    expect(refusedCommand('/reecrire anglais Salut', commands, 'AI timeout', 504)).toBe('Traduction impossible pour l’instant, réessaie plus tard')
    // Another command keeps its 400 only.
    expect(refusedCommand('/qui', commands, 'AI unavailable', 503)).toBeNull()
  })
})

describe('refusedReplyTarget', () => {
  const quoted = { id: 'm1', deleted_at: null } as Message
  const deleted = { id: 'm2', deleted_at: '2026-11-05T10:00:00Z' } as Message

  it('a « /traduire » in reply refused by a 503 comes back with the message it answered', () => {
    expect(refusedCommand('/traduire', commands, 'down', 503)).toBe('Traduction impossible pour l’instant, réessaie plus tard')
    expect(refusedReplyTarget('m1', [deleted, quoted])).toBe(quoted)
  })

  it('nothing when it answered nothing, or the message is gone or deleted', () => {
    expect(refusedReplyTarget(null, [quoted])).toBeNull()
    expect(refusedReplyTarget('m3', [quoted])).toBeNull()
    expect(refusedReplyTarget('m2', [deleted])).toBeNull()
  })
})
