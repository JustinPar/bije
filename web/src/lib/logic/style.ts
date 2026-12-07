// A user's bubble style (port of MessageStyle.swift): background, text colour and font, chosen in
// Réglages and seen by everyone in that user's bubbles. Colours are the same in light and dark
// mode, so the only readability rule is the contrast between the two (WCAG AA, also checked by the
// server). A malformed or unreadable stored style is ignored: the default bubble is drawn.

import type { User } from '../api/types'

export type Font = 'default' | 'rounded' | 'serif' | 'monospaced'

export interface MessageStyle {
  bubble: string
  text: string
  font: Font
}

/** The server's `font` keys, in the order of the settings, with their label and CSS stack. */
export const FONTS: { key: Font; label: string; css: string | null }[] = [
  { key: 'default', label: 'Standard', css: null },
  { key: 'rounded', label: 'Arrondie', css: "ui-rounded, 'SF Pro Rounded', 'Nunito', 'Varela Round', system-ui, sans-serif" },
  { key: 'serif', label: 'Serif', css: "ui-serif, 'New York', Georgia, 'Times New Roman', serif" },
  { key: 'monospaced', label: 'Machine à écrire', css: "ui-monospace, 'SF Mono', Menlo, Consolas, 'Courier New', monospace" },
]

export const fontCss = (font: Font): string | null => FONTS.find((f) => f.key === font)?.css ?? null

/** WCAG AA for normal-size text. */
export const AA_TEXT = 4.5

/** Ready-made styles offered first in the settings (all AA). */
export const PRESETS: readonly MessageStyle[] = [
  { bubble: '#1F4FFF', text: '#FFFFFF', font: 'default' },
  { bubble: '#FFD60A', text: '#1C1C1E', font: 'rounded' },
  { bubble: '#34C759', text: '#000000', font: 'default' },
  { bubble: '#1C1C1E', text: '#FFFFFF', font: 'serif' },
  { bubble: '#FF6B6B', text: '#000000', font: 'rounded' },
  { bubble: '#6E3AFF', text: '#FFFFFF', font: 'default' },
  { bubble: '#E8F0FE', text: '#0B3D91', font: 'monospaced' },
]

/** "#1F4FFF" or "1f4fff" → the server's form "#1F4FFF", null when malformed. */
export function normalizedHex(hex: string): string | null {
  const digits = hex.startsWith('#') ? hex.slice(1) : hex
  return /^[0-9a-fA-F]{6}$/.test(digits) ? `#${digits.toUpperCase()}` : null
}

function luminance(hex: string): number {
  const value = parseInt(hex.slice(1), 16)
  const linear = (byte: number) => {
    const c = byte / 255
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
  }
  return 0.2126 * linear((value >> 16) & 0xff) + 0.7152 * linear((value >> 8) & 0xff) + 0.0722 * linear(value & 0xff)
}

/** WCAG 2.x contrast ratio between two "#RRGGBB" colours (1 to 21). */
export function contrast(a: string, b: string): number {
  const [l1, l2] = [luminance(a), luminance(b)]
  return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)
}

export const isReadable = (style: MessageStyle): boolean => contrast(style.bubble, style.text) >= AA_TEXT

/** The user's style; null when they have none, or when the stored one is malformed or unreadable. */
export function messageStyleOf(user: User | null | undefined): MessageStyle | null {
  const bubble = user?.bubble_color ? normalizedHex(user.bubble_color) : null
  const text = user?.text_color ? normalizedHex(user.text_color) : null
  if (!bubble || !text) return null
  const font = FONTS.some((f) => f.key === user?.font) ? (user!.font as Font) : 'default'
  const style = { bubble, text, font }
  return isReadable(style) ? style : null
}

/** The style a bubble is drawn with: someone else's is dropped while « Afficher les styles des autres » is off. */
export function displayedStyle(authorStyle: MessageStyle | null, isMine: boolean, showOthers: boolean): MessageStyle | null {
  return isMine || showOthers ? authorStyle : null
}

export const sameStyle = (a: MessageStyle | null, b: MessageStyle | null): boolean =>
  a === b || (!!a && !!b && a.bubble === b.bubble && a.text === b.text && a.font === b.font)
