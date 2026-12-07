import type { LinkPreview } from '../api/types'

/** True for an `http://` or `https://` URL (any case): the only links a card may open. */
export function isWebUrl(url: string): boolean {
  return /^https?:\/\//i.test(url)
}

/** The card to show under a message: none when deleted, absent, or not a web link. */
export function shownLinkPreview(preview: LinkPreview | null | undefined, deleted: boolean): LinkPreview | null {
  return preview && !deleted && isWebUrl(preview.url) ? preview : null
}
