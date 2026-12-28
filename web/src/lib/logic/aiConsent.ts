// An outside AI service (`ai_service` of `GET /server/info`) reads a group only once one of its admins allowed that very
// service, and never a direct conversation (docs/superpowers/specs/2026-12-28-ai-providers-design.md, « Accord »).
// On a server whose AI runs at home there is nothing to allow, nothing is shown.

import { ApiError } from '../api/client'
import type { AiService, Conversation, ServerInfo } from '../api/types'

/** The refused AI, wherever it was asked. */
export const AI_NOT_ALLOWED = 'L’IA de ce serveur passe par un service extérieur : elle ne lit que les groupes dont un admin l’a autorisée, jamais les discussions à deux.'

export function isAiNotAllowed(error: unknown): boolean {
  return error instanceof ApiError && error.code === 'ai_cloud_disabled'
}

export interface CloudAi {
  service: AiService
  /** This very service is allowed here; false after a change of service, until an admin allows the new one. */
  allowed: boolean
}

/** null: the server's AI is not an outside service, or the server is older than this. */
export function cloudAi(conversation: Conversation, info: ServerInfo | null): CloudAi | null {
  const service = info?.ai_service
  if (!service || conversation.ai_cloud_provider === undefined) return null
  return { service, allowed: conversation.kind === 'group' && conversation.ai_cloud_provider === service.id }
}

export function cloudAiTitle(service: AiService): string {
  return `IA de Bije avec ${service.name}`
}

/** Under the switch, or the state a member sees. */
export function cloudAiHint(ai: CloudAi, isGroup: boolean, isAdmin: boolean): string {
  if (!isGroup) return `L’IA de ce serveur passe par ${ai.service.name}, un service extérieur : elle ne lit jamais les discussions à deux.`
  if (ai.allowed) return `Des messages de ce groupe peuvent être envoyés à ${ai.service.name}, un service extérieur à ce serveur.`
  return isAdmin
    ? `Sans ton accord, rien de ce groupe n’est envoyé à ${ai.service.name}, et @ia n’y répond pas.`
    : `Rien de ce groupe n’est envoyé à ${ai.service.name}, et @ia n’y répond pas. Un admin peut l’autoriser.`
}

/** What the admin agrees to, for everyone in the group. */
export function cloudAiQuestion(service: AiService): { title: string; message: string; button: string } {
  return {
    title: `Autoriser l’IA avec ${service.name} ?`,
    message: `Des messages de ce groupe, y compris les anciens, pourront être envoyés à ${service.name}, un service extérieur à ce serveur : pour répondre à @ia, résumer, traduire, chercher, `
      + 'tenir la mémoire de l’IA et repérer les sorties proposées. Une ligne dans la conversation préviendra tous les membres.',
    button: 'Autoriser',
  }
}
