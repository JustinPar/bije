// « Déjà enregistrée » (docs/superpowers/specs/2026-10-20-media-links-files-design.md): the photos and files this
// browser saved, for one account. The browser does not tell whether a download was cancelled, so a media counts as
// saved once its download is asked. Kept in localStorage (`bije.savedMedia.<user id>`), forgotten at sign-out;
// another account's marks are dropped when a session starts. Blocked storage keeps them for this page only.

const PREFIX = 'bije.savedMedia.'
/** The newest marks kept: the oldest go first. */
export const MAX_SAVED_MARKS = 5_000

export class SavedMedia {
  private ids: Record<string, true> = $state({})
  private readonly key: string
  private closed = false

  constructor(userId: string) {
    this.key = PREFIX + userId
    dropOthers(this.key)
    for (const id of stored(this.key)) this.ids[id] = true
  }

  has(mediaId: string | null | undefined): boolean {
    return !!mediaId && this.ids[mediaId] === true
  }

  mark(mediaId: string): void {
    if (this.closed) return
    this.ids[mediaId] = true
    // Added to what is stored, which another tab may have changed since this one read it.
    const kept = stored(this.key).filter((id) => id !== mediaId)
    kept.push(mediaId)
    try {
      localStorage.setItem(this.key, JSON.stringify(kept.slice(-MAX_SAVED_MARKS)))
    } catch {
      // Storage blocked or full: the mark stays for this page.
    }
  }

  /** Signed out: this browser forgets the account's marks. */
  clear(): void {
    this.closed = true
    this.ids = {}
    try {
      localStorage.removeItem(this.key)
    } catch {
      // Storage blocked: nothing was kept there either.
    }
  }
}

function stored(key: string): string[] {
  try {
    const value: unknown = JSON.parse(localStorage.getItem(key) ?? '[]')
    return Array.isArray(value) ? value.filter((id): id is string => typeof id === 'string') : []
  } catch {
    return []
  }
}

function dropOthers(key: string): void {
  try {
    const others = Array.from({ length: localStorage.length }, (_, i) => localStorage.key(i))
      .filter((k): k is string => !!k && k.startsWith(PREFIX) && k !== key)
    for (const other of others) localStorage.removeItem(other)
  } catch {
    // Storage blocked: nothing to drop.
  }
}
