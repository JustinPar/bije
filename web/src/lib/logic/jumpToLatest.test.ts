import { describe, expect, it } from 'vitest'
import { JumpToLatest, jumpLabel } from './jumpToLatest'

const row = (seq: number | null, mine = false, kind = 'text') => ({ seq, mine, kind })

// Ported from JumpToLatest.swift (#3).
describe('JumpToLatest', () => {
  it('is hidden while the newest message is on screen', () => {
    const jump = new JumpToLatest()
    expect(jump.visible).toBe(false)
    expect(jump.newCount([row(5)])).toBe(0)
  })
  it('counts the messages of others that arrived since the newest one left the screen', () => {
    const jump = new JumpToLatest()
    jump.newestLeftScreen(5)
    expect(jump.visible).toBe(true)
    expect(jump.newCount([row(4), row(5), row(6), row(7, true), row(8, false, 'system'), row(null, true), row(9)])).toBe(2)
  })
  it('keeps its first baseline until the newest message comes back', () => {
    const jump = new JumpToLatest()
    jump.newestLeftScreen(5)
    jump.newestLeftScreen(9)
    expect(jump.newCount([row(6)])).toBe(1)
    jump.newestCameOnScreen()
    expect(jump.visible).toBe(false)
    jump.newestLeftScreen(null)
    expect(jump.newCount([row(1)])).toBe(1)
  })
  it('labels the button for screen readers', () => {
    expect(jumpLabel(0)).toBe('Aller aux derniers messages')
    expect(jumpLabel(1)).toBe('Aller aux derniers messages, 1 nouveau message')
    expect(jumpLabel(3)).toBe('Aller aux derniers messages, 3 nouveaux messages')
  })
})
