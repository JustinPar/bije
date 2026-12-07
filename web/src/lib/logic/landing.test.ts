import { describe, expect, it } from 'vitest'
import { coversReadPosition, decideLanding, MAX_UNREAD_LANDING } from './landing'

// Ported from UnreadLandingTests.swift.
describe('decideLanding', () => {
  const divider = { aboveId: 'm17' }

  it('waits until the read position and count are known', () => {
    expect(decideLanding(divider, null, 2, true)).toEqual({ kind: 'wait' })
    expect(decideLanding(divider, 16, null, true)).toEqual({ kind: 'wait' })
  })
  it('stays on the newest when nothing is unread', () => {
    expect(decideLanding(null, 18, 0, true)).toEqual({ kind: 'stayAtNewest' })
  })
  it('lands on the bar when others wrote', () => {
    expect(decideLanding(divider, 16, 2, true)).toEqual({ kind: 'land', rowId: 'm17' })
  })
  it('waits for older pages while the bar is not loaded', () => {
    expect(decideLanding(null, 16, 80, false)).toEqual({ kind: 'wait' })
  })
  it('stays on the newest when only my own messages came since the read position', () => {
    // Sent from another device: unread on the server's count, but no bar (only others' messages count).
    expect(decideLanding(null, 16, 2, true)).toEqual({ kind: 'stayAtNewest' })
  })
  it('stays on the newest with a huge backlog', () => {
    expect(decideLanding(null, 0, MAX_UNREAD_LANDING + 1, false)).toEqual({ kind: 'stayAtNewest' })
    expect(decideLanding(divider, 0, MAX_UNREAD_LANDING, true)).toEqual({ kind: 'land', rowId: 'm17' })
  })
})

describe('coversReadPosition', () => {
  it('needs the message right after the read position', () => {
    expect(coversReadPosition(17, 16, true)).toBe(true)
    expect(coversReadPosition(3, 16, true)).toBe(true)
    expect(coversReadPosition(18, 16, true)).toBe(false)
  })
  it('is covered when the whole conversation is loaded', () => {
    expect(coversReadPosition(18, 16, false)).toBe(true)
    expect(coversReadPosition(null, 16, true)).toBe(true)
  })
})
