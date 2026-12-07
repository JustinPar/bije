import { describe, expect, it } from 'vitest'
import { isPhone } from './phone'

describe('phone screens get the app page', () => {
  it('a touch screen with a short side under 600 px is a phone', () => {
    expect(isPhone({ coarsePointer: true, screenWidth: 390, screenHeight: 844 })).toBe(true)
    expect(isPhone({ coarsePointer: true, screenWidth: 915, screenHeight: 412 })).toBe(true) // landscape
  })
  it('a tablet or a computer keeps the site', () => {
    expect(isPhone({ coarsePointer: true, screenWidth: 820, screenHeight: 1180 })).toBe(false)
    expect(isPhone({ coarsePointer: false, screenWidth: 1440, screenHeight: 900 })).toBe(false)
    expect(isPhone({ coarsePointer: false, screenWidth: 500, screenHeight: 900 })).toBe(false) // small desktop window, mouse
  })
})
