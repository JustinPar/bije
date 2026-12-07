import { describe, expect, it } from 'vitest'
import type { User } from '../api/types'
import { contrast, displayedStyle, isReadable, messageStyleOf, normalizedHex, PRESETS } from './style'

// Ported from MessageStyleTests.swift.
const user = (fields: Partial<User>): User => ({ id: 'u', display_name: 'Léa', avatar_media_id: null, kind: 'human', ...fields })

describe('message style', () => {
  it('computes the WCAG contrast', () => {
    expect(contrast('#FFFFFF', '#000000')).toBeCloseTo(21, 5)
    expect(contrast('#777777', '#777777')).toBeCloseTo(1, 5)
    expect(contrast('#1F4FFF', '#FFFFFF')).toBeGreaterThan(4.5)
  })
  it('offers only readable presets', () => {
    for (const preset of PRESETS) expect(isReadable(preset)).toBe(true)
  })
  it('normalizes hex colours to the server form', () => {
    expect(normalizedHex('#1f4fff')).toBe('#1F4FFF')
    expect(normalizedHex('1F4FFF')).toBe('#1F4FFF')
    expect(normalizedHex('#1F4FF')).toBeNull()
    expect(normalizedHex('#GGGGGG')).toBeNull()
  })
  it('reads a user style, ignoring malformed or unreadable ones', () => {
    expect(messageStyleOf(user({ bubble_color: '#FFD60A', text_color: '#1C1C1E', font: 'rounded' }))).toEqual({ bubble: '#FFD60A', text: '#1C1C1E', font: 'rounded' })
    expect(messageStyleOf(user({ bubble_color: '#FFD60A', text_color: '#1C1C1E', font: 'comic' }))?.font).toBe('default')
    expect(messageStyleOf(user({}))).toBeNull()
    expect(messageStyleOf(user({ bubble_color: '#FFFFFF', text_color: '#EEEEEE', font: 'default' }))).toBeNull()
    expect(messageStyleOf(user({ bubble_color: 'blue', text_color: '#000000', font: 'default' }))).toBeNull()
  })
  it('hides the styles of others when asked, never mine', () => {
    const style = PRESETS[1]
    expect(displayedStyle(style, false, true)).toBe(style)
    expect(displayedStyle(style, false, false)).toBeNull()
    expect(displayedStyle(style, true, false)).toBe(style)
  })
})
