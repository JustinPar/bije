import type { User, Uuid } from '../api/types'

// « Voir un avatar en grand » (#28, port of AvatarViewer.swift): which photo an avatar opens.

/** A person's photo; none for an AI (drawn with its icon) or without a photo. */
export function personPhoto(user: User | undefined | null): Uuid | null {
  if (!user || user.kind === 'bot') return null
  return user.avatar_media_id ?? null
}

/** A conversation's avatar: the group's photo, or in a direct conversation the other person's. A group's emoji is not
 * a photo: nothing opens. */
export function conversationPhoto(isGroup: boolean, groupPhoto: Uuid | null, other: User | undefined | null): Uuid | null {
  return isGroup ? groupPhoto : personPhoto(other)
}
