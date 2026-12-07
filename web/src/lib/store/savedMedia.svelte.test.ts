// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { flushSync } from 'svelte'
import { MAX_SAVED_MARKS, SavedMedia } from './savedMedia.svelte'

beforeEach(() => localStorage.clear())
afterEach(() => vi.restoreAllMocks())

describe('SavedMedia', () => {
  it('keeps the marks of an account in this browser', () => {
    const saved = new SavedMedia('lea')
    expect(saved.has('p1')).toBe(false)
    saved.mark('p1')
    saved.mark('p1')
    expect(saved.has('p1')).toBe(true)
    expect(saved.has(null)).toBe(false)
    expect(JSON.parse(localStorage.getItem('bije.savedMedia.lea')!)).toEqual(['p1'])
    expect(new SavedMedia('lea').has('p1')).toBe(true)
  })

  it('another account never sees them: its session drops them', () => {
    new SavedMedia('lea').mark('p1')
    const tom = new SavedMedia('tom')
    expect(tom.has('p1')).toBe(false)
    expect(localStorage.getItem('bije.savedMedia.lea')).toBeNull()
  })

  it('forgets them at sign-out, and marks nothing after', () => {
    const saved = new SavedMedia('lea')
    saved.mark('p1')
    saved.clear()
    expect(saved.has('p1')).toBe(false)
    saved.mark('p2')
    expect(saved.has('p2')).toBe(false)
    expect(localStorage.getItem('bije.savedMedia.lea')).toBeNull()
  })

  it('adds to what another tab stored meanwhile', () => {
    const saved = new SavedMedia('lea')
    new SavedMedia('lea').mark('other-tab')
    saved.mark('p1')
    expect(JSON.parse(localStorage.getItem('bije.savedMedia.lea')!)).toEqual(['other-tab', 'p1'])
  })

  it('keeps the newest marks only', () => {
    localStorage.setItem('bije.savedMedia.lea', JSON.stringify(Array.from({ length: MAX_SAVED_MARKS }, (_, i) => `old${i}`)))
    new SavedMedia('lea').mark('new')
    const kept = JSON.parse(localStorage.getItem('bije.savedMedia.lea')!)
    expect(kept).toHaveLength(MAX_SAVED_MARKS)
    expect([kept[0], kept.at(-1)]).toEqual(['old1', 'new'])
  })

  it('works for the page when the storage is blocked or holds something else', () => {
    localStorage.setItem('bije.savedMedia.lea', '{"pas": "une liste"}')
    expect(new SavedMedia('lea').has('pas')).toBe(false)
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => { throw new Error('blocked') })
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => { throw new Error('blocked') })
    const saved = new SavedMedia('lea')
    saved.mark('p1')
    expect(saved.has('p1')).toBe(true)
  })

  it('is reactive', () => {
    const saved = new SavedMedia('lea')
    const seen: boolean[] = []
    const stop = $effect.root(() => {
      $effect(() => {
        seen.push(saved.has('p1'))
      })
    })
    flushSync()
    saved.mark('p1')
    flushSync()
    saved.clear()
    flushSync()
    expect(seen).toEqual([false, true, false])
    stop()
  })
})
