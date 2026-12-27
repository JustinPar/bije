import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import type { ServerInfo } from '../api/types'
import {
  MY_SERVER_TEXT, SERVER_PALETTE, derivedServerColor, fallbackServerInfo, pageTitle, paletteColorName, readServerInfo, serverBadge,
  serverInfoChanges, serverNameError, serverSettingsError, serverShortNameError,
} from './serverInfo'

const info = (over: Partial<ServerInfo> = {}): ServerInfo => ({
  name: 'Asso du quartier', short_name: 'Asso', color: '#7c3aed', icon_url: null, updated_at: '2026-12-27T10:15:00Z', ...over,
})

describe('SERVER_PALETTE', () => {
  it('is the server’s 8 colours, in its order, each with a French name', () => {
    expect(SERVER_PALETTE.map((c) => c.hex)).toEqual(['#2450ff', '#0f9f6e', '#e8710a', '#7c3aed', '#db2777', '#0891b2', '#ca8a04', '#475569'])
    expect(new Set(SERVER_PALETTE.map((c) => c.name)).size).toBe(8)
  })
  it('names a colour in any case, null outside the palette', () => {
    expect(paletteColorName('#7C3AED')).toBe('Violet')
    expect(paletteColorName('#123456')).toBeNull()
    expect(paletteColorName(null)).toBeNull()
  })
})

describe('derivedServerColor', () => {
  it('is a palette colour, stable for an address, its case and final slash ignored', () => {
    const color = derivedServerColor('https://bije.example.org')
    expect(SERVER_PALETTE.map((c) => c.hex)).toContain(color)
    expect(derivedServerColor('HTTPS://Bije.Example.org/')).toBe(color)
  })
  it('is FNV-1a 32-bit of the address, modulo 8', () => {
    // FNV-1a("a") = 0xe40c292c → 3826002220 % 8 = 4
    expect(derivedServerColor('a')).toBe(SERVER_PALETTE[4].hex)
  })
  it('spreads different addresses', () => {
    const colors = new Set(['https://a.org', 'https://b.org', 'https://c.org', 'https://d.org', 'https://e.org', 'https://f.org'].map(derivedServerColor))
    expect(colors.size).toBeGreaterThan(1)
  })
})

describe('serverBadge', () => {
  it('shows the icon when there is one', () => {
    expect(serverBadge(info({ icon_url: 'https://x/server/icon?v=1' }), 'https://x')).toEqual({ kind: 'image', url: 'https://x/server/icon?v=1' })
  })
  it('else the short name’s first letter, upper case, on its colour', () => {
    expect(serverBadge(info({ short_name: 'élan' }), 'https://x')).toEqual({ kind: 'letter', letter: 'É', color: '#7c3aed' })
  })
  it('a colour in another case is written lower case', () => {
    expect(serverBadge(info({ color: '#7C3AED' }), 'https://x')).toMatchObject({ color: '#7c3aed' })
  })
  it('without a colour, the one derived from the address', () => {
    expect(serverBadge(info({ color: null }), 'https://bije.example.org')).toMatchObject({ color: derivedServerColor('https://bije.example.org') })
  })
  it('takes a whole emoji as the letter', () => {
    expect(serverBadge(info({ short_name: '🌻 Jardin' }), 'https://x')).toMatchObject({ letter: '🌻' })
  })
})

describe('fallbackServerInfo (an older server: 404)', () => {
  it('takes the host as name and short name (12 characters at most), no icon, no colour', () => {
    expect(fallbackServerInfo('https://bije.pariente.org')).toMatchObject({ name: 'bije.pariente.org', short_name: 'bije.parient', color: null, icon_url: null })
    expect(fallbackServerInfo('http://localhost:8080').name).toBe('localhost:8080')
  })
})

