import type { Uuid } from '../api/types'

// A group's picture (the contract's « Group emoji » under PATCH /conversations/{id}): its photo, else its emoji drawn
// on the round tinted background, else the default group symbol. The server never sets both.

/** What a group carries: a `Conversation` or a `PublicConversation`. */
interface GroupPicture {
  avatar_media_id: Uuid | null
  /** Absent from an older server or from a copy kept before the field: no emoji. */
  avatar_emoji?: string | null
}

/** The emoji drawn for a group: none when it has a photo, or without one. Not a photo: nothing opens it large. */
export function groupEmoji(group: GroupPicture): string | null {
  return group.avatar_media_id ? null : group.avatar_emoji ?? null
}

/** The photo menu's « Retirer » entry (it removes either): named after what the group shows, null with nothing set. */
export function removePictureLabel(group: GroupPicture): string | null {
  if (groupEmoji(group)) return 'Retirer l’emoji'
  return group.avatar_media_id ? 'Retirer la photo' : null
}
