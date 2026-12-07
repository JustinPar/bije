import { describe, expect, it } from 'vitest'
import { isWebUrl, shownLinkPreview } from './linkPreview'
import type { LinkPreview } from '../api/types'

const card = (url: string): LinkPreview => ({
  url, site_name: null, title: 'Titre', description: null, image_media_id: null, image_width: null, image_height: null,
})

describe('link preview', () => {
  it('only opens http and https links, any case', () => {
    expect(isWebUrl('https://exemple.fr/a')).toBe(true)
    expect(isWebUrl('HTTP://exemple.fr')).toBe(true)
    expect(isWebUrl('javascript:alert(1)')).toBe(false)
    expect(isWebUrl(' javascript:alert(1)')).toBe(false)
    expect(isWebUrl('data:text/html,x')).toBe(false)
    expect(isWebUrl('httpx://exemple.fr')).toBe(false)
    expect(isWebUrl('')).toBe(false)
  })
  it('shows no card for another scheme, a missing preview or a deleted message', () => {
    expect(shownLinkPreview(card('https://exemple.fr'), false)?.url).toBe('https://exemple.fr')
    expect(shownLinkPreview(card('javascript:alert(1)'), false)).toBeNull()
    expect(shownLinkPreview(card('https://exemple.fr'), true)).toBeNull()
    expect(shownLinkPreview(null, false)).toBeNull()
    expect(shownLinkPreview(undefined, false)).toBeNull()
  })
})
