// Saving photos (docs/superpowers/specs/2026-10-20-media-links-files-design.md), the rule the menu follows:
// `save_offer.menu` of contract/cases/save_photos.json. The web neither saves on its own nor has the swipe, so
// `auto_save` and `save_offer.swipe_left` are the phones' only.

import type { Message } from '../api/types'

/** « Enregistrer la photo » (or le GIF) in the menu: an uploaded photo, not deleted, not already saved in this browser. */
export function offersSave(message: Message, saved: boolean): boolean {
  return message.kind === 'image' && !message.deleted_at && message.media_id !== null && !saved
}
