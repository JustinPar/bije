import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import type { Poll } from '../api/types'
import { canAddOption, closeDateIsValid, closePresets, closesLabel, isClosed, pollPreview, pollQuestion, pollResults, toggledVotes, validatePoll, votersLabel } from './poll'

// Shared with the server and the other clients: contract/cases/polls.json.
const cases = JSON.parse(readFileSync(new URL('../../../../contract/cases/polls.json', import.meta.url), 'utf8'))
/** `QUESTION_n` and `OPTION_n` stand for n times « a ». */
const expand = (s: string) => s.replace(/^(QUESTION|OPTION)_(\d+)$/, (_, __, n) => 'a'.repeat(Number(n)))

const poll = (over: Partial<Poll> = {}): Poll => ({
  question: 'Où ?', multiple: false, anonymous: false, allow_add: true, closes_at: null, closed_at: null, voter_count: 0,
  options: [{ id: 'a', text: 'Pizza', votes: 0, voters: [], added_by: null }, { id: 'b', text: 'Sushis', votes: 0, voters: [], added_by: null }],
  ...over,
})

describe('validatePoll (shared cases)', () => {
  for (const c of cases.validation) {
    it(`${c.question} ${JSON.stringify(c.options)}`, () => {
      const kept = validatePoll(expand(c.question), c.options.map(expand))
      expect(kept !== null).toBe(c.ok)
      if (c.ok) expect(kept).toEqual(c.kept.map(expand))
    })
  }
})

describe('votersLabel and pollResults (shared cases)', () => {
  it('counts people', () => {
    for (const c of cases.voters) expect(votersLabel(c.count)).toBe(c.label)
  })
  it('finds the winners once closed and sizes the bars', () => {
    for (const c of cases.results) {
      const got = pollResults(c.votes, c.closed)
      expect(got.winners).toEqual(c.winners)
      got.widths.forEach((w, i) => expect(w).toBeCloseTo(c.widths[i], 3))
    }
  })
})

describe('voting', () => {
  it('moves a single answer and takes it back', () => {
    expect(toggledVotes(poll(), [], 'a')).toEqual(['a'])
    expect(toggledVotes(poll(), ['a'], 'b')).toEqual(['b'])
    expect(toggledVotes(poll(), ['a'], 'a')).toEqual([])
  })
  it('toggles in a multiple-choice poll', () => {
    const p = poll({ multiple: true })
    expect(toggledVotes(p, ['a'], 'b')).toEqual(['a', 'b'])
    expect(toggledVotes(p, ['a', 'b'], 'a')).toEqual(['b'])
  })
  it('is over once closed or past its date', () => {
    const now = new Date('2026-10-17T12:00:00Z')
    expect(isClosed(poll(), now)).toBe(false)
    expect(isClosed(poll({ closed_at: '2026-10-17T11:00:00Z' }), now)).toBe(true)
    expect(isClosed(poll({ closes_at: '2026-10-17T11:59:00Z' }), now)).toBe(true)
    expect(isClosed(poll({ closes_at: '2026-10-17T12:30:00Z' }), now)).toBe(false)
  })
  it('adds an answer that is new', () => {
    expect(canAddOption(poll(), ' Tacos ')).toBe(true)
    expect(canAddOption(poll(), 'pizza')).toBe(false)
    expect(canAddOption(poll(), '  ')).toBe(false)
  })
})

describe('closing dates', () => {
  it('says when the poll ends, in local time', () => {
    const now = new Date(2026, 9, 17, 10, 0)
    expect(closesLabel(new Date(2026, 9, 17, 21, 0).toISOString(), now)).toBe('Se termine aujourd’hui à 21 h')
    expect(closesLabel(new Date(2026, 9, 18, 9, 30).toISOString(), now)).toBe('Se termine demain à 9 h 30')
    expect(closesLabel(new Date(2026, 9, 24, 21, 0).toISOString(), now)).toBe('Se termine le 24/10 à 21 h')
  })
  it('offers « Ce soir » only before 20 h, and checks a chosen date', () => {
    expect(closePresets(new Date(2026, 9, 17, 10, 0)).map((p) => p.label)).toEqual(['Jamais', 'Dans 1 heure', 'Ce soir', 'Demain', 'Dans une semaine'])
    expect(closePresets(new Date(2026, 9, 17, 20, 30)).map((p) => p.label)).not.toContain('Ce soir')
    const now = new Date(2026, 9, 17, 10, 0)
    expect(closeDateIsValid(new Date(2026, 9, 17, 10, 5), now)).toBe(true)
    expect(closeDateIsValid(new Date(2026, 9, 17, 10, 2), now)).toBe(false)
    expect(closeDateIsValid(new Date(2027, 1, 1), now)).toBe(false)
  })
})

describe('pollPreview and pollQuestion', () => {
  it('reads a poll by its question, from the fallback body without its poll object', () => {
    expect(pollPreview('Où dîner ?')).toBe('📊 Où dîner ?')
    expect(pollQuestion({ question: 'Où dîner ?' }, 'ignored')).toBe('Où dîner ?')
    expect(pollQuestion(null, '📊 Sondage : Où dîner ?\n• Pizza\n(Mets Bije à jour pour voter.)')).toBe('Où dîner ?')
  })
})
