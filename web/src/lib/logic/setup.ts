// A new server (docs/superpowers/specs/2026-12-27-one-click-server-design.md §1): while it has no human account,
// the sign-in screen becomes « Ce serveur est neuf ». With a setup code (`SETUP_CODE`), the first account is created
// here, the code sent as `invite_code`; without one, the first invitation link is in the server's logs.

import { ApiError } from '../api/client'
import type { AuthSetup } from '../api/types'

export const SETUP_TEXT = {
  title: 'Ce serveur est neuf',
  intro: 'Crée le premier compte : il administrera ce serveur.',
  codeLabel: "Code d'installation",
  codeHelp: 'Il est dans les variables de ton serveur (SETUP_CODE).',
  create: 'Créer le compte',
  logs: 'Ouvre le lien de première invitation écrit dans les logs du serveur.',
  invalidCode: 'Ce code d’installation n’est pas le bon, ou le premier compte existe déjà.',
} as const

export const REGISTER_TEXT = {
  invalidInvite: 'Cette invitation n’est plus valable. Demande un nouveau lien.',
} as const

/** `setupCode`: the first account is created with the setup code; `logs`: with the link in the logs; `none`: the usual sign-in. */
export type FirstAccountMode = 'setupCode' | 'logs' | 'none'

/** Any failure (a server older than `/auth/setup` answers 404) keeps the usual sign-in. */
export async function firstAccountMode(setup: () => Promise<AuthSetup>): Promise<FirstAccountMode> {
  try {
    const answer = await setup()
    if (!answer.needs_first_account) return 'none'
    return answer.setup_code ? 'setupCode' : 'logs'
  } catch {
    return 'none'
  }
}

/** Why `POST /auth/web/register` failed; `invalidInvite` is what a refused code means on this screen. */
export function registerError(error: unknown, invalidInvite: string): string {
  const message = error instanceof ApiError ? error.message : ''
  return error instanceof ApiError && error.code === 'invalid_invite' ? invalidInvite
    : message.includes('already taken') ? 'Ce nom est déjà pris.'
    : message.includes('password') ? 'Le mot de passe doit faire au moins 8 caractères.'
    : message.includes('display_name') ? 'Ce nom n’est pas valable (1 à 40 caractères, sans @).'
    : error instanceof ApiError && error.code === 'rate_limited' ? 'Trop d’essais. Réessaie dans un moment.'
    : 'Inscription impossible. Vérifie ta connexion internet.'
}
