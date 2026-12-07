// Notifications with the tab closed (#70, spec 2026-10-16-web-push-design.md): the service worker
// `/sw.js` (web/public) shows the server's pushes; here, the subscription that goes with the
// notification permission. The service worker container is passed in, so that the tests fake it.

import { ApiError } from '../api/client'
import type { WebPushKey } from '../api/types'

export type PushContainer = Pick<ServiceWorkerContainer, 'register' | 'getRegistration' | 'addEventListener' | 'removeEventListener'>
export type PushApi = {
  webPushKey(): Promise<WebPushKey>
  setWebPush(subscription: PushSubscriptionJSON): Promise<void>
}
export type PushResult = 'subscribed' | 'unsupported' | 'unavailable' | 'failed'

export const SERVICE_WORKER_URL = '/sw.js'

/** The browser's service workers, when it has them and Push. */
export function browserContainer(): PushContainer | undefined {
  if (typeof navigator === 'undefined' || !('serviceWorker' in navigator) || typeof PushManager === 'undefined') return undefined
  return navigator.serviceWorker
}

export function decodeKey(base64url: string): Uint8Array<ArrayBuffer> {
  const base64 = base64url.replace(/-/g, '+').replace(/_/g, '/')
  const raw = atob(base64 + '='.repeat((4 - (base64.length % 4)) % 4))
  return Uint8Array.from(raw, (c) => c.charCodeAt(0))
}

function sameKey(a: ArrayBuffer | null | undefined, b: Uint8Array): boolean {
  if (!a || a.byteLength !== b.length) return false
  const bytes = new Uint8Array(a)
  return bytes.every((byte, i) => byte === b[i])
}

/**
 * Subscribes this browser (permission already granted) and hands the subscription to the server,
 * on every load: the server keeps the last one. A subscription made with another server key (the
 * key was replaced) is dropped for a new one.
 */
export async function subscribeToPush(api: PushApi, container: PushContainer | undefined = browserContainer()): Promise<PushResult> {
  if (!container) return 'unsupported'
  try {
    const registration = await container.register(SERVICE_WORKER_URL)
    let key: Uint8Array<ArrayBuffer>
    try {
      key = decodeKey((await api.webPushKey()).public_key)
    } catch (error) {
      if (error instanceof ApiError && (error.status === 503 || error.status === 404)) return 'unavailable'
      throw error
    }
    let subscription = await registration.pushManager.getSubscription()
    if (subscription && !sameKey(subscription.options.applicationServerKey, key)) {
      await subscription.unsubscribe()
      subscription = null
    }
    subscription ??= await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key })
    await api.setWebPush(subscription.toJSON())
    return 'subscribed'
  } catch {
    return 'failed'
  }
}

/**
 * At sign-out, or when there is no session: this browser stops receiving the account's pushes (the
 * server forgets the device too at sign-out).
 */
export async function unsubscribeFromPush(container: PushContainer | undefined = browserContainer()): Promise<void> {
  try {
    const registration = await container?.getRegistration(SERVICE_WORKER_URL)
    const subscription = await registration?.pushManager.getSubscription()
    await subscription?.unsubscribe()
  } catch {
    // Nothing to undo: the server drops the device at sign-out anyway.
  }
}

/**
 * The session at start-up (`GET /auth/web/session`). Without a session (401:
 * the cookies were cleared without signing out, or the session ended), this browser's subscription
 * goes: it may still be an earlier account's, and the service worker shows every push it gets, so
 * whoever signs in next would see that account's messages. Offline or a server error: kept. The error is
 * thrown on, for the caller to open the copy the browser kept (#70).
 */
export async function openSession<S>(
  api: { session(): Promise<S> },
  container: PushContainer | undefined = browserContainer(),
): Promise<S> {
  try {
    return await api.session()
  } catch (error) {
    if (error instanceof ApiError && error.status === 401) await unsubscribeFromPush(container)
    throw error
  }
}

/**
 * The push notifications of messages read here or on another device go away (#82), with the same
 * rule as the tab's own: at or below my read position; all of a conversation I am no longer in.
 */
export async function closeReadPushNotifications(
  lastReadSeqOf: (conversationId: string) => number | undefined,
  container: PushContainer | undefined = browserContainer(),
): Promise<void> {
  try {
    const registration = await container?.getRegistration(SERVICE_WORKER_URL)
    for (const notification of (await registration?.getNotifications()) ?? []) {
      const data = notification.data as { conversation_id?: unknown; seq?: unknown } | null
      if (typeof data?.conversation_id !== 'string' || typeof data.seq !== 'number') continue
      if (data.seq <= (lastReadSeqOf(data.conversation_id) ?? Infinity)) notification.close()
    }
  } catch {
    // No service worker yet: no push notification either.
  }
}

/**
 * The Bijoux added to a calendar from this browser (#255), copied where the service worker can read them (it has no
 * localStorage): a notice of a new time or place for one of them gets the « Mettre à jour dans mon agenda » button.
 * Same names in `/sw.js`.
 */
export const CALENDAR_CACHE = 'bije-calendar'
export const CALENDAR_ADDED_URL = '/__bije/calendar-added'

/** Writes the list (empty at sign-out); without Cache Storage, the notices simply come without the button. */
export async function mirrorCalendarAdded(bijouIds: string[], storage: CacheStorage | undefined = globalThis.caches): Promise<void> {
  try {
    const cache = await storage?.open(CALENDAR_CACHE)
    await cache?.put(CALENDAR_ADDED_URL, new Response(JSON.stringify(bijouIds), { headers: { 'Content-Type': 'application/json' } }))
  } catch {
    // Storage blocked: no button on the notices, the Bijou's page still shows the banner.
  }
}
