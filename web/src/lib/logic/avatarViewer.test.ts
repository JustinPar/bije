import { describe, expect, it } from 'vitest'
import type { User } from '../api/types'
import { conversationPhoto, personPhoto } from './avatarViewer'

const user = (over: Partial<User> = {}): User => ({ id: 'u', display_name: 'Léa', avatar_media_id: 'm1', kind: 'human', ...over })

// Ported from AvatarViewer.swift (#28): only a real photo opens, never the AI's drawn icon.
describe('avatar viewer', () => {
  it('opens a person’s photo, not an AI’s nor a missing one', () => {
    expect(personPhoto(user())).toBe('m1')
    expect(personPhoto(user({ avatar_media_id: null }))).toBeNull()
    expect(personPhoto(user({ kind: 'bot' }))).toBeNull()
    expect(personPhoto(undefined)).toBeNull()
  })
  it('opens the group’s photo, or the other person’s in a direct conversation', () => {
    expect(conversationPhoto(true, 'g1', user())).toBe('g1')
    expect(conversationPhoto(true, null, user())).toBeNull()
    expect(conversationPhoto(false, null, user())).toBe('m1')
    expect(conversationPhoto(false, null, user({ kind: 'bot' }))).toBeNull()
    expect(conversationPhoto(false, null, undefined)).toBeNull()
  })
})
