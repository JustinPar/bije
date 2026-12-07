import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { displayNameError, profileError } from './profile'

// Ported from OnboardingValidation.displayNameError (BijeKit, Validation.swift).
describe('displayNameError', () => {
  it('accepts a plain name, trimmed', () => {
    expect(displayNameError('Léa')).toBeNull()
    expect(displayNameError('  Léa Martin  ')).toBeNull()
    expect(displayNameError('x'.repeat(40))).toBeNull()
  })
  it('says what is wrong', () => {
    expect(displayNameError('   ')).toBe('Choisis un nom.')
    expect(displayNameError('x'.repeat(41))).toBe('40 caractères maximum pour le nom.')
    expect(displayNameError('léa@bije')).toBe('Le nom ne peut pas contenir « @ ».')
    expect(displayNameError('lé\u0007a')).toBe('Le nom contient un caractère invalide.')
  })
  it('counts characters, not UTF-16 units', () => {
    expect(displayNameError('😀'.repeat(40))).toBeNull()
  })
})

describe('profileError', () => {
  it('maps the server answers to French', () => {
    expect(profileError(new ApiError(400, 'bad_request', 'display_name already taken'))).toBe('Ce nom est déjà pris.')
    expect(profileError(new ApiError(400, 'media_invalid', 'only JPEG'))).toBe('Cette image n’est pas prise en charge.')
    expect(profileError(new ApiError(413, 'media_too_large', 'x'))).toBe('Cette image est trop lourde (20 Mo au plus).')
    expect(profileError(new ApiError(0, 'network', 'x'))).toBe('Enregistrement impossible. Vérifie ta connexion internet.')
    expect(profileError(new ApiError(500, 'internal', 'x'))).toBe('Enregistrement impossible. Réessaie plus tard.')
    expect(profileError(new Error('x'))).toBe('Enregistrement impossible. Réessaie plus tard.')
  })
  it('passes a refused name on', () => {
    expect(profileError(new ApiError(400, 'bad_request', 'invalid display_name'))).toBe('Ce nom n’est pas valable (1 à 40 caractères, sans @).')
  })
})
