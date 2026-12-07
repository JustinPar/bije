// Polls (docs/superpowers/specs/2026-10-17-polls-design.md), port of BijeKit `Poll.swift`. Shared cases:
// `contract/cases/polls.json`.

import type { Poll } from '../api/types'

export const MAX_QUESTION_CHARS = 300
export const MAX_OPTION_CHARS = 100
export const MAX_OPTIONS = 10
export const MAX_TOTAL_OPTIONS = 20

const length = (s: string) => [...s].length
/** Case and repeated spaces ignored: « Pizza  au feu » is « pizza au FEU ». */
const fold = (s: string) => s.trim().split(/\s+/).join(' ').toLowerCase()

/** A poll in a notification, a list or a quoted reply: « 📊 <question> », like the push. */
export function pollPreview(question: string): string {
  return `📊 ${question}`
}

/** The question of a poll message; without its `poll` object (an older server), from the fallback body. */
export function pollQuestion(poll: { question: string } | null | undefined, body: string): string {
  return poll?.question ?? body.split('\n')[0].replace(/^📊 Sondage : /, '')
}

/** The answers kept (trimmed, empty ones dropped) when the poll can be sent, else null. */
export function validatePoll(question: string, options: string[]): string[] | null {
  const q = question.trim()
  if (q === '' || length(q) > MAX_QUESTION_CHARS) return null
  const kept = options.map((o) => o.trim()).filter((o) => o !== '')
  if (kept.length < 2 || kept.length > MAX_OPTIONS) return null
  if (kept.some((o) => length(o) > MAX_OPTION_CHARS)) return null
  if (new Set(kept.map(fold)).size !== kept.length) return null
  return kept
}

/** An answer a member may add: not empty, not too long, not already there. */
export function canAddOption(poll: Poll, text: string): boolean {
  const t = text.trim()
  return t !== '' && length(t) <= MAX_OPTION_CHARS && poll.options.length < MAX_TOTAL_OPTIONS && !poll.options.some((o) => fold(o.text) === fold(t))
}

/** « Aucun votant », « 1 votant », « 12 votants » (people, not votes). */
export function votersLabel(count: number): string {
  if (count === 0) return 'Aucun votant'
  return count === 1 ? '1 votant' : `${count} votants`
}

/** Closed by someone, or past its date (the server closes it within a minute). */
export function isClosed(poll: Poll, now: Date = new Date()): boolean {
  return poll.closed_at !== null || (poll.closes_at !== null && new Date(poll.closes_at) <= now)
}

/** The winners (indices, only once closed and with votes) and each bar's width (votes / the highest count). */
export function pollResults(votes: number[], closed: boolean): { winners: number[]; widths: number[] } {
  const best = Math.max(0, ...votes)
  return {
    winners: closed && best > 0 ? votes.flatMap((v, i) => (v === best ? [i] : [])) : [],
    widths: votes.map((v) => (best === 0 ? 0 : v / best)),
  }
}

/** My answers after touching `optionId`: moves (single) or toggles (multiple); touching my single answer takes it back. */
export function toggledVotes(poll: Poll, mine: string[], optionId: string): string[] {
  if (poll.multiple) return mine.includes(optionId) ? mine.filter((id) => id !== optionId) : [...mine, optionId]
  return mine.length === 1 && mine[0] === optionId ? [] : [optionId]
}

const pad = (n: number) => String(n).padStart(2, '0')
const hour = (d: Date) => (d.getMinutes() === 0 ? `${d.getHours()} h` : `${d.getHours()} h ${pad(d.getMinutes())}`)
const dayStart = (d: Date) => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()

/** « Se termine aujourd'hui à 21 h », « … demain à 9 h 30 », « … le 18/10 à 21 h » (local time). */
export function closesLabel(closesAt: string, now: Date = new Date()): string {
  const at = new Date(closesAt)
  const days = Math.round((dayStart(at) - dayStart(now)) / 86_400_000)
  const day = days === 0 ? 'aujourd’hui' : days === 1 ? 'demain' : `le ${pad(at.getDate())}/${pad(at.getMonth() + 1)}`
  return `Se termine ${day} à ${hour(at)}`
}

export interface ClosePreset {
  label: string
  /** null: never closes. */
  at: Date | null
}

/** The closing choices of the composer; « Ce soir » only before 20 h. */
export function closePresets(now: Date = new Date()): ClosePreset[] {
  const tonight = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 21, 0, 0)
  const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, now.getHours(), now.getMinutes(), 0)
  const presets: ClosePreset[] = [
    { label: 'Jamais', at: null },
    { label: 'Dans 1 heure', at: new Date(now.getTime() + 3_600_000) },
  ]
  if (now.getHours() < 20) presets.push({ label: 'Ce soir', at: tonight })
  presets.push({ label: 'Demain', at: tomorrow }, { label: 'Dans une semaine', at: new Date(now.getTime() + 7 * 86_400_000) })
  return presets
}

/** A chosen date the server accepts: 5 minutes to 90 days ahead. */
export function closeDateIsValid(at: Date, now: Date = new Date()): boolean {
  const ahead = at.getTime() - now.getTime()
  return ahead >= 5 * 60_000 && ahead <= 90 * 86_400_000
}
