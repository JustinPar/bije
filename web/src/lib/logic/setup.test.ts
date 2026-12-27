import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { REGISTER_TEXT, SETUP_TEXT, firstAccountMode, registerError } from './setup'

describe('« Ce serveur est neuf »', () => {
  it('asks for the setup code, points to the logs, or keeps the usual sign-in', async () => {
    expect(await firstAccountMode(async () => ({ needs_first_account: true, setup_code: true }))).toBe('setupCode')
    expect(await firstAccountMode(async () => ({ needs_first_account: true, setup_code: false }))).toBe('logs')
    expect(await firstAccountMode(async () => ({ needs_first_account: false, setup_code: true }))).toBe('none')
    expect(await firstAccountMode(async () => ({ needs_first_account: false, setup_code: false }))).toBe('none')
  })

  it('an older server (404), a refusal or no network: the usual sign-in', async () => {
    expect(await firstAccountMode(async () => { throw new ApiError(404, 'not_found', 'Not Found') })).toBe('none')
    expect(await firstAccountMode(async () => { throw new ApiError(429, 'rate_limited', 'slow down') })).toBe('none')
    expect(await firstAccountMode(async () => { throw new ApiError(0, 'network', 'network unreachable') })).toBe('none')
  })

  it('has the texts of the other clients', () => {
    expect(SETUP_TEXT.title).toBe('Ce serveur est neuf')
    expect(SETUP_TEXT.intro).toBe('Crée le premier compte : il administrera ce serveur.')
    expect(SETUP_TEXT.codeLabel).toBe("Code d'installation")
    expect(SETUP_TEXT.codeHelp).toBe('Il est dans les variables de ton serveur (SETUP_CODE).')
    expect(SETUP_TEXT.create).toBe('Créer le compte')
    expect(SETUP_TEXT.logs).toBe('Ouvre le lien de première invitation écrit dans les logs du serveur.')
  })
})

describe('registerError', () => {
  const error = (status: number, code: string, message: string) => new ApiError(status, code, message)

  it('a wrong code says so, with the words of the screen', () => {
    expect(registerError(error(400, 'invalid_invite', 'invalid invite'), REGISTER_TEXT.invalidInvite)).toBe(REGISTER_TEXT.invalidInvite)
    expect(registerError(error(400, 'invalid_invite', 'invalid invite'), SETUP_TEXT.invalidCode)).toBe(SETUP_TEXT.invalidCode)
  })

  it('the name, the password, too many tries, the network', () => {
    expect(registerError(error(409, 'conflict', 'display_name already taken'), '')).toBe('Ce nom est déjà pris.')
    expect(registerError(error(400, 'bad_request', 'password too short'), '')).toBe('Le mot de passe doit faire au moins 8 caractères.')
    expect(registerError(error(400, 'bad_request', 'invalid display_name'), '')).toBe('Ce nom n’est pas valable (1 à 40 caractères, sans @).')
    expect(registerError(error(429, 'rate_limited', 'slow down'), '')).toBe('Trop d’essais. Réessaie dans un moment.')
    expect(registerError(new Error('offline'), '')).toBe('Inscription impossible. Vérifie ta connexion internet.')
  })
})
