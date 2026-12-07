import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { aboutChanges, aboutLength, aboutSaveError, aboutValue, MAX_DESCRIPTION } from './groupAbout'

describe('group about', () => {
  it('counts characters like the server: code points after trimming', () => {
    expect(aboutLength('  é😀 \n')).toBe(2)
    expect(aboutLength('é'.repeat(MAX_DESCRIPTION))).toBe(500)
  })
  it('sends null for blank text, trimmed text otherwise', () => {
    expect(aboutValue(' \n ')).toBeNull()
    expect(aboutValue('  Famille ')).toBe('Famille')
  })
  it('sends only the fields that changed since the editor opened', () => {
    expect(aboutChanges('Nouvelle', 'Sois bref ', { description: 'Ancienne', ai_instructions: 'Sois bref' })).toEqual({ description: 'Nouvelle' })
    expect(aboutChanges('', ' \n ', { description: null, ai_instructions: 'Sois bref' })).toEqual({ ai_instructions: null })
    expect(aboutChanges('', 'Sois bref', { description: null, ai_instructions: 'Sois bref' })).toEqual({})
  })
})

describe('aboutSaveError', () => {
  it('maps errors to French messages', () => {
    expect(aboutSaveError(new ApiError(0, 'network', 'x'))).toBe('Enregistrement impossible. Vérifie ta connexion internet.')
    expect(aboutSaveError(new ApiError(403, 'not_admin', 'x'))).toBe('Seuls les admins du groupe peuvent modifier ces informations.')
    expect(aboutSaveError(new ApiError(500, 'internal', 'x'))).toBe('Enregistrement impossible. Réessaie.')
    expect(aboutSaveError(new Error('Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.'))).toBe(
      'Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.')
    expect(aboutSaveError(new Error('boom'))).toBe('Enregistrement impossible. Réessaie.')
  })
})
