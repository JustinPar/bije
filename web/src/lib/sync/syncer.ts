// Brings `data` up to the server: a snapshot from cursor 0, then events until `has_more` is false.
// One sync at a time; a sync asked while one runs is run once more right after (a poke may have
// come in the middle). Returns the new messages of others brought by events (never by a snapshot).

import { ApiError } from '../api/client'
import type { Message, SyncEvent, SyncResponse, Uuid } from '../api/types'
import { applyEvent, applySnapshot, UnknownConversation, type Data } from './data'

export interface SyncApi {
  sync(since: number): Promise<SyncResponse>
}

export class Syncer {
  private running: Promise<Message[]> | null = null
  private again = false

  constructor(
    private api: SyncApi,
    public data: Data,
    private me: Uuid,
    /** Every applied event's type (e.g. to refetch the quick reactions after `quick_reactions.changed`). */
    private onEventType: (type: string, event: SyncEvent) => void = () => {},
    /** A snapshot was applied: it skips events, so what they would have refetched is to be read again. */
    private onSnapshot: () => void = () => {},
  ) {}

  sync(): Promise<Message[]> {
    if (this.running) {
      this.again = true
      return this.running
    }
    this.running = this.loop().finally(() => {
      this.running = null
    })
    return this.running
  }

  private async loop(): Promise<Message[]> {
    const incoming: Message[] = []
    do {
      this.again = false
      incoming.push(...(await this.once()))
    } while (this.again)
    return incoming
  }

  private async once(): Promise<Message[]> {
    const incoming: Message[] = []
    let resets = 0
    for (;;) {
      let resp: SyncResponse
      try {
        resp = await this.api.sync(this.data.cursor)
      } catch (error) {
        if (error instanceof ApiError && error.code === 'sync_reset' && this.data.cursor !== 0 && resets++ < MAX_RESETS) {
          this.data.cursor = 0
          continue
        }
        throw error
      }
      if (resp.snapshot) {
        applySnapshot(this.data, resp.snapshot, resp.cursor)
        this.onSnapshot()
      } else {
        try {
          const batch: Message[] = []
          for (const event of [...resp.events].sort((a, b) => a.id - b.id)) {
            batch.push(...applyEvent(this.data, event, this.me))
            this.onEventType(event.type, event)
          }
          incoming.push(...batch)
        } catch (error) {
          if (!(error instanceof UnknownConversation) || resets++ >= MAX_RESETS) throw error
          // Joined a conversation this copy never saw: start over from a snapshot.
          this.data.cursor = 0
          continue
        }
        if (resp.has_more && resp.cursor <= this.data.cursor) throw new Error('sync cursor did not advance')
        this.data.cursor = resp.cursor
      }
      if (!resp.has_more) return incoming
    }
  }
}

/** Resets (sync_reset or unknown conversation) allowed in one sync before giving up. */
const MAX_RESETS = 2
