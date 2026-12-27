// Notifications with the tab closed (#70). Its own file: the default headless shell refuses
// notifications even once granted, Chromium's new headless mode (channel `chromium`) shows them.
import { expect, test, type APIRequestContext, type Page } from '@playwright/test'
import { BASE, invite, PUSH_PORT } from './env'
import { browserKeys, decrypt, vapidClaims } from './push-crypto'

test.use({ channel: 'chromium' })

// As in web.spec.ts: Tom uses an app (Bearer token), Léa the web site.
let n = 0
const uid = () => `${Date.now().toString(36)}p${n++}`

function api(request: APIRequestContext, token: string) {
  const headers = { Authorization: `Bearer ${token}` }
  return { post: (path: string, data: unknown) => request.post(`${BASE}${path}`, { headers, data }) }
}

async function directWithTom(page: Page, request: APIRequestContext) {
  const name = `Tom${uid()}`
  const code = invite().split('/').pop()
  const resp = await request.post(`${BASE}/auth/register`, { data: { invite_code: code, display_name: name, password: 'correct horse', device_name: 'test', accepted_terms: true } })
  expect(resp.status()).toBe(201)
  const tom = { token: (await resp.json()).token as string, name }
  await page.goto(new URL(invite()).pathname)
  await page.getByLabel('Ton nom').fill(`Léa${uid()}`)
  await page.getByLabel('Mot de passe').fill('correct horse')
  await page.getByTestId('register-terms').check()
  await page.getByRole('button', { name: 'Créer mon compte' }).click()
  await expect(page.getByLabel('Rechercher une conversation')).toBeVisible()
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const conversation = (await (await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })).json()).conversation.id as string
  return { tom, conversation }
}

test('the tab closed, the server pushes an encrypted message the service worker shows (#70)', async ({ page, context, request }) => {
  await context.grantPermissions(['notifications'], { origin: BASE })
  // Chromium's own push service is out of reach here: the subscription points at the fake one
  // (fake-push.mjs), with keys this test holds, so that it decrypts what the server sends.
  const keys = browserKeys()
  const id = uid()
  const endpoint = `http://127.0.0.1:${PUSH_PORT}/push/${id}`
  await context.addInitScript(({ endpoint, p256dh, auth }) => {
    let subscribed: unknown = null
    const subscription = (applicationServerKey: ArrayBuffer | null) => ({
      endpoint, expirationTime: null, options: { applicationServerKey, userVisibleOnly: true },
      toJSON: () => ({ endpoint, expirationTime: null, keys: { p256dh, auth } }),
      unsubscribe: async () => { subscribed = null; return true },
    })
    PushManager.prototype.subscribe = async function (options?: PushSubscriptionOptionsInit) {
      const key = options?.applicationServerKey as Uint8Array
      subscribed = subscription(key.buffer as ArrayBuffer)
      return subscribed as PushSubscription
    }
    PushManager.prototype.getSubscription = async function () { return subscribed as PushSubscription | null }
  }, { endpoint, p256dh: keys.p256dh, auth: keys.authB64 })

  const { tom, conversation } = await directWithTom(page, request)
  const serverKey = (await (await page.request.get('/devices/web-push-key')).json()).public_key as string
  const myDevice = async () => ((await (await page.request.get('/devices')).json()).devices as { current: boolean; has_push: boolean }[]).find((d) => d.current)
  await expect.poll(async () => (await myDevice())?.has_push, { message: 'the subscription reached the server' }).toBe(true)

  // The tab closes: the device is no longer active, the message goes through Web Push.
  await page.close()
  const sent = await (await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Tu es là ?', media_id: null, reply_to_id: null })).json()
  const received = async () => (await (await request.get(`http://127.0.0.1:${PUSH_PORT}/received/${id}`)).json()) as { headers: Record<string, string>; body: string }[]
  await expect.poll(async () => (await received()).length, { timeout: 15_000 }).toBe(1)
  const [push] = await received()
  expect(push.headers['content-encoding']).toBe('aes128gcm')
  expect(push.headers['ttl']).toBe('86400')
  expect(vapidClaims(push.headers['authorization'], serverKey)).toMatchObject({ aud: `http://127.0.0.1:${PUSH_PORT}`, sub: BASE })
  const payload = decrypt(keys, Buffer.from(push.body, 'base64'))
  expect(JSON.parse(payload)).toEqual({ type: 'message', title: tom.name, body: 'Tu es là ?', conversation_id: conversation, seq: sent.seq, message_id: sent.id })

  // Chromium hands that payload to the service worker, as its push service would.
  const tab = await context.newPage()
  await tab.goto('/')
  await tab.evaluate(() => navigator.serviceWorker.ready)
  const cdp = await context.newCDPSession(tab)
  const registration = new Promise<string>((resolve) => {
    cdp.on('ServiceWorker.workerRegistrationUpdated', ({ registrations }) => {
      const found = registrations.find((r) => r.scopeURL === `${BASE}/` && !r.isDeleted)
      if (found) resolve(found.registrationId)
    })
  })
  await cdp.send('ServiceWorker.enable')
  await cdp.send('ServiceWorker.deliverPushMessage', { origin: BASE, registrationId: await registration, data: payload })
  const shown = () => tab.evaluate(async () => (await (await navigator.serviceWorker.ready).getNotifications()).map((n) => ({ title: n.title, body: n.body, tag: n.tag, data: n.data })))
  await expect.poll(shown).toEqual([{ title: tom.name, body: 'Tu es là ?', tag: sent.id, data: { conversation_id: conversation, message_id: sent.id, seq: sent.seq } }])

  // Opened from the notification with the tab closed: the conversation, on that message.
  await tab.goto(`/c/${conversation}?message=${sent.id}`)
  const row = tab.getByTestId('messages').locator('.row-wrap', { has: tab.getByText('Tu es là ?', { exact: true }) })
  await expect(row).toHaveClass(/flash/)
  await expect(tab).toHaveURL(`${BASE}/c/${conversation}`)
  // Read once on screen: its push notification goes (#82).
  await expect.poll(shown).toEqual([])

  // Signing out ends the browser's subscription.
  const subscribed = () => tab.evaluate(async () => (await (await navigator.serviceWorker.ready).pushManager.getSubscription()) !== null)
  await expect.poll(subscribed).toBe(true)
  await tab.getByTitle('Profil').click()
  await tab.getByRole('menuitem', { name: 'Se déconnecter' }).click()
  await expect(tab.getByRole('heading', { name: 'Se connecter' })).toBeVisible()
  expect(await subscribed()).toBe(false)
})
