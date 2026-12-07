import { describe, expect, it } from 'vitest'
import { ApiError } from '../api/client'
import { closeReadPushNotifications, decodeKey, openSession, subscribeToPush, unsubscribeFromPush, type PushApi, type PushContainer } from './webPush'

const KEY = 'BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8'
const OTHER = 'BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4'

class FakeSubscription {
  unsubscribed = false
  constructor(public key: string, public endpoint: string) {}
  get options() { return { applicationServerKey: decodeKey(this.key).buffer as ArrayBuffer, userVisibleOnly: true } }
  toJSON() { return { endpoint: this.endpoint, expirationTime: null, keys: { p256dh: 'p', auth: 'a' } } }
  async unsubscribe() { this.unsubscribed = true; return true }
}

function browser(existing: FakeSubscription | null = null) {
  const subscribed: { userVisibleOnly?: boolean; key: string }[] = []
  let current = existing
  const registration = {
    pushManager: {
      getSubscription: async () => (current?.unsubscribed ? null : current),
      subscribe: async (options: { userVisibleOnly?: boolean; applicationServerKey: Uint8Array }) => {
        const key = btoa(String.fromCharCode(...options.applicationServerKey)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
        subscribed.push({ userVisibleOnly: options.userVisibleOnly, key })
        current = new FakeSubscription(key, `https://fcm.googleapis.com/fcm/send/${subscribed.length}`)
        return current
      },
    },
    getNotifications: async () => [] as { data: unknown; close: () => void }[],
  }
  const registered: string[] = []
  const container = {
    register: async (url: string) => { registered.push(url); return registration },
    getRegistration: async () => registration,
  } as unknown as PushContainer
  return { container, registration, subscribed, registered, current: () => current }
}

function api(key: string | Error = KEY) {
  const sent: unknown[] = []
  const pushApi: PushApi = {
    webPushKey: async () => { if (key instanceof Error) throw key; return { public_key: key } },
    setWebPush: async (subscription) => { sent.push(subscription) },
  }
  return { pushApi, sent }
}

describe('subscribeToPush', () => {
  it('registers the service worker, subscribes with the server key and sends the subscription', async () => {
    const b = browser()
    const a = api()
    expect(await subscribeToPush(a.pushApi, b.container)).toBe('subscribed')
    expect(b.registered).toEqual(['/sw.js'])
    expect(b.subscribed).toEqual([{ userVisibleOnly: true, key: KEY }])
    expect(a.sent).toEqual([{ endpoint: 'https://fcm.googleapis.com/fcm/send/1', expirationTime: null, keys: { p256dh: 'p', auth: 'a' } }])
  })

  it('keeps a subscription made with the same key, and sends it again', async () => {
    const existing = new FakeSubscription(KEY, 'https://fcm.googleapis.com/fcm/send/old')
    const b = browser(existing)
    const a = api()
    expect(await subscribeToPush(a.pushApi, b.container)).toBe('subscribed')
    expect(b.subscribed).toEqual([])
    expect(existing.unsubscribed).toBe(false)
    expect(a.sent).toHaveLength(1)
  })

  it('replaces a subscription made with another key (the server key changed)', async () => {
    const existing = new FakeSubscription(OTHER, 'https://fcm.googleapis.com/fcm/send/old')
    const b = browser(existing)
    const a = api()
    expect(await subscribeToPush(a.pushApi, b.container)).toBe('subscribed')
    expect(existing.unsubscribed).toBe(true)
    expect(b.subscribed).toEqual([{ userVisibleOnly: true, key: KEY }])
  })

  it('does nothing without service workers, or when the server has no key', async () => {
    expect(await subscribeToPush(api().pushApi, undefined)).toBe('unsupported')
    const b = browser()
    expect(await subscribeToPush(api(new ApiError(503, 'web_push_unavailable', 'no key')).pushApi, b.container)).toBe('unavailable')
    expect(b.subscribed).toEqual([])
  })

  it('a refused subscription is a failure, not an exception', async () => {
    const b = browser()
    b.registration.pushManager.subscribe = async () => { throw new DOMException('Registration failed', 'AbortError') }
    expect(await subscribeToPush(api().pushApi, b.container)).toBe('failed')
  })
})

describe('unsubscribeFromPush', () => {
  it('ends the browser subscription', async () => {
    const existing = new FakeSubscription(KEY, 'https://fcm.googleapis.com/fcm/send/x')
    const b = browser(existing)
    await unsubscribeFromPush(b.container)
    expect(existing.unsubscribed).toBe(true)
    await unsubscribeFromPush(undefined) // no service worker: nothing to do
  })
})

describe('openSession', () => {
  it('without a session, drops the subscription an earlier account may have left (shared browser)', async () => {
    const existing = new FakeSubscription(KEY, 'https://fcm.googleapis.com/fcm/send/alice')
    const b = browser(existing)
    const none = { session: async () => { throw new ApiError(401, 'unauthorized', 'no session') } }
    await expect(openSession(none, b.container)).rejects.toMatchObject({ status: 401 })
    expect(existing.unsubscribed).toBe(true)
  })

  it('keeps it with a session, offline or on a server error (the error goes on)', async () => {
    const existing = new FakeSubscription(KEY, 'https://fcm.googleapis.com/fcm/send/me')
    const b = browser(existing)
    expect(await openSession({ session: async () => ({ device_id: 'd' }) }, b.container)).toEqual({ device_id: 'd' })
    for (const error of [new ApiError(0, 'offline', 'offline'), new ApiError(500, 'internal', 'boom')]) {
      await expect(openSession({ session: async () => { throw error } }, b.container)).rejects.toBe(error)
    }
    expect(existing.unsubscribed).toBe(false)
  })
})

describe('closeReadPushNotifications', () => {
  it('closes the push notifications of messages read, keeps the newer and the unknown ones', async () => {
    const b = browser()
    const closed: string[] = []
    const n = (name: string, data: unknown) => ({ data, close: () => closed.push(name) })
    b.registration.getNotifications = async () => [
      n('read', { conversation_id: 'c1', seq: 4 }),
      n('newer', { conversation_id: 'c1', seq: 6 }),
      n('left', { conversation_id: 'gone', seq: 1 }),
      n('other', null),
    ]
    await closeReadPushNotifications((id) => (id === 'c1' ? 5 : undefined), b.container)
    expect(closed).toEqual(['read', 'left'])
  })
})
