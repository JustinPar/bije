import { describe, expect, it } from 'vitest'
import { evolution, isKing, personName, plural, starText, STATS_PERIODS } from './reactionStats'

describe('reaction stats texts', () => {
  it('names a person not known yet « Quelqu’un »', () => {
    expect(personName({ id: 'u', display_name: 'Léa', avatar_media_id: null, kind: 'human' })).toBe('Léa')
    expect(personName(undefined)).toBe('Quelqu’un')
  })

  it('compares with the previous period', () => {
    expect(evolution(7, 3)).toBe('+4 vs période précédente')
    expect(evolution(2, 5)).toBe('−3 vs période précédente')
    expect(evolution(4, 4)).toBe('= période précédente')
    expect(evolution(4, undefined)).toBeNull()
  })

  it('shows the star message like the apps', () => {
    expect(starText('text', 'Salut')).toBe('Salut')
    expect(starText('image', '  ')).toBe('📷 Photo')
    expect(starText('image', 'La plage')).toBe('📷 La plage')
    expect(starText('file', '')).toBe('📎 Fichier')
    expect(starText('file', 'Le devis')).toBe('📎 Le devis')
    expect(starText('voice', '')).toBe('🎤 Message vocal')
    expect(starText('video', ' ')).toBe('🎬 Vidéo')
    expect(starText('video', 'Le premier pas')).toBe('🎬 Le premier pas')
  })

  it('counts reactions in French', () => {
    expect(plural(1, 'réaction')).toBe('1 réaction')
    expect(plural(3, 'réaction')).toBe('3 réactions')
  })

  it('has the three periods of the apps', () => {
    expect(STATS_PERIODS.map((p) => [p.period, p.label])).toEqual([['week', '7 jours'], ['month', 'Ce mois-ci'], ['all', 'Depuis le début']])
  })

  it('crowns only in a group', () => {
    expect(isKing({ kind: 'group', king_user_id: 'tom' }, 'tom')).toBe(true)
    expect(isKing({ kind: 'group', king_user_id: 'tom' }, 'lea')).toBe(false)
    expect(isKing({ kind: 'direct', king_user_id: 'tom' }, 'tom')).toBe(false)
    expect(isKing({ kind: 'group' }, 'tom')).toBe(false)
    expect(isKing(undefined, 'tom')).toBe(false)
  })
})
