import { describe, expect, it } from 'vitest'
import type { AiMemory } from '../api/types'
import { AI_MEMORY, backfillLabel, grouped, memoryAge, memorySections } from './aiMemory'

describe('AI memory', () => {
  it('groups thousands with a narrow no-break space', () => {
    expect(grouped(999)).toBe('999')
    expect(grouped(1200)).toBe('1 200')
    expect(grouped(2_000_000)).toBe('2 000 000')
    expect(backfillLabel({ done: 1200, total: 2000 })).toBe("L'IA lit l'historique… 1 200 / 2 000")
    expect(AI_MEMORY.backfillQuestion).toBe("Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages)")
  })

  it('has the text for a memory that is switched off', () => {
    expect(AI_MEMORY.disabled).toBe("La mémoire de l'IA est désactivée.")
  })

  it('tells how long ago in whole days', () => {
    const now = new Date('2026-10-15T12:00:00Z')
    const ago = (days: number) => memoryAge(new Date(now.getTime() - days * 86_400_000), now)
    expect(ago(0.5)).toBe("aujourd'hui")
    expect(ago(-2)).toBe("aujourd'hui")
    expect(ago(1.2)).toBe('hier')
    expect(ago(3)).toBe('il y a 3 jours')
    expect(ago(8)).toBe('il y a 1 semaine')
    expect(ago(15)).toBe('il y a 2 semaines')
    expect(ago(65)).toBe('il y a 2 mois')
    expect(ago(400)).toBe('il y a 1 an')
    expect(ago(800)).toBe('il y a 2 ans')
  })

  it('groups people, names them and hides empty sections', () => {
    const item = (id: string) => ({ id, text: `Ligne ${id}`, updated_at: '2026-10-15T09:30:00Z' })
    const memory: AiMemory = {
      enabled: true, updated_at: null, backfill: null,
      people: [{ user_id: 'tom', items: [item('1'), item('2')] }, { user_id: 'gone', items: [item('3')] }],
      topics: [], dynamics: [item('4')],
    }
    const sections = memorySections(memory, { tom: 'Tom' })
    expect(sections.map((s) => s.title)).toEqual(['Les gens', 'Ambiance du groupe'])
    expect(sections[0].groups.map((g) => g.subtitle)).toEqual(['Tom', '?'])
    expect(sections[1].groups.map((g) => g.subtitle)).toEqual([null])
    expect(memorySections({ ...memory, people: [], dynamics: [] }, {})).toEqual([])
  })
})
