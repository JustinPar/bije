// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import Register from './Register.svelte'
import { Api } from '../lib/api/client'

afterEach(() => cleanup())

describe('Register (#3)', () => {
  it("« Créer mon compte » waits for « J'accepte les conditions d'utilisation », then sends accepted_terms", async () => {
    const api = new Api()
    const register = vi.spyOn(api, 'register').mockResolvedValue({ user: { id: 'u', display_name: 'Léa', avatar_media_id: null, kind: 'human' }, device_id: 'd' } as never)
    const onSignedIn = vi.fn()
    render(Register, { props: { api, code: 'abc', onSignedIn } })
    await fireEvent.input(screen.getByLabelText('Ton nom'), { target: { value: 'Léa' } })
    await fireEvent.input(screen.getByLabelText('Mot de passe'), { target: { value: 'motdepasse' } })
    const button = screen.getByRole('button', { name: 'Créer mon compte' }) as HTMLButtonElement
    expect(button.disabled).toBe(true)
    expect(screen.getByRole('link', { name: "conditions d'utilisation" }).getAttribute('href')).toBe('/conditions.html')
    await fireEvent.click(screen.getByTestId('register-terms'))
    expect(button.disabled).toBe(false)
    await fireEvent.click(button)
    await waitFor(() => expect(onSignedIn).toHaveBeenCalled())
    expect(register).toHaveBeenCalledWith('abc', 'Léa', 'motdepasse', expect.any(String), true)
  })
})