describe('serverNameError / serverShortNameError', () => {
  it('accept 1 to 60 and 1 to 12 characters, trimmed, counted as characters', () => {
    expect(serverNameError('  Asso du quartier ')).toBeNull()
    expect(serverNameError('é'.repeat(60))).toBeNull()
    expect(serverShortNameError('Asso')).toBeNull()
    expect(serverShortNameError('😀'.repeat(12))).toBeNull()
  })
  it('say what is wrong', () => {
    expect(serverNameError('   ')).toBe(MY_SERVER_TEXT.nameEmpty)
    expect(serverNameError('x'.repeat(61))).toBe(MY_SERVER_TEXT.nameTooLong)
    expect(serverNameError('a\u0007b')).toBe(MY_SERVER_TEXT.invalidCharacter)
    expect(serverShortNameError('')).toBe(MY_SERVER_TEXT.shortNameEmpty)
    expect(serverShortNameError('x'.repeat(13))).toBe(MY_SERVER_TEXT.shortNameTooLong)
  })
})

describe('serverInfoChanges', () => {
  it('sends only what changed, trimmed', () => {
    expect(serverInfoChanges(info(), { name: ' Asso du quartier ', short_name: 'Asso', color: '#7c3aed' })).toEqual({})
    expect(serverInfoChanges(info(), { name: 'Les voisins', short_name: ' Voisins ', color: '#2450ff' }))
      .toEqual({ name: 'Les voisins', short_name: 'Voisins', color: '#2450ff' })
  })
  it('a colour is compared in any case, and null clears it', () => {
    expect(serverInfoChanges(info(), { name: 'Asso du quartier', short_name: 'Asso', color: '#7C3AED' })).toEqual({})
    expect(serverInfoChanges(info(), { name: 'Asso du quartier', short_name: 'Asso', color: null })).toEqual({ color: null })
  })
})

describe('serverSettingsError', () => {
  it('maps the server’s answers to French', () => {
    expect(serverSettingsError(new ApiError(403, 'forbidden', 'x'))).toBe('Seul l’administrateur du serveur peut changer ces réglages.')
    expect(serverSettingsError(new ApiError(400, 'bad_request', 'name must be 1 to 60 characters'))).toBe(MY_SERVER_TEXT.invalid)
    expect(serverSettingsError(new ApiError(400, 'bad_request', 'media must be a still image you uploaded'))).toBe('Cette image n’est pas prise en charge.')
    expect(serverSettingsError(new ApiError(400, 'media_invalid', 'x'))).toBe('Cette image n’est pas prise en charge.')
    expect(serverSettingsError(new ApiError(413, 'media_too_large', 'media too large'))).toBe('Cette image est trop lourde (20 Mo au plus).')
    expect(serverSettingsError(new ApiError(404, 'not_found', 'x'))).toBe('Le serveur ne gère pas encore ces réglages. Réessaie après sa mise à jour.')
    expect(serverSettingsError(new ApiError(0, 'network', 'x'))).toBe('Enregistrement impossible. Vérifie ta connexion internet.')
    expect(serverSettingsError(new Error('x'))).toBe('Enregistrement impossible. Réessaie plus tard.')
  })
})

describe('pageTitle', () => {
  it('is the server’s name, with the unread count first', () => {
    expect(pageTitle('Asso du quartier', 0)).toBe('Asso du quartier')
    expect(pageTitle('Asso du quartier', 3)).toBe('(3) Asso du quartier')
  })
  it('is « Bije » until the name is known', () => {
    expect(pageTitle(null, 0)).toBe('Bije')
    expect(pageTitle(null, 2)).toBe('(2) Bije')
  })
})

describe('readServerInfo', () => {
  it('gives the answer, the host on a 404, null on another failure', async () => {
    expect(await readServerInfo(async () => info(), 'https://x.org')).toEqual(info())
    expect(await readServerInfo(async () => { throw new ApiError(404, 'not_found', 'x') }, 'https://x.org')).toMatchObject({ name: 'x.org' })
    expect(await readServerInfo(async () => { throw new ApiError(0, 'network', 'x') }, 'https://x.org')).toBeNull()
  })
})
