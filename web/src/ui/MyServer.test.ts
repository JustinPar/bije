// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import MyServer from './MyServer.svelte'
import { ApiError } from '../lib/api/client'
import type { ServerInfo } from '../lib/api/types'
import type { Session } from '../lib/session.svelte'

afterEach(() => cleanup())

const INFO: ServerInfo = { name: 'Asso du quartier', short_name: 'Asso', color: '#7c3aed', icon_url: null, updated_at: '2026-12-27T10:00:00Z' }

function fakeSession(updateServerInfo = vi.fn(async function (this: { serverInfo: ServerInfo }, changes: Partial<ServerInfo>) { this.serverInfo = { ...INFO, ...changes } })) {
  return { serverInfo: INFO, updateServerInfo, setServerIcon: vi.fn(), removeServerIcon: vi.fn() } as unknown as Session & { updateServerInfo: ReturnType<typeof vi.fn> }
}

describe('« Mon serveur »', () => {
  it('offers « Aucune » and the 8 colours as named round buttons, the current one checked', () => {
    render(MyServer, { props: { session: fakeSession(), info: INFO } })
    const swatches = screen.getAllByRole('radio')
    expect(swatches.map((s) => s.getAttribute('aria-label'))).toEqual(['Aucune', 'Bleu', 'Vert', 'Orange', 'Violet', 'Rose', 'Turquoise', 'Moutarde', 'Ardoise'])
    expect(screen.getByRole('radio', { name: 'Violet' }).getAttribute('aria-checked')).toBe('true')
    expect(screen.getByText('Ces réglages sont visibles par tous ses membres.')).toBeTruthy()
    expect((screen.getByTestId('my-server-save') as HTMLButtonElement).disabled).toBe(true)
  })

  it('sends only what changed, and the preview follows the form', async () => {
    const session = fakeSession()
    render(MyServer, { props: { session, info: INFO } })
    await fireEvent.input(screen.getByTestId('my-server-short-name'), { target: { value: ' Voisins ' } })
    await fireEvent.click(screen.getByRole('radio', { name: 'Bleu' }))
    expect(screen.getByTestId('my-server-preview').textContent).toContain('Voisins')
    expect(screen.getAllByText('V').length).toBeGreaterThan(0)
    await fireEvent.click(screen.getByTestId('my-server-save'))
    await waitFor(() => expect(session.updateServerInfo).toHaveBeenCalledWith({ short_name: 'Voisins', color: '#2450ff' }))
  })

  it('« Aucune » sends color: null, and is checked without a colour', async () => {
    const session = fakeSession()
    render(MyServer, { props: { session, info: INFO } })
    await fireEvent.click(screen.getByRole('radio', { name: 'Aucune' }))
    expect(screen.getByRole('radio', { name: 'Aucune' }).getAttribute('aria-checked')).toBe('true')
    await fireEvent.click(screen.getByTestId('my-server-save'))
    await waitFor(() => expect(session.updateServerInfo).toHaveBeenCalledWith({ color: null }))
  })

  it('the colours are one tab stop (the checked one); the arrows move and check', async () => {
    render(MyServer, { props: { session: fakeSession(), info: INFO } })
    const radios = () => screen.getAllByRole('radio')
    expect(radios().map((r) => r.getAttribute('tabindex'))).toEqual(['-1', '-1', '-1', '-1', '0', '-1', '-1', '-1', '-1'])
    const violet = screen.getByRole('radio', { name: 'Violet' })
    violet.focus()
    await fireEvent.keyDown(violet, { key: 'ArrowRight' })
    expect(screen.getByRole('radio', { name: 'Rose' }).getAttribute('aria-checked')).toBe('true')
    expect(document.activeElement).toBe(screen.getByRole('radio', { name: 'Rose' }))
    expect(screen.getByRole('radio', { name: 'Rose' }).getAttribute('tabindex')).toBe('0')
    await fireEvent.keyDown(document.activeElement!, { key: 'ArrowUp' })
    await fireEvent.keyDown(document.activeElement!, { key: 'ArrowLeft' })
    expect(document.activeElement).toBe(screen.getByRole('radio', { name: 'Orange' }))
    await fireEvent.keyDown(document.activeElement!, { key: 'Home' })
    expect(document.activeElement).toBe(screen.getByRole('radio', { name: 'Aucune' }))
    await fireEvent.keyDown(document.activeElement!, { key: 'ArrowLeft' })
    expect(document.activeElement).toBe(screen.getByRole('radio', { name: 'Ardoise' }))
    expect(radios().filter((r) => r.getAttribute('aria-checked') === 'true')).toHaveLength(1)
  })

  it('counts characters, not UTF-16 units (no maxlength)', async () => {
    const session = fakeSession()
    render(MyServer, { props: { session, info: INFO } })
    const short = screen.getByTestId('my-server-short-name') as HTMLInputElement
    expect(short.hasAttribute('maxlength')).toBe(false)
    expect(screen.getByTestId('my-server-name').hasAttribute('maxlength')).toBe(false)
    await fireEvent.input(short, { target: { value: '😀'.repeat(12) } })
    expect((screen.getByTestId('my-server-save') as HTMLButtonElement).disabled).toBe(false)
    await fireEvent.input(short, { target: { value: '😀'.repeat(13) } })
    expect((screen.getByTestId('my-server-save') as HTMLButtonElement).disabled).toBe(true)
  })

  it('keeps a wrong name from being sent', async () => {
    render(MyServer, { props: { session: fakeSession(), info: INFO } })
    await fireEvent.input(screen.getByTestId('my-server-short-name'), { target: { value: '' } })
    expect((screen.getByTestId('my-server-save') as HTMLButtonElement).disabled).toBe(true)
  })

  it('says why the server refused', async () => {
    const session = fakeSession(vi.fn().mockRejectedValue(new ApiError(403, 'forbidden', 'x')))
    render(MyServer, { props: { session, info: INFO } })
    await fireEvent.input(screen.getByTestId('my-server-name'), { target: { value: 'Les voisins' } })
    await fireEvent.click(screen.getByTestId('my-server-save'))
    expect((await screen.findByRole('alert')).textContent).toBe('Seul l’administrateur du serveur peut changer ces réglages.')
  })

  it('« Retirer » only with a logo', async () => {
    const session = fakeSession()
    const { unmount } = render(MyServer, { props: { session, info: INFO } })
    expect(screen.queryByTestId('my-server-remove-photo')).toBeNull()
    unmount()
    render(MyServer, { props: { session, info: { ...INFO, icon_url: 'https://x/server/icon?v=1' } } })
    await fireEvent.click(screen.getByTestId('my-server-remove-photo'))
    expect(session.removeServerIcon).toHaveBeenCalled()
  })
})
