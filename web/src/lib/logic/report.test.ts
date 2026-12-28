import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { alsoBlockLabel, MAX_REPORT_REASON, needsTerms, reasonLength, REPORT_TEXT, reportError, reportReason, TERMS_TEXT } from './report'

describe('reportReason', () => {
  it('trims the reason; blank is none', () => {
    expect(reportReason('  Insultes  ')).toBe('Insultes')
    expect(reportReason('   ')).toBeNull()
    expect(reportReason('')).toBeNull()
  })
  it('counts characters as the server does, not UTF-16 units', () => {
    expect(reasonLength('😡😡')).toBe(2)
    expect(reasonLength(` ${'a'.repeat(MAX_REPORT_REASON)} `)).toBe(500)
  })
})

describe('reportError', () => {
  it('says what went wrong in French', () => {
    expect(reportError(new ApiError(0, 'network', ''))).toBe('Signalement impossible. Vérifie ta connexion internet.')
    expect(reportError(new ApiError(404, 'not_found', ''))).toBe('Ce message n’existe plus.')
    expect(reportError(new ApiError(403, 'not_member', ''))).toBe('Tu ne fais plus partie de cette conversation.')
    expect(reportError(new ApiError(400, 'bad_request', ''))).toBe('Ce message ne peut pas être signalé.')
    expect(reportError(new ApiError(500, 'internal', ''))).toBe('Signalement impossible. Réessaie.')
  })
})

describe('needsTerms', () => {
  it('asks only when the server says the terms are not accepted', () => {
    expect(needsTerms({ terms_accepted: false })).toBe(true)
    expect(needsTerms({ terms_accepted: true })).toBe(false)
    // Not loaded yet, or a server older than the terms.
    expect(needsTerms(null)).toBe(false)
    expect(needsTerms({})).toBe(false)
  })
})

describe('the texts shared with the iPhone and Android (#3)', () => {
  it('reads the same, character for character', () => {
    expect(REPORT_TEXT.title).toBe('Signaler ce message')
    expect(REPORT_TEXT.intro).toBe("Le message est transmis à l'exploitant du serveur, qui l'examine sous 24 h.")
    expect(REPORT_TEXT.reason).toBe('Raison (facultatif)')
    expect(REPORT_TEXT.done).toBe('Merci, le message a été signalé.')
    expect(alsoBlockLabel('Max')).toBe('Bloquer aussi Max')
    expect(TERMS_TEXT.title).toBe("Conditions d'utilisation")
    expect(TERMS_TEXT.welcome).toBe('Bienvenue sur Bije')
    expect(TERMS_TEXT.subtitle).toBe("Avant de commencer, trois règles pour que chacun s'y sente bien.")
    expect(TERMS_TEXT.rules.map((r) => [r.title, r.detail])).toEqual([
      ['Respecte les autres', 'Pas de haine, de harcèlement ni de menaces.'],
      ["Rien d'illégal ni de choquant", 'Aucun contenu sexuel non consenti, violent ou illégal.'],
      ['Signale, bloque', 'Un message signalé est examiné sous 24 h, et son auteur peut être exclu.'],
    ])
    expect(TERMS_TEXT.read).toBe("Lire les conditions d'utilisation")
    expect(TERMS_TEXT.accept).toBe("J'accepte et je continue")
    expect(`${TERMS_TEXT.checkbox} ${TERMS_TEXT.checkboxLink}`).toBe("J'accepte les conditions d'utilisation")
  })
})
