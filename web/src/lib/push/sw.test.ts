import { describe, expect, it } from 'vitest'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { CALENDAR_ADDED_URL, CALENDAR_CACHE, mirrorCalendarAdded } from './webPush'

// `/sw.js` run against a fake service worker scope: the calendar button of a Bijou's change notice (#255).
const source = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../../public/sw.js'), 'utf8')

/** A Cache Storage in memory, enough for `open`, `put` and `match`. */
function memoryCaches(): CacheStorage {
  const stores = new Map<string, Map<string, Response>>()
  return {
    open: async (name: string) => {
      const store = stores.get(name) ?? new Map<string, Response>()
      stores.set(name, store)
      return {
        put: async (url: string, response: Response) => { store.set(url, response) },
        match: async (url: string) => store.get(url)?.clone(),
      } as unknown as Cache
    },
  } as unknown as CacheStorage
}

function worker(caches: CacheStorage) {
  const handlers: Record<string, (event: unknown) => void> = {}
  const shown: { title: string; options: NotificationOptions & { actions?: { action: string; title: string }[] } }[] = []
  const self = {
    addEventListener: (type: string, handler: (event: unknown) => void) => { handlers[type] = handler },
    registration: { showNotification: async (title: string, options: NotificationOptions) => { shown.push({ title, options }) } },
  }
  new Function('self', 'caches', source)(self, caches)
  async function push(payload: unknown) {
    let done: Promise<unknown> = Promise.resolve()
    handlers.push({ data: { json: () => payload }, waitUntil: (p: Promise<unknown>) => { done = p } })
    await done
    return shown[shown.length - 1]
  }
  return { push }
}

const change = { type: 'bijou', title: '💎 Les 30 ans de Rob', body: 'Nouvelle heure : samedi 14 novembre, 20 h', bijou_id: 'b1', bijou_event: 'changed' }

describe('service worker: calendar button', () => {
  it('a new time or place of a Bijou added from this browser', async () => {
    const caches = memoryCaches()
    await mirrorCalendarAdded(['b1'], caches)
    const w = worker(caches)
    expect((await w.push(change)).options.actions).toEqual([{ action: 'calendar', title: 'Mettre à jour dans mon agenda' }])
    expect((await w.push({ ...change, body: 'Lieu retiré' })).options.actions).toHaveLength(1)
    expect((await w.push({ ...change, body: 'Nouveau lieu : Le Perchoir' })).options.data).toEqual({ bijou_id: 'b1' })
  })

  it('no button: not added, another notice, nothing mirrored, a message', async () => {
    const caches = memoryCaches()
    await mirrorCalendarAdded(['b1'], caches)
    const w = worker(caches)
    expect((await w.push({ ...change, bijou_id: 'b2' })).options.actions).toBeUndefined()
    expect((await w.push({ ...change, title: '💎 Les 30 ans de Rob est annulé', body: 'Samedi 14 novembre', bijou_event: 'cancelled' })).options.actions).toBeUndefined()
    expect((await w.push({ ...change, bijou_event: 'reminder' })).options.actions).toBeUndefined()
    // An older server, without `bijou_event`: no button, even for a change text.
    const { bijou_event: _, ...old } = change
    expect((await w.push(old)).options.actions).toBeUndefined()
    expect((await w.push({ type: 'message', title: 'Léa', body: 'Nouvelle heure : 20 h', conversation_id: 'c1', message_id: 'm1', seq: 3 })).options.actions).toBeUndefined()
    expect((await worker(memoryCaches()).push(change)).options.actions).toBeUndefined()
    await mirrorCalendarAdded([], caches)
    expect((await w.push(change)).options.actions).toBeUndefined()
  })

  it('the names the page and the worker share', async () => {
    const caches = memoryCaches()
    await mirrorCalendarAdded(['b1', 'b2'], caches)
    const stored = await (await caches.open(CALENDAR_CACHE)).match(CALENDAR_ADDED_URL)
    expect(await stored?.json()).toEqual(['b1', 'b2'])
    expect(source).toContain(`'${CALENDAR_CACHE}'`)
    expect(source).toContain(`'${CALENDAR_ADDED_URL}'`)
  })
})
