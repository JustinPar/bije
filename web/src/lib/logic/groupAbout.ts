import { ApiError } from '../api/client'

// Limits of a group's description and AI instructions (server: conversations.rs).
export const MAX_DESCRIPTION = 500
export const MAX_AI_INSTRUCTIONS = 1000

/** Characters as the server counts them: code points, after trimming. */
export function aboutLength(text: string): number {
  return [...text.trim()].length
}

/** What the PATCH sends: null clears the field. */
export function aboutValue(text: string): string | null {
  const t = text.trim()
  return t === '' ? null : t
}

export type AboutBody = { description?: string | null; ai_instructions?: string | null }

/**
 * The PATCH body: only a field that differs from what the editor opened with, so another admin's change
 * to the other field stays. Empty when nothing changed.
 */
export function aboutChanges(
  description: string,
  aiInstructions: string,
  was: { description?: string | null; ai_instructions?: string | null },
): AboutBody {
  const body: AboutBody = {}
  const d = aboutValue(description)
  const i = aboutValue(aiInstructions)
  if (d !== aboutValue(was.description ?? '')) body.description = d
  if (i !== aboutValue(was.ai_instructions ?? '')) body.ai_instructions = i
  return body
}

/** French message for a failed save of the group's description or AI instructions. */
export function aboutSaveError(e: unknown): string {
  if (e instanceof ApiError) {
    if (e.status === 0) return 'Enregistrement impossible. Vérifie ta connexion internet.'
    if (e.code === 'not_admin') return 'Seuls les admins du groupe peuvent modifier ces informations.'
    return 'Enregistrement impossible. Réessaie.'
  }
  if (e instanceof Error && e.message.startsWith('Le serveur ne gère pas')) return e.message
  return 'Enregistrement impossible. Réessaie.'
}
