import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { MAX_REPORT_REASON, needsTerms, reasonLength, reportError, reportReason } from './report'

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
