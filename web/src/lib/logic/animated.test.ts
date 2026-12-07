import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { animatedOrder, animatedProblem, bubbleImageSize, GIF_TEXT, playingAnimated, sniffAnimated } from './animated'

// Shared with the other clients: contract/cases/animated_images.json.
const cases: { name: string; base64: string; animated: { mime: string; width: number; height: number } | null }[] =
  JSON.parse(readFileSync(new URL('../../../../contract/cases/animated_images.json', import.meta.url), 'utf8')).cases

describe('sniffAnimated', () => {
  it('follows the shared cases', () => {
    expect(cases).toHaveLength(9)
    for (const c of cases) expect(sniffAnimated(new Uint8Array(Buffer.from(c.base64, 'base64'))), c.name).toEqual(c.animated)
  })

  it('never throws on truncated input', () => {
    for (const c of cases) {
      const bytes = new Uint8Array(Buffer.from(c.base64, 'base64'))
      for (let n = 0; n <= bytes.length; n++) expect(() => sniffAnimated(bytes.slice(0, n))).not.toThrow()
    }
  })
})

describe('animatedProblem', () => {
  it('says what the server would refuse, before sending', () => {
    const info = { mime: 'image/gif' as const, width: 1024, height: 300 }
    expect(animatedProblem(15_000_000, info)).toBeNull()
    expect(animatedProblem(15_000_001, info)).toBe('Ce GIF est trop lourd (15 Mo au plus)')
    expect(animatedProblem(10, { ...info, height: 1025 })).toBe('Ce GIF est trop grand (1 024 px de côté au plus)')
  })
})

describe('playingAnimated', () => {
  it('plays the three newest on screen, a send under way first', () => {
    const visible = [1, 2, 3, 4, 5].map((seq) => ({ id: `m${seq}`, order: animatedOrder(seq, '') }))
    expect(playingAnimated(visible)).toEqual(new Set(['m5', 'm4', 'm3']))
    const pending = { id: 'p', order: animatedOrder(null, '2026-10-15T10:00:00Z') }
    expect(playingAnimated([...visible.slice(0, 4), pending])).toEqual(new Set(['p', 'm4', 'm3']))
  })
})

describe('bubbleImageSize', () => {
  it('fits in 240 × 320, never narrower than 120', () => {
    expect(bubbleImageSize(220, 124)).toEqual({ width: 220, height: 124 })
    expect(bubbleImageSize(498, 280)).toEqual({ width: 240, height: 135 })
    expect(bubbleImageSize(1000, 4000)).toEqual({ width: 120, height: 320 })
    expect(bubbleImageSize(50, 50)).toEqual({ width: 120, height: 120 })
    expect(bubbleImageSize(0, 10)).toBeNull()
  })
})

describe('GIF_TEXT', () => {
  it('names KLIPY in capitals', () => {
    expect(GIF_TEXT.placeholder).toBe('Rechercher sur KLIPY')
    expect(GIF_TEXT.attribution).toBe('Propulsé par KLIPY')
    expect(GIF_TEXT.unavailable).toBe('Recherche de GIF indisponible pour le moment')
    expect(GIF_TEXT.noResults).toBe('Aucun GIF trouvé')
    expect(GIF_TEXT.bubble).toBe('GIF, cliquer pour agrandir')
  })
})
