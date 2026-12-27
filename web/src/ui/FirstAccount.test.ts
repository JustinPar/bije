// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import FirstAccount from './FirstAccount.svelte'
import { Api, ApiError } from '../lib/api/client'

afterEach(() => cleanup())

describe('« Ce serveur est neuf »', () => {
  it('creates the first account with the setup code sent as the invitation', async () => {
    const api = new Api()
    const register = vi.spyOn(api, 'register').mockResolvedValue({ user: { id: 'u', display_name: 'Léa', avatar_media_id: null, kind: 'human' }, device_id: 'd' } as never)
    const onSignedIn = vi.fn()
    render(FirstAccount, { props: { api, withCode: true, onSignedIn } })
    expect(screen.getByRole('heading', { name: 'Ce serveur est neuf' })).toBeTruthy()
    const code = screen.getByLabelText("Code d'installation")
    expect(code.getAttribute('aria-describedby')).toBe('setup-code-help')
    expect(document.getElementById('setup-code-help')?.textContent).toBe('Il est dans les variables de ton serveur (SETUP_CODE).')
    await fireEvent.input(code, { target: { value: ' s3cr3t-setup-code ' } })
    await fireEvent.input(screen.getByLabelText('Ton nom'), { target: { value: 'Léa' } })
    await fireEvent.input(screen.getByLabelText('Mot de passe'), { target: { value: 'motdepasse' } })
    const button = screen.getByRole('button', { name: 'Créer le compte' }) as HTMLButtonElement
    expect(button.disabled).toBe(true)
    await fireEvent.click(screen.getByTestId('first-account-terms'))
    await fireEvent.click(button)
    await waitFor(() => expect(onSignedIn).toHaveBeenCalled())
    expect(register).toHaveBeenCalledWith('s3cr3t-setup-code', 'Léa', 'motdepasse', expect.any(String), true)
  })

  it('a wrong code says so', async () => {
    const api = new Api()
    vi.spyOn(api, 'register').mockRejectedValue(new ApiError(400, 'invalid_invite', 'invalid invite'))
    render(FirstAccount, { props: { api, withCode: true, onSignedIn: () => {} } })
    await fireEvent.input(screen.getByLabelText("Code d'installation"), { target: { value: 'nope' } })
    await fireEvent.input(screen.getByLabelText('Ton nom'), { target: { value: 'Léa' } })
    await fireEvent.input(screen.getByLabelText('Mot de passe'), { target: { value: 'motdepasse' } })
    await fireEvent.click(screen.getByTestId('first-account-terms'))
    await fireEvent.click(screen.getByRole('button', { name: 'Créer le compte' }))
    expect((await screen.findByRole('alert')).textContent).toContain('code d’installation')
  })

  it('without a setup code, points to the logs and has no form', () => {
    render(FirstAccount, { props: { api: new Api(), withCode: false, onSignedIn: () => {} } })
    expect(screen.getByTestId('first-account-logs').textContent).toBe('Ouvre le lien de première invitation écrit dans les logs du serveur.')
    expect(screen.queryByRole('button', { name: 'Créer le compte' })).toBeNull()
  })
})
