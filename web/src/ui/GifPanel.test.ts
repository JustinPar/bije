// @vitest-environment jsdom
import { fireEvent, render, screen } from '@testing-library/svelte'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import GifPanel from './GifPanel.svelte'
import type { GifPage } from '../lib/api/types'

const page = (titles: string[]): GifPage => ({ items: titles.map((t, i) => ({ id: `g${i}`, title: t, width: 1, height: 1 })), has_next: false })

describe('GifPanel', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('names KLIPY, shows the trends, the errors, and hands the GIF touched', async () => {
    const picked: string[] = []
    const load = async (q: string) => {
      if (q === 'panne') throw new Error('503')
      if (q === 'rien') return page([])
      return page(q ? ['Chat qui danse'] : ['Bravo', ''])
    }
    render(GifPanel, { load, onPick: (g) => picked.push(g.id), onClose: () => {} })
    const field = screen.getByTestId('gif-search')
    expect(field.getAttribute('placeholder')).toBe('Rechercher sur KLIPY')
    expect(screen.getByAltText('Propulsé par KLIPY')).toBeTruthy()
    await vi.advanceTimersByTimeAsync(0)
    expect(screen.getByRole('button', { name: 'Bravo' })).toBeTruthy()
    expect(screen.getByRole('button', { name: 'GIF' })).toBeTruthy()

    await fireEvent.input(field, { target: { value: 'panne' } })
    await vi.advanceTimersByTimeAsync(400)
    expect(screen.getByTestId('gif-message').textContent).toBe('Recherche de GIF indisponible pour le moment')
    await fireEvent.input(field, { target: { value: 'rien' } })
    await vi.advanceTimersByTimeAsync(400)
    expect(screen.getByTestId('gif-message').textContent).toBe('Aucun GIF trouvé')
    await fireEvent.input(field, { target: { value: 'chat' } })
    await vi.advanceTimersByTimeAsync(400)
    await fireEvent.click(screen.getByRole('button', { name: 'Chat qui danse' }))
    expect(picked).toEqual(['g0'])
  })
})
