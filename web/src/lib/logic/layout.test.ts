import { describe, expect, it } from 'vitest'
import { GROUPING_WINDOW_S, positions, type LayoutItem } from './layout'

// Ported from PresentationTests.swift (runs). The web passes items oldest first.
const TZ = 'Europe/Paris'
const t = new Date('2026-09-30T10:00:00Z')
const at = (seconds: number) => new Date(t.getTime() + seconds * 1000)
const item = (authorId: string, date: Date, isSystem = false): LayoutItem => ({ authorId, date, isSystem })

describe('positions', () => {
  it('splits runs on author, two minutes and day', () => {
    const items = [
      item('tom', t),
      item('tom', at(60)), // same run
      item('tom', at(200)), // > 2 min after the previous: new run
      item('lea', at(210)), // other author
      item('lea', at(86_400)), // next day
    ]
    const result = positions(items, at(86_400), TZ)
    expect(result.map((p) => p.startsRun)).toEqual([true, false, true, true, true])
    expect(result.map((p) => p.endsRun)).toEqual([false, true, true, true, true])
    expect(result.map((p) => p.daySeparator)).toEqual(['Hier', null, null, null, "Aujourd'hui"])
  })

  it('does not join a message dated before its predecessor', () => {
    const result = positions([item('tom', t), item('tom', at(-30))], t, TZ)
    expect(result.map((p) => p.startsRun)).toEqual([true, true])
  })

  it('never groups system lines and stops at the window', () => {
    const sys = positions([item('tom', t), item('tom', at(10), true), item('tom', at(20))], t, TZ)
    expect(sys.map((p) => p.startsRun)).toEqual([true, true, true])
    const edge = positions([item('tom', t), item('tom', at(GROUPING_WINDOW_S - 1)), item('tom', at(2 * GROUPING_WINDOW_S - 1))], t, TZ)
    expect(edge.map((p) => p.startsRun)).toEqual([true, false, true])
  })

  it('handles an empty list', () => {
    expect(positions([], t, TZ)).toEqual([])
  })
})
