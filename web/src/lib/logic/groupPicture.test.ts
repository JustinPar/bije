import { describe, expect, it } from 'vitest'
import { groupEmoji, removePictureLabel } from './groupPicture'

// The contract's « Group emoji » (PATCH /conversations/{id}): a group shows its photo, else its emoji, else the
// default group symbol.
describe('group picture', () => {
  it('draws the emoji of a group without a photo', () => {
    expect(groupEmoji({ avatar_media_id: null, avatar_emoji: '🏡' })).toBe('🏡')
  })

  it('the photo wins, and nothing set draws the default symbol', () => {
    expect(groupEmoji({ avatar_media_id: 'p1', avatar_emoji: '🏡' })).toBeNull()
    expect(groupEmoji({ avatar_media_id: 'p1', avatar_emoji: null })).toBeNull()
    expect(groupEmoji({ avatar_media_id: null, avatar_emoji: null })).toBeNull()
  })

  it('an older server, or a copy kept before the emoji, has no field: no emoji', () => {
    expect(groupEmoji({ avatar_media_id: null })).toBeNull()
  })

  it('« Retirer » names what the group shows, and is not offered without a picture', () => {
    expect(removePictureLabel({ avatar_media_id: null, avatar_emoji: '🏡' })).toBe('Retirer l’emoji')
    expect(removePictureLabel({ avatar_media_id: 'p1', avatar_emoji: null })).toBe('Retirer la photo')
    expect(removePictureLabel({ avatar_media_id: 'p1' })).toBe('Retirer la photo')
    expect(removePictureLabel({ avatar_media_id: null, avatar_emoji: null })).toBeNull()
    expect(removePictureLabel({ avatar_media_id: null })).toBeNull()
  })
})
