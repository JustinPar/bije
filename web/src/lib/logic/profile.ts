import { ApiError } from '../api/client'

// Réglages, « Profil »: my name and photo (port of OnboardingValidation.displayNameError).

/** What is wrong with a display name (the server's rules), null when it is fine. Checked after trimming. */
export function displayNameError(name: string): string | null {
  const trimmed = name.trim()
  if (trimmed === '') return 'Choisis un nom.'
  if ([...trimmed].length > 40) return '40 caractères maximum pour le nom.'
  if (trimmed.includes('@')) return 'Le nom ne peut pas contenir « @ ».'
  if (/\p{Cc}/u.test(trimmed)) return 'Le nom contient un caractère invalide.'
  return null
}

/** French message for a refused name or photo. */
export function profileError(e: unknown): string {
  if (e instanceof ApiError) {
    if (e.status === 0) return 'Enregistrement impossible. Vérifie ta connexion internet.'
    if (e.message.includes('already taken')) return 'Ce nom est déjà pris.'
    if (e.message.includes('display_name')) return 'Ce nom n’est pas valable (1 à 40 caractères, sans @).'
    if (e.code === 'media_invalid') return 'Cette image n’est pas prise en charge.'
    if (e.code === 'media_too_large') return 'Cette image est trop lourde (20 Mo au plus).'
  }
  return 'Enregistrement impossible. Réessaie plus tard.'
}
