import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { Conversation, ServerInfo } from '../api/types'
import { cloudAi, cloudAiHint, cloudAiQuestion, isAiNotAllowed } from './aiConsent'

const info = (ai_service: ServerInfo['ai_service']): ServerInfo => ({ name: 'A', short_name: 'A', color: null, icon_url: null, updated_at: '2026-12-28T10:00:00Z', ai_service })
const group = (ai_cloud_provider?: string | null): Conversation => ({
  id: 'g', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-12-28T10:00:00Z', ai_cloud_provider,
})
const MISTRAL = { id: 'mistral', name: 'Mistral' }

describe('cloudAi', () => {
  it('is nothing with a self-hosted AI, an older server, or before the server’s info', () => {
    expect(cloudAi(group(null), info(null))).toBeNull()
    expect(cloudAi(group('mistral'), info(null))).toBeNull()
    expect(cloudAi(group(null), info(undefined))).toBeNull()
    expect(cloudAi(group(undefined), info(MISTRAL))).toBeNull()
    expect(cloudAi(group('mistral'), null)).toBeNull()
  })
  it('is allowed for the very service in use only', () => {
    expect(cloudAi(group('mistral'), info(MISTRAL))).toEqual({ service: MISTRAL, allowed: true })
    expect(cloudAi(group(null), info(MISTRAL))?.allowed).toBe(false)
    expect(cloudAi(group('openai'), info(MISTRAL))?.allowed).toBe(false)
  })
  it('is never allowed in a direct conversation', () => {
    expect(cloudAi({ ...group('mistral'), kind: 'direct' }, info(MISTRAL))?.allowed).toBe(false)
  })
})

describe('the texts', () => {
  it('name the service, and say old messages may go too', () => {
    expect(cloudAiQuestion(MISTRAL).title).toBe('Autoriser l’IA avec Mistral ?')
    expect(cloudAiQuestion(MISTRAL).message).toContain('y compris les anciens')
    for (const ai of [{ service: MISTRAL, allowed: true }, { service: MISTRAL, allowed: false }]) {
      for (const [isGroup, isAdmin] of [[true, true], [true, false], [false, false]]) expect(cloudAiHint(ai, isGroup, isAdmin)).toContain('Mistral')
    }
  })
  it('recognise the refusal', () => {
    expect(isAiNotAllowed(new ApiError(403, 'ai_cloud_disabled', ''))).toBe(true)
    expect(isAiNotAllowed(new ApiError(403, 'not_member', ''))).toBe(false)
    expect(isAiNotAllowed(new Error('x'))).toBe(false)
  })
})
