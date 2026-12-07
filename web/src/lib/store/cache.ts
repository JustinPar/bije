// The copy kept in the browser (IndexedDB) so that a reload shows the conversations at once and sends again what
// was waiting (#70, « Hors ligne »): the synced data with its cursor, and the outbox, for the signed-in user only.
// Erased on sign-out. When IndexedDB is unavailable (blocked storage), every call does nothing.

import { ApiError } from '../api/client'
import type { User, Uuid } from '../api/types'
import type { OutboxItem } from '../outbox/outbox'
import { emptyData, type Data } from '../sync/data'

/** Messages kept per conversation (and my private translations of them): older ones come back from the server when scrolling up. */
export const KEPT_MESSAGES = 200

export interface CachedSession {
  me: User
  deviceId: Uuid
  data: Data
}

/** What the session needs; tests pass an in-memory one. */
export interface LocalCache {
  loadSession(): Promise<CachedSession | null>
  saveSession(session: CachedSession): Promise<void>
  loadOutbox(userId: Uuid): Promise<OutboxItem[]>
  saveOutbox(userId: Uuid, items: OutboxItem[]): Promise<void>
  clear(): Promise<void>
  /** True once the store opened and as long as the last write went through: only then do sends survive a reload. */
  readonly keeps: boolean
}

/** A copy of `data` with only the newest messages of each conversation, and their reactions. */
export function trimmed(data: Data): Data {
  const messages: Data['messages'] = {}
  const reactions: Data['reactions'] = {}
  const privateTranslations: Data['privateTranslations'] = {}
  for (const [conversationId, list] of Object.entries(data.messages)) {
    const kept = list.slice(-KEPT_MESSAGES)
    messages[conversationId] = kept
    for (const m of kept) {
      if (data.reactions[m.id]) reactions[m.id] = data.reactions[m.id]
      if (data.privateTranslations?.[m.id]) privateTranslations[m.id] = data.privateTranslations[m.id]
    }
  }
  return { ...data, messages, reactions, privateTranslations }
}

/** A copy kept by an older version lacks the fields added since (the Bijoux, the private translations): they start empty. */
export function withDefaults(data: Data): Data {
  return { ...emptyData(), ...data }
}

const DB = 'bije'
const STORE = 'cache'

export class IdbCache implements LocalCache {
  private db: Promise<IDBDatabase | null> | null = null
  keeps = false

  async loadSession(): Promise<CachedSession | null> {
    const kept = ((await this.get('session')) as CachedSession | undefined) ?? null
    return kept && { ...kept, data: withDefaults(kept.data) }
  }

  saveSession(session: CachedSession): Promise<void> {
    return this.put('session', { ...session, data: trimmed(session.data) })
  }

  async loadOutbox(userId: Uuid): Promise<OutboxItem[]> {
    const saved = (await this.get('outbox')) as { userId: Uuid; items: OutboxItem[] } | undefined
    return saved?.userId === userId ? saved.items : []
  }

  saveOutbox(userId: Uuid, items: OutboxItem[]): Promise<void> {
    return this.put('outbox', { userId, items })
  }

  async clear(): Promise<void> {
    const db = await this.open()
    if (db) await done(db.transaction(STORE, 'readwrite').objectStore(STORE).clear()).catch(() => {})
  }

  private async get(key: string): Promise<unknown> {
    const db = await this.open()
    if (!db) return undefined
    return done(db.transaction(STORE).objectStore(STORE).get(key)).catch(() => undefined)
  }

  private async put(key: string, value: unknown): Promise<void> {
    const db = await this.open()
    if (!db) return
    try {
      await done(db.transaction(STORE, 'readwrite').objectStore(STORE).put(value, key))
      this.keeps = true
    } catch {
      // Full quota, a value it cannot store…: what waits would be lost on a reload.
      this.keeps = false
    }
  }

  private open(): Promise<IDBDatabase | null> {
    this.db ??= new Promise((resolve) => {
      try {
        const request = indexedDB.open(DB, 1)
        request.onupgradeneeded = () => request.result.createObjectStore(STORE)
        request.onsuccess = () => {
          this.keeps = true
          resolve(request.result)
        }
        request.onerror = () => resolve(null)
        request.onblocked = () => resolve(null)
      } catch {
        resolve(null)
      }
    })
    return this.db
  }
}

function done<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
}

/** The browser's cache, or none when it has no IndexedDB (the tests' default). */
export function browserCache(): LocalCache | null {
  return typeof indexedDB === 'undefined' ? null : new IdbCache()
}

/**
 * The page opens and the server did not give the session back (#70). A 401 means signed out: the copy goes. Anything
 * else (no network, a 502 while the server restarts…) says nothing about the account: the copy it kept opens, and the
 * session resyncs once the server answers (a dead session then goes back to the sign-in).
 */
export async function keptSessionAfter(error: unknown, cache: LocalCache | null): Promise<CachedSession | null> {
  if (!cache) return null
  if (error instanceof ApiError && error.status === 401) {
    await cache.clear().catch(() => {})
    return null
  }
  return cache.loadSession().catch(() => null)
}
