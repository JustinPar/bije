import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { SummaryGate, summaryProblem, SUMMARY_THRESHOLD } from './summary'

describe('SummaryGate', () => {
  it('holds the reads while it does not know the unread count', () => {
    const gate = new SummaryGate()
    expect(gate.allowsMarkingSeen).toBe(false)
    expect(gate.pillUnreadCount).toBeNull()
  })

  it('below the threshold, reads at once', () => {
    const gate = new SummaryGate()
    gate.observed(SUMMARY_THRESHOLD - 1)
    expect(gate.allowsMarkingSeen).toBe(true)
    expect(gate.pillUnreadCount).toBeNull()
  })

  it('from 10 unread, offers the pill and holds the reads, the count frozen', () => {
    const gate = new SummaryGate()
    gate.observed(12)
    gate.observed(0)
    expect(gate.pillUnreadCount).toBe(12)
    expect(gate.allowsMarkingSeen).toBe(false)
  })

  it('a backlog brought later by the sync still starts the hold', () => {
    const gate = new SummaryGate()
    gate.observed(2)
    gate.observed(15)
    expect(gate.pillUnreadCount).toBe(15)
    expect(gate.allowsMarkingSeen).toBe(false)
  })

  it.each(['summaryClosed', 'messageSent', 'pillDismissed'] as const)('%s releases for good', (event) => {
    const gate = new SummaryGate()
    gate.observed(20)
    gate.release(event)
    gate.observed(30)
    expect(gate.pillUnreadCount).toBeNull()
    expect(gate.allowsMarkingSeen).toBe(true)
  })
})

describe('SummaryGate on leaving (F3)', () => {
  it('a busy group read without touching the pill is read up to the newest message shown', () => {
    const gate = new SummaryGate()
    gate.observed(15)
    gate.newestShown(40)
    gate.newestShown(38)
    expect(gate.seqToMarkOnLeave).toBeNull()
    expect(gate.pillUnreadCount).toBe(15)
    gate.release('screenLeft')
    expect(gate.allowsMarkingSeen).toBe(true)
    expect(gate.pillUnreadCount).toBeNull()
    expect(gate.seqToMarkOnLeave).toBe(40)
  })

  it('leaving before the newest message came on screen reads nothing', () => {
    const gate = new SummaryGate()
    gate.observed(15)
    gate.release('screenLeft')
    expect(gate.allowsMarkingSeen).toBe(true)
    expect(gate.seqToMarkOnLeave).toBeNull()
  })
})

describe('summaryProblem', () => {
  it('maps the server errors to the apps’ texts', () => {
    expect(summaryProblem(new ApiError(400, 'bad_request', 'nothing to summarize'))).toEqual({ title: 'Rien à résumer', message: 'Tu as tout lu.', retry: false })
    expect(summaryProblem(new ApiError(403, 'ai_cloud_disabled', 'no'))).toMatchObject({ title: 'L’IA n’est pas autorisée ici', retry: false })
    expect(summaryProblem(new ApiError(503, 'ai_unavailable', 'off'))).toEqual({ title: 'L’IA est hors ligne', message: 'La messagerie fonctionne, réessaie le résumé plus tard.', retry: true })
    expect(summaryProblem(new ApiError(504, 'ai_timeout', 'slow'))).toEqual({ title: 'L’IA a mis trop de temps', message: 'Le modèle est peut-être en train de démarrer.', retry: true })
    expect(summaryProblem(new ApiError(0, 'network', 'down'))).toEqual({ title: 'Résumé impossible', message: 'Pas de connexion au serveur.', retry: true })
    expect(summaryProblem(new ApiError(403, 'not_member', 'no'))).toEqual({ title: 'Résumé impossible', message: 'Tu ne fais plus partie de cette conversation.', retry: true })
    expect(summaryProblem(new Error('boom'))).toEqual({ title: 'Résumé impossible', message: 'Une erreur est survenue. Réessaie.', retry: true })
  })
})
