import { readFileSync } from 'node:fs'
import { expect, test, type APIRequestContext, type Page } from '@playwright/test'
import { BASE, invite } from './env'

// Tom uses an app (Bearer token through the API); Léa uses the web site.

async function registerApp(request: APIRequestContext, name: string) {
  const code = invite().split('/').pop()
  const resp = await request.post(`${BASE}/auth/register`, { data: { invite_code: code, display_name: name, password: 'correct horse', device_name: 'test', accepted_terms: true } })
  expect(resp.status()).toBe(201)
  const body = await resp.json()
  return { token: body.token as string, id: body.user.id as string }
}

async function registerWeb(page: Page, name: string) {
  await page.goto(new URL(invite()).pathname)
  await page.getByLabel('Ton nom').fill(name)
  await page.getByLabel('Mot de passe').fill('correct horse')
  await page.getByTestId('register-terms').check()
  await page.getByRole('button', { name: 'Créer mon compte' }).click()
  await expect(page.getByLabel('Rechercher une conversation')).toBeVisible()
}

function api(request: APIRequestContext, token: string) {
  const headers = { Authorization: `Bearer ${token}` }
  return {
    post: (path: string, data: unknown) => request.post(`${BASE}${path}`, { headers, data }),
    get: (path: string) => request.get(`${BASE}${path}`, { headers }),
    put: (path: string, data: unknown) => request.put(`${BASE}${path}`, { headers, data }),
  }
}

let n = 0
const uid = () => `${Date.now().toString(36)}${n++}`

test('a web user chats in real time with an app user', async ({ page, request }) => {
  const lea = `Léa${uid()}`
  const tomName = `Tom${uid()}`
  const tom = await registerApp(request, tomName)
  await registerWeb(page, lea)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id

  // Tom opens a conversation: it appears without a reload.
  const created = await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })
  const conversation = (await created.json()).conversation.id
  await expect(page.getByTestId('conversation-row').filter({ hasText: tomName })).toBeVisible()
  await page.getByTestId('conversation-row').filter({ hasText: tomName }).click()
  await expect(page).toHaveURL(new RegExp(`/c/${conversation}$`))

  // Tom writes, Léa sees it live.
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Salut **toi**', media_id: null, reply_to_id: null })
  const incoming = page.getByTestId('messages').getByText('toi', { exact: true })
  await expect(incoming).toBeVisible()
  await expect(incoming).toHaveClass(/\bb\b/)

  // Léa answers with Entrée; Tom's app receives it.
  await page.getByTestId('composer').fill('Bonjour Tom')
  await page.getByTestId('composer').press('Enter')
  await expect(page.getByTestId('messages').getByText('Bonjour Tom')).toBeVisible()
  await expect.poll(async () => {
    const page = await (await api(request, tom.token).get(`/conversations/${conversation}/messages?before=1000`)).json()
    return page.messages.map((m: { body: string }) => m.body)
  }).toContain('Bonjour Tom')

  // A reaction from the hover bar.
  const tomBubble = page.locator('[data-row]').filter({ hasText: 'Salut' })
  await tomBubble.hover()
  await tomBubble.getByTitle('Réagir 👍').click()
  await expect(tomBubble.locator('.chip')).toHaveText('👍')

  // A reply quotes the original.
  await tomBubble.hover()
  await tomBubble.getByTitle('Répondre').click()
  await expect(page.getByText('Réponse à ' + tomName)).toBeVisible()
  await page.getByTestId('composer').fill('Je réponds')
  await page.getByTestId('composer').press('Enter')
  const replyRow = page.locator('[data-row]').filter({ hasText: 'Je réponds' })
  await expect(replyRow.getByRole('button', { name: 'Message cité' })).toContainText('Salut')

  // A photo from the file picker waits above the field (#100), then leaves with « Envoyer ».
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==', 'base64')
  await page.getByTestId('photo-picker').setInputFiles({ name: 'carre.png', mimeType: 'image/png', buffer: png })
  await expect(page.getByTestId('pending-photo')).toBeVisible()
  await page.getByRole('button', { name: 'Envoyer', exact: true }).click()
  await expect(page.getByTestId('pending-photo')).toHaveCount(0)
  await expect(page.locator('img[src^="/media/"][src$="/thumb"]')).toBeVisible()
})

/**
 * Erases the copy the browser kept (#70), as on a first visit from this computer. From a page of the site that does
 * not run the app, so that no open session holds the database or writes it again.
 */
async function forgetKeptCopy(page: Page) {
  await page.goto('/support.html')
  await page.evaluate(() => new Promise<void>((resolve, reject) => {
    const request = indexedDB.deleteDatabase('bije')
    request.onsuccess = () => resolve()
    request.onerror = () => reject(request.error)
  }))
}

test('older history loads when scrolling up, after a reload', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const conversation = (await (await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })).json()).conversation.id
  for (let i = 0; i < 70; i++) {
    await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: `n°${String(i).padStart(2, '0')}`, media_id: null, reply_to_id: null })
  }
  await readAll(page, conversation)
  // The page kept the 70 messages it received live (#70): without its copy, the reload starts from the server's
  // newest page, and the older ones come when scrolling up.
  await forgetKeptCopy(page)
  await page.goto(`/c/${conversation}`)
  const messages = page.getByTestId('messages')
  await expect(messages.getByText('n°69')).toBeVisible()
  await expect(messages.getByText('n°00', { exact: true })).toHaveCount(0)
  await messages.evaluate((el) => (el.scrollTop = 0))
  await expect(messages.getByText('n°00', { exact: true })).toBeAttached()
  await expect(messages.getByText('n°69')).toBeAttached()
  await messages.evaluate((el) => (el.scrollTop = 0))
  await expect(messages.getByText('Début de la conversation')).toBeAttached()
})

test('sign out, then sign in again', async ({ page }) => {
  const name = `Léa${uid()}`
  await registerWeb(page, name)
  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Se déconnecter' }).click()
  await expect(page.getByRole('heading', { name: 'Se connecter' })).toBeVisible()
  await page.getByLabel('Nom').fill(name)
  await page.getByLabel('Mot de passe').fill('mauvais mot')
  await page.getByRole('button', { name: 'Se connecter' }).click()
  await expect(page.getByRole('alert')).toHaveText('Nom ou mot de passe incorrect.')
  await page.getByLabel('Mot de passe').fill('correct horse')
  await page.getByRole('button', { name: 'Se connecter' }).click()
  await expect(page.getByLabel('Rechercher une conversation')).toBeVisible()
})

test('a message arriving while the tab is in the background is notified', async ({ page, request }) => {
  await page.addInitScript(() => {
    const shown: { title: string; body?: string }[] = []
    ;(window as unknown as { shown: typeof shown }).shown = shown
    class FakeNotification {
      static permission = 'granted'
      static requestPermission = async () => 'granted'
      onclick: (() => void) | null = null
      constructor(title: string, options?: { body?: string }) { shown.push({ title, body: options?.body }) }
      close() {}
    }
    Object.defineProperty(window, 'Notification', { value: FakeNotification })
    Object.defineProperty(document, 'visibilityState', { get: () => 'hidden' })
    document.hasFocus = () => false
  })
  const tomName = `Tom${uid()}`
  const tom = await registerApp(request, tomName)
  await registerWeb(page, `Léa${uid()}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const conversation = (await (await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })).json()).conversation.id
  await expect(page.getByTestId('conversation-row')).toHaveCount(1)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Tu es là ?', media_id: null, reply_to_id: null })
  await expect.poll(() => page.evaluate(() => (window as unknown as { shown: unknown[] }).shown)).toEqual([{ title: tomName, body: 'Tu es là ?' }])
})


test('a message read on another device closes its notification, the newer ones stay', async ({ page, request }) => {
  await page.addInitScript(() => {
    const open: string[] = []
    ;(window as unknown as { open: typeof open }).open = open
    class FakeNotification {
      static permission = 'granted'
      static requestPermission = async () => 'granted'
      onclick: (() => void) | null = null
      onclose: (() => void) | null = null
      private body: string
      constructor(_title: string, options?: { body?: string }) {
        this.body = options?.body ?? ''
        open.push(this.body)
      }
      close() {
        const i = open.indexOf(this.body)
        if (i >= 0) open.splice(i, 1)
        this.onclose?.()
      }
    }
    Object.defineProperty(window, 'Notification', { value: FakeNotification })
    Object.defineProperty(document, 'visibilityState', { get: () => 'hidden' })
    document.hasFocus = () => false
  })
  const lea = `Léa${uid()}`
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, lea)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const conversation = (await (await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })).json()).conversation.id
  await expect(page.getByTestId('conversation-row')).toHaveCount(1)
  const send = async (body: string) =>
    (await (await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body, media_id: null, reply_to_id: null })).json()).seq as number
  const notified = () => page.evaluate(() => (window as unknown as { open: string[] }).open)
  const first = await send('Tu es là ?')
  await expect.poll(notified).toEqual(['Tu es là ?'])
  const second = await send('Réponds vite')
  await expect.poll(notified).toEqual(['Tu es là ?', 'Réponds vite'])
  // Léa reads the first one on her phone: only its notification goes.
  const phone = await (await request.post(`${BASE}/auth/login`, { data: { display_name: lea, password: 'correct horse', device_name: 'phone' } })).json()
  const read = (seq: number) => api(request, phone.token).put(`/conversations/${conversation}/read`, { seq })
  expect((await read(first)).status()).toBe(200)
  await expect.poll(notified).toEqual(['Réponds vite'])
  expect((await read(second)).status()).toBe(200)
  await expect.poll(notified).toEqual([])
})

test('a click on a notification opens the conversation on its message, flashing (#50)', async ({ page, request }) => {
  await page.addInitScript(() => {
    const shown: Record<string, { onclick: (() => void) | null }> = {}
    ;(window as unknown as { shown: typeof shown }).shown = shown
    class FakeNotification {
      static permission = 'granted'
      static requestPermission = async () => 'granted'
      onclick: (() => void) | null = null
      onclose: (() => void) | null = null
      constructor(_title: string, options?: { body?: string }) { shown[options?.body ?? ''] = this }
      close() {}
    }
    Object.defineProperty(window, 'Notification', { value: FakeNotification })
    Object.defineProperty(document, 'visibilityState', { get: () => 'hidden' })
    document.hasFocus = () => false
  })
  const { tom, conversation } = await directWithTom(page, request)
  await expect(page.getByTestId('conversation-row')).toHaveCount(1)
  // More than one page (50) of unread messages: without the notification it would open on the bar.
  for (let i = 0; i < 80; i++) {
    await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: `n°${String(i).padStart(2, '0')}`, media_id: null, reply_to_id: null })
  }
  const click = (body: string) => page.evaluate((b) => (window as unknown as { shown: Record<string, { onclick: () => void }> }).shown[b].onclick(), body)
  await expect.poll(() => page.evaluate(() => Object.keys((window as unknown as { shown: object }).shown).length)).toBe(80)

  await click('n°60')
  const messages = page.getByTestId('messages')
  const row = (body: string) => messages.locator('.row-wrap', { has: page.getByText(body, { exact: true }) })
  await expect(row('n°60')).toBeInViewport()
  await expect(row('n°60')).toHaveClass(/flash/)
  await expect(messages.getByText('80 messages non lus')).not.toBeInViewport()

  // The conversation already open: a click on an older one jumps to it, loading the older page.
  await click('n°05')
  await expect(row('n°05')).toBeInViewport()
  await expect(row('n°05')).toHaveClass(/flash/)
})

/** Léa reads the whole conversation (the server clamps the seq to the last one). */
async function readAll(page: Page, conversation: string) {
  const resp = await page.request.put(`/conversations/${conversation}/read`, { headers: { 'X-Bije-Client': 'web' }, data: { seq: 1_000_000 } })
  expect(resp.ok()).toBe(true)
}

/** Léa's read position, as the server stores it. */
async function leaReadSeq(page: Page, conversation: string, leaId: string): Promise<number> {
  const { snapshot } = await (await page.request.get('/sync?since=0')).json()
  return snapshot.members.find((m: { conversation_id: string; user_id: string }) => m.conversation_id === conversation && m.user_id === leaId).last_read_seq
}

async function directWithTom(page: Page, request: APIRequestContext) {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const conversation = (await (await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })).json()).conversation.id
  return { tom, conversation }
}

test('a photo the browser cannot read keeps the caption typed before it', async ({ page, request }) => {
  const { conversation } = await directWithTom(page, request)
  await page.goto(`/c/${conversation}`)
  await page.getByTestId('composer').fill('Ma légende')
  await page.getByTestId('photo-picker').setInputFiles({ name: 'cassee.png', mimeType: 'image/png', buffer: Buffer.from('pas une image') })
  // Staged first (#100): the error comes with « Envoyer », and the photo stays to be removed.
  await page.getByRole('button', { name: 'Envoyer', exact: true }).click()
  await expect(page.getByRole('alert')).toContainText('format d’image')
  await expect(page.getByTestId('composer')).toHaveValue('Ma légende')
  await expect(page.getByTestId('pending-photo')).toBeVisible()
})

test('offline (#70): after a reload, the kept copy shows and a waiting send leaves; signing out forgets it', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  const say = (body: string) => api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body, media_id: null, reply_to_id: null })
  await say('Bonjour du cache')
  await page.goto(`/c/${conversation}`)
  const messages = page.getByTestId('messages')
  await expect(messages.getByText('Bonjour du cache')).toBeVisible()
  await page.route('**/conversations/*/messages', (route) => (route.request().method() === 'POST' ? route.abort() : route.continue()))
  await page.getByTestId('composer').fill('Parti après le rechargement')
  await page.getByTestId('composer').press('Enter')
  await expect(page.getByLabel('En cours d’envoi')).toBeVisible()

  // Reloaded while the server cannot sync: the messages come from the browser, the send still waits.
  // No question before leaving: nothing is lost.
  let asked = false
  page.on('dialog', (dialog) => { asked = true; void dialog.dismiss() })
  // The copy is written a moment after the sync.
  await expect.poll(() => keptKeys(page)).toEqual(['outbox', 'session'])
  await page.route('**/sync?*', (route) => route.abort())
  await page.reload()
  await expect(messages.getByText('Bonjour du cache')).toBeVisible()
  await expect(messages.getByText('Parti après le rechargement')).toBeVisible()
  await expect(page.getByLabel('En cours d’envoi')).toBeVisible()
  expect(asked).toBe(false)

  // Reloaded while the server restarts (an autodeploy: 502): not signed out, the copy and the send stay.
  await page.route('**/auth/web/session', (route) => route.fulfill({ status: 502, body: 'Bad Gateway' }))
  await page.reload()
  await expect(messages.getByText('Parti après le rechargement')).toBeVisible()
  await expect(page.getByLabel('En cours d’envoi')).toBeVisible()
  expect(await keptKeys(page)).toEqual(['outbox', 'session'])
  await page.unroute('**/auth/web/session')

  // The server answers again: the next sync (Tom's message pokes it) sends what waited.
  await page.unroute('**/sync?*')
  await page.unroute('**/conversations/*/messages')
  await say('Tu es là ?')
  await expect(messages.getByText('Tu es là ?')).toBeVisible()
  await expect(page.getByLabel('En cours d’envoi')).toHaveCount(0)
  await expect.poll(async () => {
    const history = await (await api(request, tom.token).get(`/conversations/${conversation}/messages?before=1000`)).json()
    return history.messages.map((m: { body: string }) => m.body)
  }).toContain('Parti après le rechargement')

  // Signing out erases the copy.
  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Se déconnecter' }).click()
  await expect(page.getByRole('heading', { name: 'Se connecter' })).toBeVisible()
  await expect.poll(() => keptKeys(page)).toEqual([])
})

/** What the browser keeps for the signed-in user (#70): `session` (the synced copy) and `outbox`. */
function keptKeys(page: Page): Promise<string[]> {
  return page.evaluate(() => new Promise<string[]>((resolve) => {
    const open = indexedDB.open('bije', 1)
    open.onsuccess = () => {
      const keys = open.result.transaction('cache').objectStore('cache').getAllKeys()
      keys.onsuccess = () => { resolve((keys.result as string[]).sort()); open.result.close() }
    }
  }))
}

test('loading older history keeps the messages on screen where they were', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  for (let i = 0; i < 70; i++) {
    await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: `n°${String(i).padStart(2, '0')}`, media_id: null, reply_to_id: null })
  }
  await readAll(page, conversation)
  // The page kept the 70 messages it received live (#70): without its copy, the reload starts from the server's
  // newest page, and the older ones come when scrolling up.
  await forgetKeptCopy(page)
  await page.goto(`/c/${conversation}`)
  const messages = page.getByTestId('messages')
  await expect(messages.getByText('n°69')).toBeVisible()
  await messages.evaluate((el) => (el.scrollTop = 0))
  await expect(messages.getByText('n°00', { exact: true })).toBeAttached()
  await page.waitForTimeout(300)
  // n°20, the oldest message before the load, is still in view: the older page went above it.
  await expect(messages.getByText('n°20', { exact: true })).toBeInViewport()
})

test('long names and previews never make the conversation list scroll sideways', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom-Alexandre-Dupont-Martin${uid().slice(-6)}`)
  await registerWeb(page, `Léa${uid()}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const conversation = (await (await api(request, tom.token).post('/conversations', { kind: 'direct', member_ids: [leaId] })).json()).conversation.id
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Unmessagesansaucunespacequinedevraitjamaisélargirlabarrelatéraledelalistedesconversations '.repeat(3), media_id: null, reply_to_id: null })
  await expect(page.getByTestId('conversation-row')).toHaveCount(1)
  await expect(page.getByTestId('conversation-row')).toContainText('Unmessage')
  const overflow = await page.getByRole('listbox', { name: 'Conversations' }).evaluate((el) => el.scrollWidth - el.clientWidth)
  expect(overflow).toBeLessThanOrEqual(0)
})

test('a phone gets the page that sends to the app, with its invite link', async ({ browser }) => {
  const { devices } = await import('@playwright/test')
  const context = await browser.newContext({ ...devices['Pixel 7'] })
  const page = await context.newPage()
  const path = new URL(invite()).pathname
  await page.goto(path)
  await expect(page.getByTestId('get-the-app')).toBeVisible()
  await expect(page.getByText("Bije s'utilise avec l'app sur téléphone")).toBeVisible()
  await expect(page.getByText(`${BASE}${path}`)).toBeVisible()
  await expect(page.getByLabel('Ton nom')).toHaveCount(0)
  await context.close()
})

test("a phone that did not hand a Bijou's link to the app is told how to", async ({ browser }) => {
  const { devices } = await import('@playwright/test')
  const context = await browser.newContext({ ...devices['iPhone 15'] })
  const page = await context.newPage()
  await page.goto('/b/0f1e2d3c-4b5a-4968-8776-655443322110')
  await expect(page.getByTestId('get-the-app-bijou')).toContainText('Ouvrir dans Bije')
  const association = await page.request.get('/.well-known/apple-app-site-association')
  expect((await association.json()).applinks.details[0].components[0]['/']).toBe('/b/????????-????-????-????-????????????')
  await context.close()
})

test('the menu of a message: react with any emoji, copy, edit, delete', async ({ page, request }) => {
  // The headless browser's clipboard reads back empty: the copied text is recorded instead.
  await page.addInitScript(() => {
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: async (text: string) => { (window as unknown as { copied: string }).copied = text } } })
  })
  const { tom, conversation } = await directWithTom(page, request)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Coucou Léa', media_id: null, reply_to_id: null })
  await page.goto(`/c/${conversation}`)
  const messages = page.getByTestId('messages')

  // Someone else's message: reactions, Répondre, Copier, nothing else.
  const tomRow = page.locator('[data-row]').filter({ hasText: 'Coucou Léa' })
  await tomRow.locator('.bubble').click({ button: 'right' })
  const menu = page.getByRole('menu', { name: 'Actions sur le message' })
  await expect(menu.getByRole('menuitem', { name: 'Répondre' })).toBeVisible()
  await expect(menu.getByRole('menuitem', { name: 'Modifier' })).toHaveCount(0)
  await expect(menu.getByRole('menuitem', { name: 'Supprimer' })).toHaveCount(0)
  await menu.getByRole('menuitem', { name: 'Copier' }).click()
  await expect.poll(() => page.evaluate(() => (window as unknown as { copied?: string }).copied)).toBe('Coucou Léa')

  // Any emoji, from the picker's search.
  await tomRow.locator('.bubble').click({ button: 'right' })
  await menu.getByRole('menuitem', { name: 'Autre emoji' }).click()
  const picker = page.locator('emoji-picker')
  await picker.locator('input[type=search]').fill('fusée')
  await picker.getByRole('option', { name: /fusée/ }).first().click()
  await expect(tomRow.locator('.chip')).toHaveText('🚀')

  // My message: edit it from the menu, then delete it.
  await page.getByTestId('composer').fill('Une fote')
  await page.getByTestId('composer').press('Enter')
  const mine = page.locator('[data-row]').filter({ hasText: 'Une fote' })
  await expect(mine.locator('[data-message-id]')).toBeAttached()
  await mine.locator('.bubble').click({ button: 'right' })
  await menu.getByRole('menuitem', { name: 'Modifier' }).click()
  await expect(page.getByText('Modifier le message')).toBeVisible()
  await expect(page.getByTestId('composer')).toHaveValue('Une fote')
  await page.getByTestId('composer').fill('Une faute')
  await page.getByTestId('composer').press('Enter')
  await expect(messages.getByText('Une faute')).toBeVisible()
  await expect(page.locator('[data-row]').filter({ hasText: 'Une faute' })).toContainText('modifié')
  await expect(page.getByTestId('composer')).toHaveValue('')

  const edited = page.locator('[data-row]').filter({ hasText: 'Une faute' })
  await edited.hover()
  await edited.getByRole('button', { name: 'Plus d’actions' }).click()
  await menu.getByRole('menuitem', { name: 'Supprimer' }).click()
  await expect(messages.getByText('Message supprimé')).toBeVisible()
  await expect(messages.getByText('Une faute')).toHaveCount(0)
})

test('« Qui a lu » from the menu of a message, following the reads live', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Coucou Léa', media_id: null, reply_to_id: null })
  await page.goto(`/c/${conversation}`)
  const menu = page.getByRole('menu', { name: 'Actions sur le message' })
  const panel = page.getByRole('dialog', { name: 'Qui a lu' })

  // Someone else's message: I am in its audience.
  await page.locator('[data-row]').filter({ hasText: 'Coucou Léa' }).locator('.bubble').click({ button: 'right' })
  await menu.getByRole('menuitem', { name: 'Qui a lu' }).click()
  await expect(panel).toContainText('Toi')
  await page.keyboard.press('Escape')
  await expect(panel).toHaveCount(0)

  // My message: Tom has not read it, then reads it on his phone while the panel is open.
  await page.getByTestId('composer').fill('Tu as vu ?')
  await page.getByTestId('composer').press('Enter')
  const mine = page.locator('[data-row]').filter({ hasText: 'Tu as vu ?' })
  await expect(mine.locator('[data-message-id]')).toBeAttached()
  await mine.locator('.bubble').click({ button: 'right' })
  await menu.getByRole('menuitem', { name: 'Qui a lu' }).click()
  await expect(panel.getByRole('region', { name: 'Pas encore lu (1)', exact: true })).toContainText('Tom')
  await expect(panel.getByRole('region', { name: 'Lu (1)', exact: true })).toHaveCount(0)
  expect((await api(request, tom.token).put(`/conversations/${conversation}/read`, { seq: 1_000_000 })).ok()).toBe(true)
  await expect(panel.getByRole('region', { name: 'Lu (1)', exact: true })).toContainText('Tom')
  await expect(panel.getByText('Pas encore lu')).toHaveCount(0)
  await expect(mine.locator('.receipt')).toHaveText('Lu')
  await panel.getByRole('button', { name: 'Fermer' }).click()
  await expect(panel).toHaveCount(0)
})

test('settings: quick reactions and bubble style, seen by the others', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Réglages' }).click()
  const settings = page.getByRole('dialog', { name: 'Réglages' })

  // Quick reactions: remove one, add one from the picker.
  const list = settings.getByRole('list', { name: 'Mes réactions rapides' })
  await expect(list.getByRole('listitem')).toHaveCount(6)
  await settings.getByRole('button', { name: 'Retirer 😢' }).click()
  await expect(list.getByRole('listitem')).toHaveCount(5)
  await settings.getByRole('button', { name: 'Ajouter un emoji' }).click()
  await page.locator('emoji-picker').locator('input[type=search]').fill('fusée')
  await page.locator('emoji-picker').getByRole('option', { name: /fusée/ }).first().click()
  await expect(list).toContainText('🚀')
  await expect.poll(async () => (await (await api(request, tom.token).get('/quick-reactions')).json()).global).toBeNull()
  await expect.poll(async () => (await (await page.request.get('/quick-reactions')).json()).global).toEqual(['👍', '❤️', '😂', '😮', '🙏', '🚀'])

  // Bubble style: a model, saved; an unreadable pair cannot be saved.
  await settings.getByRole('button', { name: 'Modèle 2' }).click()
  await settings.getByRole('button', { name: 'Enregistrer' }).click()
  await expect(settings.getByRole('button', { name: 'Revenir au style par défaut' })).toBeVisible()
  await settings.locator('input[type=color]').nth(1).fill('#ffe066')
  await expect(settings.getByRole('alert')).toContainText('Contraste insuffisant')
  await expect(settings.getByRole('button', { name: 'Enregistrer' })).toBeDisabled()
  await page.keyboard.press('Escape')
  await expect(settings).toHaveCount(0)

  // The quick reactions of the menu follow; my bubble has my style.
  await page.goto(`/c/${conversation}`)
  await page.getByTestId('composer').fill('Avec style')
  await page.getByTestId('composer').press('Enter')
  const bubble = page.locator('[data-row]').filter({ hasText: 'Avec style' }).locator('.bubble')
  await expect(bubble).toHaveCSS('background-color', 'rgb(255, 214, 10)')
  await expect(page.locator('[data-row]').filter({ hasText: 'Avec style' }).locator('[data-message-id]')).toBeAttached()
  await bubble.click({ button: 'right' })
  await expect(page.getByRole('menu').getByRole('menuitem', { name: 'Réagir 🚀' })).toBeVisible()
  await page.keyboard.press('Escape')

  // Tom's style is hidden by default; « Afficher les styles des autres » shows it, my choice in a conversation wins.
  await request.patch(`${BASE}/users/me`, { headers: { Authorization: `Bearer ${tom.token}` }, data: { message_style: { bubble_color: '#1C1C1E', text_color: '#FFFFFF', font: 'serif' } } })
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Mon style', media_id: null, reply_to_id: null })
  const tomBubble = page.locator('[data-row]').filter({ hasText: 'Mon style' }).locator('.bubble')
  await expect(tomBubble).toBeVisible()
  await expect(tomBubble).not.toHaveCSS('background-color', 'rgb(28, 28, 30)')
  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Réglages' }).click()
  await settings.getByLabel('Afficher les styles des autres').check()
  await page.keyboard.press('Escape')
  await expect(tomBubble).toHaveCSS('background-color', 'rgb(28, 28, 30)')
  await expect(bubble).toHaveCSS('background-color', 'rgb(255, 214, 10)')
  // A setting of my account (the same on my other devices), not of this browser.
  await expect.poll(async () => (await (await page.request.get('/settings')).json()).show_others_styles).toBe(true)
  await page.getByTitle('Infos', { exact: true }).click()
  const info = page.getByRole('dialog', { name: 'Infos', exact: true })
  const others = info.getByLabel('Styles des autres', { exact: true })
  await expect(others.locator('option:checked')).toHaveText('Comme dans Réglages (affichés)')
  await others.selectOption({ label: 'Masqués' })
  await info.getByRole('button', { name: 'Fermer' }).click()
  await expect(tomBubble).not.toHaveCSS('background-color', 'rgb(28, 28, 30)')
  await expect.poll(async () => (await (await page.request.get('/settings')).json()).conversations).toEqual([{ conversation_id: conversation, show_others_styles: false }])
  await page.reload()
  await expect(tomBubble).toBeVisible()
  await expect(tomBubble).not.toHaveCSS('background-color', 'rgb(28, 28, 30)')
})

test('a conversation opens on the first unread message, read only once scrolled to the newest', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const say = (body: string) => api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body, media_id: null, reply_to_id: null })
  for (let i = 0; i < 5; i++) await say(`déjà lu ${i}`)
  await readAll(page, conversation)
  const readSeq = await leaReadSeq(page, conversation, leaId)
  // More than one page (50): the screen loads an older page to reach the bar.
  for (let i = 0; i < 80; i++) await say(`n°${String(i).padStart(2, '0')}`)

  await page.goto(`/c/${conversation}`)
  const messages = page.getByTestId('messages')
  const bar = messages.getByText('80 messages non lus')
  await expect(bar).toBeInViewport()
  const top = (await messages.boundingBox())!.y
  expect((await bar.boundingBox())!.y - top).toBeLessThan(40)
  await expect(messages.getByText('n°00', { exact: true })).toBeInViewport()
  await expect(messages.getByText('n°79')).not.toBeInViewport()
  // A new message while reading above does not pull the view down, and nothing is read yet.
  await say('n°80')
  await expect(messages.getByText('n°80')).toBeAttached()
  await page.waitForTimeout(500)
  expect((await bar.boundingBox())!.y - top).toBeLessThan(40)
  expect(await leaReadSeq(page, conversation, leaId)).toBe(readSeq)
  // « ↓ » (#3) counts the message that arrived meanwhile.
  await expect(page.getByTestId('jump-to-latest')).toBeVisible()
  await expect(page.getByTestId('jump-count')).toHaveText('1')

  // Down to the newest message, with the wheel like a user. From 10 unread, the summary is offered and holds
  // the read (as in the apps); dismissing it reads.
  await messages.hover()
  await expect.poll(async () => {
    await page.mouse.wheel(0, 5000)
    return messages.evaluate((el) => el.scrollHeight - el.scrollTop - el.clientHeight)
  }).toBeLessThan(120)
  await page.waitForTimeout(500)
  expect(await leaReadSeq(page, conversation, leaId)).toBe(readSeq)
  await page.getByRole('button', { name: 'Masquer le résumé' }).click()
  await expect(page.getByTestId('summary-pill')).toHaveCount(0)
  await expect.poll(() => leaReadSeq(page, conversation, leaId)).toBe(readSeq + 81)
  await expect(page.getByTestId('jump-to-latest')).toHaveCount(0)

  // Back up, then « ↓ » brings the newest message back.
  await messages.evaluate((el) => (el.scrollTop = 0))
  await page.getByTestId('jump-to-latest').click()
  await expect(messages.getByText('n°80')).toBeInViewport()
  await expect(page.getByTestId('jump-to-latest')).toHaveCount(0)
})

test('a photo downloads from the menu and from the viewer, named after its message', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==', 'base64')
  const upload = await request.post(`${BASE}/media`, { headers: { Authorization: `Bearer ${tom.token}` }, multipart: { file: { name: 'carre.png', mimeType: 'image/png', buffer: png } } })
  const media = (await upload.json()).id
  const sent = await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'image', body: '', media_id: media, reply_to_id: null })
  const createdAt = new Date((await sent.json()).created_at)
  const two = (n: number) => String(n).padStart(2, '0')
  // The browser runs in Europe/Paris (playwright.config.ts).
  const paris = new Date(createdAt.toLocaleString('en-US', { timeZone: 'Europe/Paris' }))
  const name = `Bije-${paris.getFullYear()}-${two(paris.getMonth() + 1)}-${two(paris.getDate())}-${two(paris.getHours())}${two(paris.getMinutes())}${two(paris.getSeconds())}.jpg`
  await page.goto(`/c/${conversation}`)

  const row = page.locator('[data-row]').filter({ has: page.locator('img[src$="/thumb"]') })
  await row.locator('.bubble').click({ button: 'right' })
  const fromMenu = page.waitForEvent('download')
  await page.getByRole('menu', { name: 'Actions sur le message' }).getByRole('menuitem', { name: 'Enregistrer la photo' }).click()
  const download = await fromMenu
  expect(download.suggestedFilename()).toBe(name)
  expect((await import('node:fs')).readFileSync(await download.path()).subarray(0, 2)).toEqual(Buffer.from([0xff, 0xd8]))

  // The 2 px photo sits under the hover bar: a click on it would land on the bar.
  await row.getByRole('button', { name: 'Ouvrir la photo' }).dispatchEvent('click')
  const fromViewer = page.waitForEvent('download')
  await page.getByRole('dialog', { name: 'Photo' }).getByRole('link', { name: 'Enregistrer la photo' }).click()
  expect((await fromViewer).suggestedFilename()).toBe(name)
  await expect(page.getByRole('dialog', { name: 'Photo' })).toBeVisible()
})

test('« Médias, liens et fichiers »: three tabs, a selection saved or copied, then « Déjà enregistrée » in the bubble', async ({ page, request, context }) => {
  const { tom, conversation } = await directWithTom(page, request)
  const auth = { Authorization: `Bearer ${tom.token}` }
  const send = (message: { kind: string; body?: string; media_id?: string }) =>
    api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), body: '', media_id: null, reply_to_id: null, ...message })
  const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAFklEQVR4nGP8z8DAwMDAxMDAwMDAAAANHQEDasKb6QAAAABJRU5ErkJggg==', 'base64')
  const photo = await (await request.post(`${BASE}/media`, { headers: auth, multipart: { file: { name: 'carre.png', mimeType: 'image/png', buffer: png } } })).json()
  await send({ kind: 'image', media_id: photo.id })
  const pdf = Buffer.from('%PDF-1.4\n%fin\n')
  const file = await (await request.post(`${BASE}/media`, {
    headers: auth, multipart: { purpose: 'file', file_name: 'Devis.pdf', file: { name: 'devis.pdf', mimeType: 'application/pdf', buffer: pdf } },
  })).json()
  await send({ kind: 'file', media_id: file.id })
  await send({ kind: 'text', body: 'Le gîte : `pas.ici` mais www.exemple.fr/gite' })
  await send({ kind: 'text', body: 'Rien à voir' })
  await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: BASE })
  await page.goto(`/c/${conversation}`)
  await page.getByTestId('conversation-header').click()
  const panel = page.getByRole('dialog', { name: 'Infos' })
  await panel.getByRole('button', { name: 'Médias, liens et fichiers' }).click()
  const shared = panel.getByTestId('shared-media')
  const items = shared.getByTestId('shared-item')
  await expect(items).toHaveCount(1)
  await expect(items.locator('img')).toHaveAttribute('src', `/media/${photo.id}/thumb`)

  // Médias: selected, saved (one download), the bar says so and the thumbnail gets its mark.
  await shared.getByRole('button', { name: 'Sélectionner' }).click()
  await items.click()
  await expect(shared.getByRole('status')).toHaveText('1 sélectionné')
  const fromTab = page.waitForEvent('download')
  await shared.getByRole('button', { name: 'Enregistrer' }).click()
  expect((await fromTab).suggestedFilename()).toMatch(/^Bije-\d{4}-\d{2}-\d{2}-\d{6}\.jpg$/)
  await expect(shared.getByRole('status')).toHaveText('1 photo enregistrée')
  await expect(items.getByTestId('saved-badge')).toBeVisible()

  // Liens: the text's first link (not the code), the site as its title; « Copier » copies the address.
  await shared.getByRole('radio', { name: 'Liens' }).click()
  await expect(items).toHaveCount(1)
  await expect(items).toHaveAttribute('href', 'https://www.exemple.fr/gite')
  await expect(items).toContainText('exemple.fr')
  await shared.getByRole('button', { name: 'Sélectionner' }).click()
  await items.click()
  await shared.getByRole('button', { name: 'Copier' }).click()
  await expect(shared.getByRole('status')).toHaveText('1 lien copié')
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('https://www.exemple.fr/gite')
  // Escape leaves the selection, not the page.
  await page.keyboard.press('Escape')
  await expect(shared.getByTestId('shared-selection')).toHaveCount(0)
  await expect(shared).toBeVisible()

  // Fichiers: a click downloads the file under its name and marks it.
  await shared.getByRole('radio', { name: 'Fichiers' }).click()
  await expect(items).toHaveCount(1)
  await expect(items).toContainText(`PDF · ${pdf.length} o`)
  const fromRow = page.waitForEvent('download')
  await items.click()
  expect((await fromRow).suggestedFilename()).toBe('Devis.pdf')
  await expect(items.getByTestId('saved-badge')).toHaveAttribute('aria-label', 'Déjà enregistré')

  // Back in the conversation: the photo says it is saved, its menu no longer offers to save it, even after a reload.
  await panel.getByRole('button', { name: 'Fermer' }).click()
  const row = page.locator('[data-row]').filter({ has: page.locator('img[src$="/thumb"]') })
  await expect(row.getByTestId('saved-badge')).toBeVisible()
  await page.reload()
  await expect(row.getByTestId('saved-badge')).toBeVisible()
  await row.locator('.bubble').click({ button: 'right' })
  const menu = page.getByRole('menu', { name: 'Actions sur le message' })
  await expect(menu.getByRole('menuitem', { name: 'Répondre' })).toBeVisible()
  await expect(menu.getByRole('menuitem', { name: 'Enregistrer la photo' })).toHaveCount(0)
})

test('deleting the account: a wrong password stays, then back to the sign-in; the messages stay under « Compte supprimé »', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  const name = (await (await page.request.get('/auth/web/session')).json()).user.display_name
  await page.goto(`/c/${conversation}`)
  await page.getByTestId('composer').fill('Avant de partir')
  await page.getByTestId('composer').press('Enter')
  await expect(page.locator('[data-row]').filter({ hasText: 'Avant de partir' }).locator('[data-message-id]')).toBeAttached()

  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Réglages' }).click()
  const settings = page.getByRole('dialog', { name: 'Réglages' })
  await expect(settings.getByRole('link', { name: 'Confidentialité' })).toHaveAttribute('href', '/confidentialite.html')
  await expect(settings.getByRole('link', { name: 'Assistance' })).toHaveAttribute('href', '/support.html')
  await settings.getByRole('button', { name: 'Supprimer mon compte' }).click()
  const confirm = page.getByRole('alertdialog', { name: 'Supprimer mon compte' })
  const destroy = confirm.getByRole('button', { name: 'Supprimer définitivement' })
  await expect(destroy).toBeDisabled()

  // Cancel, then a wrong password: nothing is deleted.
  await confirm.getByRole('button', { name: 'Annuler' }).click()
  await expect(confirm).toHaveCount(0)
  await settings.getByRole('button', { name: 'Supprimer mon compte' }).click()
  await confirm.getByLabel('Mot de passe').fill('mauvais mot')
  await destroy.click()
  await expect(confirm.getByRole('alert')).toHaveText('Mot de passe incorrect.')
  await expect(confirm).toBeVisible()

  await confirm.getByLabel('Mot de passe').fill('correct horse')
  await destroy.click()
  await expect(page.getByRole('heading', { name: 'Se connecter' })).toBeVisible()
  await expect(page.getByRole('link', { name: 'Confidentialité' })).toBeVisible()

  // Tom still has the message, from « Compte supprimé »; the old name no longer signs in.
  const users = (await (await api(request, tom.token).get('/users')).json()).users as { id: string; display_name: string; deleted: boolean }[]
  expect(users.some((u) => u.display_name === name)).toBe(false)
  const history = await (await api(request, tom.token).get(`/conversations/${conversation}/messages?before=1000`)).json()
  const kept = history.messages.find((m: { body: string }) => m.body === 'Avant de partir')
  expect(users.find((u) => u.id === kept.author_id)).toMatchObject({ display_name: 'Compte supprimé', deleted: true })
  await page.getByLabel('Nom').fill(name)
  await page.getByLabel('Mot de passe').fill('correct horse')
  await page.getByRole('button', { name: 'Se connecter' }).click()
  await expect(page.getByRole('alert')).toHaveText('Nom ou mot de passe incorrect.')
})

test('group info: the admin sets the description and AI instructions, members read them, roles change', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const created = await page.request.post('/conversations', {
    headers: { 'X-Bije-Client': 'web' },
    data: { kind: 'group', title: 'Mariage', member_ids: [tom.id] },
  })
  const conversation = (await created.json()).conversation.id
  await page.goto(`/c/${conversation}`)
  await page.getByTitle('Infos du groupe').click()
  const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
  await expect(panel.getByTestId('info.editDescription')).toHaveText('Ajouter une description')
  await panel.getByTestId('info.editDescription').click()
  await panel.getByLabel('Description').fill('Organisation du mariage')
  await panel.getByRole('button', { name: 'Enregistrer' }).click()
  await expect(panel.getByTestId('info-description')).toHaveText('Organisation du mariage')
  await panel.getByTestId('info.editAiInstructions').click()
  await panel.getByLabel('Consigne de @ia').fill('é'.repeat(1001))
  await expect(panel.getByRole('button', { name: 'Enregistrer' })).toBeDisabled()
  await panel.getByLabel('Consigne de @ia').fill('Réponds en alexandrins.')
  await panel.getByRole('button', { name: 'Enregistrer' }).click()
  await expect(panel.getByTestId('info-ai')).toContainText('Réponds en alexandrins.')

  // Tom joined as an admin (the default role of new members); Léa, the owner, takes the role back.
  await expect(panel.getByRole('listitem').filter({ hasText: 'Léa' })).toContainText('Propriétaire')
  await expect(panel.getByRole('listitem').filter({ hasText: 'Tom' })).toContainText('Admin')
  await panel.getByTestId(`member.${tom.id}.menu`).click()
  await panel.getByRole('menuitem', { name: "Retirer le rôle d'admin" }).click()
  await expect(panel.getByRole('listitem').filter({ hasText: 'Tom' })).not.toContainText('Admin')
  await page.keyboard.press('Escape')
  await expect(page.getByText(/a modifié la description du groupe/)).toBeVisible()
  await expect(page.getByTestId('messages').getByText(/a retiré le rôle d'admin à Tom/)).toBeVisible()

  // Tom (member, app) sees both; he cannot change them.
  const sync = await (await api(request, tom.token).get('/sync?since=0')).json()
  const group = sync.snapshot.conversations.find((c: { id: string }) => c.id === conversation)
  expect(group.ai_instructions).toBe('Réponds en alexandrins.')
  const denied = await request.patch(`${BASE}/conversations/${conversation}`, { headers: { Authorization: `Bearer ${tom.token}` }, data: { description: 'X' } })
  expect(denied.status()).toBe(403)
})

test('AI memory: an admin switches it on with the history, members read it, switching off forgets', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const created = await page.request.post('/conversations', {
    headers: { 'X-Bije-Client': 'web' },
    data: { kind: 'group', title: 'Mémoire', member_ids: [tom.id] },
  })
  const conversation = (await created.json()).conversation.id
  // Tom is a plain member.
  const role = await page.request.patch(`/conversations/${conversation}/members/${tom.id}`, { headers: { 'X-Bije-Client': 'web' }, data: { role: 'member' } })
  expect(role.status()).toBe(204)
  for (const body of ['On part à Lyon samedi', 'Je prends le train']) {
    await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: uid(), kind: 'text', body })
  }
  await page.goto(`/c/${conversation}`)
  await page.getByTitle('Infos du groupe').click()
  const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
  await panel.getByTestId('ai-memory-toggle').click()
  await panel.getByRole('button', { name: "Lire l'historique" }).click()
  await expect(panel.getByTestId('ai-memory-toggle')).toBeChecked()
  await panel.getByRole('button', { name: /Ce que l'IA retient/ }).click()
  // AI_PROVIDER=none in e2e: the backfill cannot read anything yet and stays pending (the total counts system lines too).
  await expect(panel.getByTestId('ai-memory-backfill')).toHaveText(/L'IA lit l'historique… 0 \/ \d+/)
  await expect(panel).toContainText("L'IA n'a encore rien retenu.")
  await expect(panel).toContainText('Pour lui faire oublier quelque chose')

  // Tom reads it, cannot switch it.
  const memory = await (await api(request, tom.token).get(`/conversations/${conversation}/ai/memory`)).json()
  expect(memory.enabled).toBe(true)
  const denied = await request.patch(`${BASE}/conversations/${conversation}`, { headers: { Authorization: `Bearer ${tom.token}` }, data: { ai_memory_enabled: false } })
  expect(denied.status()).toBe(403)

  // Switching off asks first.
  await panel.getByRole('button', { name: '‹ Infos du groupe' }).click()
  await panel.getByTestId('ai-memory-toggle').click()
  await panel.getByRole('button', { name: 'Désactiver et oublier' }).click()
  await expect(panel.getByTestId('ai-memory-toggle')).not.toBeChecked()
  await page.keyboard.press('Escape')
  await expect(page.getByTestId('messages').getByText(/a désactivé la mémoire de l'IA \(elle a tout oublié\)/)).toBeVisible()
})

test('external agents: an admin blocks them in a group, either side in a direct conversation (#224)', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const created = await page.request.post('/conversations', {
    headers: { 'X-Bije-Client': 'web' },
    data: { kind: 'group', title: 'Secret', member_ids: [tom.id] },
  })
  const conversation = (await created.json()).conversation.id
  await page.goto(`/c/${conversation}`)
  await page.getByTitle('Infos du groupe').click()
  const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
  const agents = panel.getByTestId('info.agents')
  await expect(agents).toBeChecked()
  await expect(panel.getByTestId('info.agents.footer')).toContainText('@ia n\'est pas concernée')
  await agents.click()
  await expect(agents).not.toBeChecked()
  await page.keyboard.press('Escape')
  await expect(page.getByTestId('messages').getByText(/a bloqué les agents IA externes/)).toBeVisible()
})

test('external agents: in a direct conversation, the other side blocks them and my switch stays mine (#224)', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  const blocked = await request.patch(`${BASE}/conversations/${conversation}`, { headers: { Authorization: `Bearer ${tom.token}` }, data: { agents_blocked: true } })
  expect(blocked.status()).toBe(200)
  await page.goto(`/c/${conversation}`)
  await page.getByTitle('Infos', { exact: true }).click()
  const info = page.getByRole('dialog', { name: 'Infos' })
  await expect(info.getByTestId('info.agents')).toBeChecked()
  await expect(info.getByTestId('info.agents.footer')).toContainText(/Tom.* a bloqué les agents IA externes/)
})

const VOICE_M4A = new URL('../../server/tests/fixtures/voice-2s.m4a', import.meta.url)

/** No real microphone in the test browser: a MediaRecorder that hands over the 2-second fixture. */
async function fakeMicrophone(page: Page) {
  await page.addInitScript((base64: string) => {
    const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0))
    class FakeRecorder {
      static isTypeSupported(type: string) { return type.startsWith('audio/mp4') }
      state = 'inactive'
      ondataavailable: ((event: { data: Blob }) => void) | null = null
      onstop: (() => void) | null = null
      start() { this.state = 'recording' }
      stop() {
        this.state = 'inactive'
        this.ondataavailable?.({ data: new Blob([bytes], { type: 'audio/mp4' }) })
        setTimeout(() => this.onstop?.(), 0)
      }
    }
    Object.defineProperty(window, 'MediaRecorder', { value: FakeRecorder, configurable: true })
    Object.defineProperty(navigator, 'mediaDevices', {
      value: { getUserMedia: async () => ({ getTracks: () => [{ stop() {} }] }) },
      configurable: true,
    })
  }, readFileSync(VOICE_M4A).toString('base64'))
}

test('a voice message: recorded, sent, transcribed live; one from the app plays (#14)', async ({ page, request }) => {
  await fakeMicrophone(page)
  const { tom, conversation } = await directWithTom(page, request)
  await page.goto(`/c/${conversation}`)

  // The microphone stands where « Envoyer » is while the field is empty.
  const mic = page.getByRole('button', { name: 'Enregistrer un vocal' })
  await expect(mic).toBeVisible()
  await page.getByTestId('composer').fill('x')
  await expect(mic).toBeHidden()
  await page.getByTestId('composer').fill('')

  // Under a second: nothing is sent.
  await mic.click()
  await expect(page.getByTestId('voice-recording')).toBeVisible()
  await page.getByRole('button', { name: 'Envoyer le vocal' }).click()
  await expect(page.getByTestId('voice-recording')).toBeHidden()
  await expect(page.getByTestId('voice')).toHaveCount(0)

  // A real take: sent, then its transcript arrives by message.updated.
  await mic.click()
  await page.waitForTimeout(1_500)
  await page.getByRole('button', { name: 'Envoyer le vocal' }).click()
  const mine = page.getByTestId('voice').last()
  await expect(mine).toBeVisible()
  await expect(mine.getByTestId('voice-transcript')).toHaveText('Bonjour depuis le faux Whisper.', { timeout: 30_000 })
  await expect(mine).toContainText('0:02')
  await expect(page.getByTestId('messages')).not.toContainText('modifié')

  // Tom's app sends one: Léa's list shows it, and her browser fetches the audio when she plays it.
  const upload = await request.post(`${BASE}/media`, {
    headers: { Authorization: `Bearer ${tom.token}` },
    multipart: { purpose: 'voice', file: { name: 'voice.m4a', mimeType: 'audio/mp4', buffer: readFileSync(VOICE_M4A) } },
  })
  expect(upload.ok()).toBe(true)
  const media = await upload.json()
  expect(media.duration_ms).toBeGreaterThan(1_000)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'voice', body: '', media_id: media.id, reply_to_id: null })
  await expect(page.getByTestId('voice')).toHaveCount(2)
  await expect(page.getByTestId('conversation-row').first()).toContainText('🎤 Message vocal (0:02)')
  const fetched = page.waitForResponse((response) => response.url().endsWith(`/media/${media.id}`))
  await page.getByTestId('voice').last().getByRole('button', { name: 'Écouter le vocal' }).click()
  expect([200, 206]).toContain((await fetched).status())
})

test('a file: chosen from the « + » menu, sent with a caption, downloaded; files go both ways', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  await page.goto(`/c/${conversation}`)

  // The « + » menu offers a photo or a video, or a file, and closes on Escape.
  const plus = page.getByRole('button', { name: 'Joindre une photo, une vidéo ou un fichier' })
  const menu = page.getByRole('menu', { name: 'Joindre' })
  await plus.click()
  await expect(menu.getByRole('menuitem', { name: 'Photo ou vidéo…' })).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(menu).toHaveCount(0)
  const chooseFile = async (file: { name: string; mimeType: string; buffer: Buffer }) => {
    await plus.click()
    const chooser = page.waitForEvent('filechooser')
    await menu.getByRole('menuitem', { name: 'Fichier…' }).click()
    await (await chooser).setFiles(file)
  }

  // An empty file is refused at once.
  await chooseFile({ name: 'vide.txt', mimeType: 'text/plain', buffer: Buffer.alloc(0) })
  await expect(page.getByRole('alert')).toContainText('Ce fichier est vide.')
  await expect(page.getByTestId('pending-file')).toHaveCount(0)

  // A text file waits above the field, then leaves with « Envoyer », the text as its caption.
  const text = 'Bonjour depuis un fichier.\n'
  await chooseFile({ name: 'notes réunion.txt', mimeType: 'text/plain', buffer: Buffer.from(text) })
  await expect(page.getByTestId('pending-file')).toContainText('notes réunion.txt')
  await expect(page.getByTestId('pending-file')).toContainText('TXT · 27 o')
  await page.getByTestId('composer').fill('Le compte rendu')
  await page.getByTestId('composer').press('Enter')
  await expect(page.getByTestId('pending-file')).toHaveCount(0)
  const mine = page.locator('[data-row]').filter({ hasText: 'notes réunion.txt' })
  await expect(mine.locator('[data-message-id]')).toBeAttached()
  await expect(mine.getByTestId('file-card')).toContainText('TXT · 27 o')
  await expect(mine).toContainText('Le compte rendu')
  await expect(page.getByTestId('conversation-row').first()).toContainText('📎 notes réunion.txt')

  // A click on the card downloads it under its name.
  const fromCard = page.waitForEvent('download')
  await mine.getByTestId('file-card').click()
  const download = await fromCard
  expect(download.suggestedFilename()).toBe('notes réunion.txt')
  expect(readFileSync(await download.path()).toString()).toBe(text)

  // Tom's app gets the message and the file itself.
  const history = await (await api(request, tom.token).get(`/conversations/${conversation}/messages?before=1000`)).json()
  const sent = history.messages.find((m: { kind: string }) => m.kind === 'file')
  expect(sent).toMatchObject({ body: 'Le compte rendu', file: { name: 'notes réunion.txt', size: 27, mime: 'text/plain' } })
  const fetched = await api(request, tom.token).get(`/media/${sent.media_id}`)
  expect(await fetched.text()).toBe(text)
  expect(fetched.headers()['content-disposition']).toMatch(/^attachment/)

  // The caption can be emptied with « Modifier »; the card stays.
  await mine.locator('.bubble').click({ button: 'right' })
  await page.getByRole('menu', { name: 'Actions sur le message' }).getByRole('menuitem', { name: 'Modifier' }).click()
  await expect(page.getByText('Modifier le message').locator('..')).toContainText('📎 notes réunion.txt')
  await expect(page.getByTestId('composer')).toHaveValue('Le compte rendu')
  await page.getByTestId('composer').fill('')
  await page.getByTestId('composer').press('Enter')
  await expect(mine).toContainText('modifié')
  await expect(mine).not.toContainText('Le compte rendu')
  await expect(mine.getByTestId('file-card')).toBeVisible()

  // Tom sends a PDF from his app: Léa sees its card live, and saves it from the menu.
  const pdf = Buffer.from('%PDF-1.4\n%fin\n')
  const upload = await request.post(`${BASE}/media`, {
    headers: { Authorization: `Bearer ${tom.token}` },
    multipart: { purpose: 'file', file_name: 'Compte rendu été.pdf', file: { name: 'cr.pdf', mimeType: 'application/pdf', buffer: pdf } },
  })
  expect(upload.status()).toBe(201)
  const media = await upload.json()
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'file', body: '', media_id: media.id, reply_to_id: null })
  const tomCard = page.getByTestId('file-card').filter({ hasText: 'Compte rendu été.pdf' })
  await expect(tomCard).toContainText(`PDF · ${pdf.length} o`)
  await expect(page.getByTestId('conversation-row').first()).toContainText('📎 Compte rendu été.pdf')
  await tomCard.click({ button: 'right' })
  const fromMenu = page.waitForEvent('download')
  await page.getByRole('menu', { name: 'Actions sur le message' }).getByRole('menuitem', { name: 'Enregistrer le fichier' }).click()
  const saved = await fromMenu
  expect(saved.suggestedFilename()).toBe('Compte rendu été.pdf')
  expect(readFileSync(await saved.path())).toEqual(pdf)
})

// A 1.2 s H.264 MP4, 320 × 180, without sound (ffmpeg testsrc2, `-movflags +faststart`).
const CLIP_MP4 = new URL('./fixtures/clip.mp4', import.meta.url)

test('a video: chosen from « Photo ou vidéo… », sent with a caption, played from the server; videos go both ways', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  await page.goto(`/c/${conversation}`)
  const plus = page.getByRole('button', { name: 'Joindre une photo, une vidéo ou un fichier' })
  const menu = page.getByRole('menu', { name: 'Joindre' })
  const choose = async (file: { name: string; mimeType: string; buffer: Buffer }) => {
    await plus.click()
    const chooser = page.waitForEvent('filechooser')
    await menu.getByRole('menuitem', { name: 'Photo ou vidéo…' }).click()
    await (await chooser).setFiles(file)
  }

  // Another kind of video is refused at once: it can leave as a file.
  await choose({ name: 'clip.webm', mimeType: 'video/webm', buffer: Buffer.from('webm') })
  await expect(page.getByRole('alert')).toContainText('Seuls les MP4 et les MOV peuvent être envoyés comme vidéo.')
  await expect(page.getByTestId('pending-video')).toHaveCount(0)

  // An MP4 waits above the field (its poster and length once the browser has read it), then leaves with its caption.
  const clip = readFileSync(CLIP_MP4)
  await choose({ name: 'clip.mp4', mimeType: 'video/mp4', buffer: clip })
  await expect(page.getByTestId('pending-video')).toBeVisible()
  const send = page.getByRole('button', { name: 'Envoyer', exact: true })
  await expect(send).toBeEnabled({ timeout: 15_000 })
  await page.getByTestId('composer').fill('Le premier pas')
  // The upload slowed down (about 4 s for the clip): its bubble shows how much has left, a ring and « n % » (#355).
  const cdp = await page.context().newCDPSession(page)
  await cdp.send('Network.enable')
  await cdp.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: 4_000 })
  await send.click()
  await expect(page.getByTestId('pending-video')).toHaveCount(0)
  await expect(page.getByTestId('video-progress')).toBeVisible()
  await expect(page.getByTestId('video-bubble')).toContainText(/\d+\s%/)
  await cdp.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 })
  await expect(page.getByTestId('video-progress')).toHaveCount(0, { timeout: 15_000 })
  const mine = page.locator('[data-row]').filter({ hasText: 'Le premier pas' })
  await expect(mine.locator('[data-message-id]')).toBeAttached({ timeout: 15_000 })
  const bubble = mine.getByRole('button', { name: 'Lire la vidéo, 0:01' })
  await expect(bubble).toContainText('0:01')
  await expect(page.getByTestId('conversation-row').first()).toContainText('🎬 Le premier pas')

  // Tom's app gets the message and the video as it was sent, read by the server.
  const history = await (await api(request, tom.token).get(`/conversations/${conversation}/messages?before=1000`)).json()
  const sent = history.messages.find((m: { kind: string }) => m.kind === 'video')
  expect(sent).toMatchObject({ body: 'Le premier pas', video: { width: 320, height: 180, size: clip.length, mime: 'video/mp4' } })
  expect(sent.video.duration_ms).toBeGreaterThanOrEqual(1000)
  const fetched = await api(request, tom.token).get(`/media/${sent.media_id}`)
  expect(fetched.headers()['content-type']).toBe('video/mp4')
  expect(await fetched.body()).toEqual(clip)
  // The poster the browser made, when it could decode the video.
  if (sent.video.poster) await expect(bubble.locator('img')).toHaveAttribute('src', `/media/${sent.media_id}/thumb`)

  // A click opens the player, streamed from the server; « Enregistrer » downloads it as video.mp4.
  const streamed = page.waitForResponse((response) => response.url().endsWith(`/media/${sent.media_id}`))
  await bubble.click()
  const viewer = page.getByRole('dialog', { name: 'Vidéo' })
  await expect(viewer).toBeVisible()
  expect([200, 206]).toContain((await streamed).status())
  await expect(viewer.getByRole('link', { name: 'Enregistrer la vidéo' })).toHaveAttribute('download', 'video.mp4')
  await page.keyboard.press('Escape')
  await expect(viewer).toHaveCount(0)

  // The caption can be emptied with « Modifier »; the video stays. The row is found by its message from now on: its
  // caption goes.
  const id = await mine.locator('[data-message-id]').first().getAttribute('data-message-id')
  const row = page.locator('[data-row]').filter({ has: page.locator(`[data-message-id="${id}"]`) })
  await mine.locator('.bubble').click({ button: 'right' })
  await page.getByRole('menu', { name: 'Actions sur le message' }).getByRole('menuitem', { name: 'Modifier' }).click()
  await expect(page.getByText('Modifier le message').locator('..')).toContainText('🎬 Le premier pas')
  await page.getByTestId('composer').fill('')
  await page.getByTestId('composer').press('Enter')
  await expect(row).toContainText('modifié')
  await expect(row).not.toContainText('Le premier pas')
  await expect(row.getByRole('button', { name: 'Lire la vidéo, 0:01' })).toBeVisible()

  // Tom sends a video without a poster from his app: Léa sees it live, on dark grey.
  const upload = await request.post(`${BASE}/media`, {
    headers: { Authorization: `Bearer ${tom.token}` },
    multipart: { purpose: 'video', file: { name: 'clip.mp4', mimeType: 'video/mp4', buffer: clip } },
  })
  expect(upload.status()).toBe(201)
  const media = await upload.json()
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'video', body: '', media_id: media.id, reply_to_id: null })
  await expect(page.getByTestId('video-bubble')).toHaveCount(2)
  await expect(page.getByTestId('video-bubble').last().locator('img')).toHaveCount(0)
  await expect(page.getByTestId('conversation-row').first()).toContainText('🎬 Vidéo (0:01)')
})

test('the list search: people first (a click starts a conversation), then groups with the members found', async ({ page, request }) => {
  const id = uid()
  const tom = await registerApp(request, `Tom${id}`)
  const martin = await registerApp(request, `Martin${id}`)
  await registerWeb(page, `Léa${id}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  await api(request, tom.token).post('/conversations', { kind: 'group', title: `Famille${id}`, member_ids: [leaId, martin.id] })
  await expect(page.getByTestId('conversation-row').filter({ hasText: `Famille${id}` })).toBeVisible()

  // Martin has no conversation with Léa yet: offered as a person, and named under the group.
  await page.getByLabel('Rechercher une conversation').fill(`martin${id}`)
  await expect(page.getByTestId('search-person')).toHaveText(new RegExp(`Martin${id}`))
  const group = page.getByTestId('conversation-row').filter({ hasText: `Famille${id}` })
  await expect(group.getByTestId('search-members')).toHaveText(`avec Martin${id}`)
  // « Messages » (#31) follows, empty: nobody wrote that name.
  await expect(page.getByText('Aucun message', { exact: true })).toBeVisible()
  const labels = await page.locator('li.section').allTextContents()
  expect(labels).toEqual(['Personnes', 'Groupes', 'Messages'])

  // A click opens the new direct conversation; searching again finds it, not the person.
  await page.getByTestId('search-person').click()
  await expect(page).toHaveURL(/\/c\/[0-9a-f-]+$/)
  await expect(page.getByLabel('Rechercher une conversation')).toHaveValue('')
  await page.getByLabel('Rechercher une conversation').fill(`martin${id}`)
  await expect(page.getByTestId('search-person')).toHaveCount(0)
  await expect(page.getByTestId('conversation-row').first()).toContainText(`Martin${id}`)
  await expect(page.getByTestId('conversation-row').nth(1)).toContainText(`Famille${id}`)
})

test('message search (#31): from the list, a result far back opens on its message; in the conversation, ↑ and ↓', async ({ page, request }) => {
  const id = uid()
  const tom = await registerApp(request, `Tom${id}`)
  await registerWeb(page, `Léa${id}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const group = (await (await api(request, tom.token).post('/conversations', { kind: 'group', title: `Famille${id}`, member_ids: [leaId] })).json()).conversation.id
  const say = (body: string) => api(request, tom.token).post(`/conversations/${group}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body, media_id: null, reply_to_id: null })
  // The code, then more than a page (50, the snapshot) of chatter, then the café twice.
  await say(`Le code du portail${id} est 4521`)
  await say(`On se retrouve au Café de la gare${id} ?`)
  for (let i = 0; i < 120; i++) await say(`bavardage ${i}`)
  await say(`Le cafe de la GARE${id}, à 8 h`)
  await expect(page.getByTestId('conversation-row').filter({ hasText: `Famille${id}` })).toBeVisible()

  // The list: accents and case ignored, the word in bold, a click goes 120 messages back.
  await page.getByLabel('Rechercher une conversation').fill(`PORTAIL${id}`)
  const result = page.getByTestId('search-message')
  await expect(result).toHaveCount(1)
  await expect(result).toContainText(`Famille${id}`)
  await expect(result).toContainText(`Tom${id} : Le code du portail${id} est 4521`)
  await expect(result.locator('strong')).toHaveText(`portail${id}`)
  await result.click()
  const messages = page.getByTestId('messages')
  const row = (body: string) => messages.locator('.row-wrap', { has: page.getByText(body, { exact: true }) })
  await expect(row(`Le code du portail${id} est 4521`)).toBeInViewport()
  await expect(row(`Le code du portail${id} est 4521`)).toHaveClass(/flash/)

  // In the conversation: two results, newest first, then ↑ to the older one and ↓ back.
  await page.getByTestId('conversation-search').click()
  await expect(page.getByTestId('conversation-search-field')).toBeFocused()
  await page.getByTestId('conversation-search-field').fill(`gare${id} cafe`)
  await expect(page.getByTestId('search-result')).toHaveCount(2)
  await page.getByTestId('search-result').first().click()
  await expect(page.getByTestId('search-position')).toHaveText('1 sur 2')
  await expect(row(`Le cafe de la GARE${id}, à 8 h`)).toBeInViewport()
  await expect(page.getByTestId('search-newer')).toBeDisabled()
  await page.getByTestId('search-older').click()
  await expect(page.getByTestId('search-position')).toHaveText('2 sur 2')
  await expect(row(`On se retrouve au Café de la gare${id} ?`)).toBeInViewport()
  await expect(page.getByTestId('search-older')).toBeDisabled()
  await page.getByTestId('search-newer').click()
  await expect(page.getByTestId('search-position')).toHaveText('1 sur 2')
  // Escape closes: the composer is back.
  await page.keyboard.press('Escape')
  await expect(page.getByTestId('search-bar')).toHaveCount(0)
  await expect(page.getByTestId('conversation-search')).toBeVisible()
})

test('« Demander à l’IA »: the first row of the list search and of a conversation\'s results; without an AI, the card says so', async ({ page, request }) => {
  // The test server runs without an AI (AI_PROVIDER=none): every question answers 503.
  const { tom, conversation } = await directWithTom(page, request)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Le code est 4521', media_id: null, reply_to_id: null })
  await expect(page.getByTestId('conversation-row')).toHaveCount(1)

  // The list: the row from 2 characters, above the words' results; touched, the card with « Réessayer ».
  const field = page.getByLabel('Rechercher une conversation')
  await field.fill('c')
  await expect(page.getByTestId('ask-ai')).toHaveCount(0)
  await field.fill('le code du portail ?')
  const row = page.getByTestId('ask-ai')
  await expect(row).toContainText('Demander à l’IA')
  await expect(row).toContainText('« le code du portail ? »')
  await row.click()
  const card = page.getByTestId('ask-card')
  await expect(card).toContainText('L’IA est indisponible pour le moment.')
  await expect(card.getByRole('button', { name: 'Réessayer' })).toBeVisible()
  // Editing the question brings the row back.
  await field.fill('le code du portail')
  await expect(page.getByTestId('ask-ai')).toContainText('« le code du portail »')
  await expect(card).toHaveCount(0)

  // A conversation: the row above its results, the same answer.
  await field.fill('')
  await page.getByTestId('conversation-row').click()
  await page.getByTestId('conversation-search').click()
  await page.getByTestId('conversation-search-field').fill('code')
  await expect(page.getByTestId('search-result')).toHaveCount(1)
  const results = page.getByTestId('search-results')
  await expect(results.locator('li').first().getByTestId('ask-ai')).toContainText('« code »')
  await results.getByTestId('ask-ai').click()
  await expect(results.getByTestId('ask-card')).toContainText('L’IA est indisponible pour le moment.')
  // Closing the search forgets the card.
  await page.keyboard.press('Escape')
  await page.getByTestId('conversation-search').click()
  await page.getByTestId('conversation-search-field').fill('code')
  await expect(results.getByTestId('ask-ai')).toBeVisible()
  await expect(results.getByTestId('ask-card')).toHaveCount(0)
})

test('a GIF: picked in the panel with the reply, the draft kept; an own GIF stays animated', async ({ page, request }) => {
  const { tom, conversation } = await directWithTom(page, request)
  await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Une réaction ?', media_id: null, reply_to_id: null })
  await page.goto(`/c/${conversation}`)

  // Reply to Tom, type a draft, then « + » → « GIF ».
  await page.locator('[data-row]').filter({ hasText: 'Une réaction ?' }).locator('.bubble').click({ button: 'right' })
  await page.getByRole('menu', { name: 'Actions sur le message' }).getByRole('menuitem', { name: 'Répondre' }).click()
  await page.getByTestId('composer').fill('Mon brouillon')
  await page.getByRole('button', { name: 'Joindre une photo, une vidéo ou un fichier' }).click()
  await page.getByRole('menuitem', { name: 'GIF' }).click()

  const panel = page.getByRole('dialog', { name: 'GIF' })
  await expect(panel.getByTestId('gif-search')).toHaveAttribute('placeholder', 'Rechercher sur KLIPY')
  await expect(panel.getByRole('img', { name: 'Propulsé par KLIPY' })).toBeVisible()
  await expect(panel.getByRole('button', { name: 'Bravo' })).toBeVisible()
  await panel.getByTestId('gif-search').fill('rien')
  await expect(panel.getByTestId('gif-message')).toHaveText('Aucun GIF trouvé')
  await panel.getByTestId('gif-search').fill('chat')
  await panel.getByRole('button', { name: 'Chat qui danse' }).click()
  await expect(panel).toHaveCount(0)
  await expect(page.getByTestId('composer')).toHaveValue('Mon brouillon')

  // Acknowledged: it plays the stored file, with the badge and the quote.
  const sent = page.locator('[data-row]').filter({ has: page.locator('.gif-badge') }).last()
  await expect(sent.locator('img[src^="/media/"]:not([src$="/thumb"])')).toBeVisible({ timeout: 15_000 })
  await expect(sent).toContainText('Une réaction ?')
  const stored = await page.request.get((await sent.locator('img[src^="/media/"]').getAttribute('src'))!)
  expect(stored.headers()['content-type']).toBe('image/webp')

  // An own animated GIF, chosen as a photo: sent as is, the draft as its caption.
  const own = Buffer.from('R0lGODlhBAAEAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAABAAEAAAICQABCBxIsCCAgAAh+QQBCgABACwAAAAABAAEAIEAAP8AAAAAAAAAAAAICQABCBxIsCCAgAA7', 'base64')
  await page.getByTestId('photo-picker').setInputFiles({ name: 'danse.gif', mimeType: 'image/gif', buffer: own })
  await page.getByRole('button', { name: 'Envoyer', exact: true }).click()
  const mine = page.locator('[data-row]').filter({ hasText: 'Mon brouillon' }).filter({ has: page.locator('.gif-badge') })
  const image = mine.locator('img[src^="/media/"]:not([src$="/thumb"])')
  await expect(image).toBeVisible({ timeout: 15_000 })
  const bytes = await (await page.request.get((await image.getAttribute('src'))!)).body()
  expect(bytes.subarray(0, 6).toString()).toBe('GIF89a')

  // Klipy over quota: the panel says so (last, the server may keep Klipy aside for a while).
  await page.getByRole('button', { name: 'Joindre une photo, une vidéo ou un fichier' }).click()
  await page.getByRole('menuitem', { name: 'GIF' }).click()
  await panel.getByTestId('gif-search').fill('panne')
  await expect(panel.getByTestId('gif-message')).toHaveText('Recherche de GIF indisponible pour le moment')
})

// A 64×64 red PNG: big enough to be a profile or group photo.
const RED_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAT0lEQVR42u3PQQkAAAgEsIt2/VMYxQi+hcEKLNO+FgEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQGBywJL5wFL7paNnAAAAABJRU5ErkJggg==',
  'base64',
)

test('profile and devices (#70): name and photo seen by the others, another device revoked, then this browser', async ({ page, request }) => {
  const lea = `Léa${uid()}`
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, lea)
  // Léa also signs in with the app: a second device.
  expect((await request.post(`${BASE}/auth/login`, { data: { display_name: lea, password: 'correct horse', device_name: 'iPhone de Léa' } })).status()).toBe(200)
  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Réglages' }).click()
  const settings = page.getByRole('dialog', { name: 'Réglages' })

  // A name refused before the request, then a new one.
  const field = settings.getByTestId('profile-name')
  await field.fill('Léa@bije')
  await settings.getByTestId('profile-save').click()
  await expect(settings.getByRole('alert')).toHaveText('Le nom ne peut pas contenir « @ ».')
  const renamed = `Léa M${uid()}`
  await field.fill(renamed)
  await settings.getByTestId('profile-save').click()
  await expect(settings.getByTestId('profile-save')).toHaveCount(0)
  await expect.poll(async () => ((await (await api(request, tom.token).get('/users')).json()).users as { display_name: string }[]).some((u) => u.display_name === renamed)).toBe(true)

  // A photo, shown large on a click, then removed.
  await settings.getByTestId('profile-photo-picker').setInputFiles({ name: 'moi.png', mimeType: 'image/png', buffer: RED_PNG })
  await expect(settings.getByTestId('profile-photo')).toBeVisible()
  await settings.getByTestId('profile-photo').click()
  await expect(page.getByRole('dialog', { name: `Photo de profil de ${renamed}` })).toBeVisible()
  await page.keyboard.press('Escape')
  await expect(settings).toBeVisible()
  await settings.getByTestId('profile-remove-photo').click()
  await expect(settings.getByTestId('profile-photo')).toHaveCount(0)

  // Devices: this browser first, then the iPhone, revoked.
  const devices = settings.getByTestId('devices').getByRole('listitem')
  await expect(devices).toHaveCount(2)
  await expect(devices.first()).toContainText('Cet appareil')
  await expect(devices.nth(1)).toContainText('iPhone de Léa')
  await devices.nth(1).getByTestId('device-revoke').click()
  await expect(devices).toHaveCount(1)
  // Revoking this browser asks first, then goes back to the sign-in.
  await devices.first().getByTestId('device-revoke').click()
  await settings.getByRole('alertdialog').getByRole('button', { name: 'Déconnecter' }).click()
  await expect(page.getByRole('heading', { name: 'Se connecter' })).toBeVisible()
})

test('new conversation (#70): a direct message, a group; the admin renames, adds, sets the photo, mutes, picks the quick reactions', async ({ page, request }) => {
  const tomName = `Tom${uid()}`
  const anneName = `Anne${uid()}`
  const tom = await registerApp(request, tomName)
  const anne = await registerApp(request, anneName)
  await registerWeb(page, `Léa${uid()}`)

  // A direct message: a click on the person opens it.
  await page.getByTestId('new-conversation-button').click()
  let dialog = page.getByRole('dialog', { name: 'Nouvelle conversation' })
  await dialog.getByLabel('Rechercher une personne').fill(tomName)
  await expect(dialog.getByTestId('new-person')).toHaveCount(1)
  await dialog.getByTestId('new-person').click()
  await expect(dialog).toHaveCount(0)
  await expect(page.getByRole('heading', { name: tomName })).toBeVisible()

  // A group: a name and a member; the AI is offered here.
  await page.getByTestId('new-conversation-button').click()
  dialog = page.getByRole('dialog', { name: 'Nouvelle conversation' })
  await dialog.getByTestId('new-kind-group').click()
  await expect(dialog.getByRole('checkbox', { name: 'ia IA', exact: true })).toBeVisible()
  const create = dialog.getByTestId('new-group-create')
  await expect(create).toBeDisabled()
  await dialog.getByTestId('new-group-title').fill('Randonnée')
  await expect(create).toBeDisabled()
  await dialog.getByLabel('Rechercher une personne').fill(tomName)
  await dialog.getByTestId('new-person').click()
  await create.click()
  await expect(page.getByRole('heading', { name: 'Randonnée' })).toBeVisible()
  const conversation = page.url().split('/c/')[1]

  // Rename, add Anne, a photo.
  await page.getByTitle('Infos du groupe').click()
  const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
  await expect(panel.getByTestId('info-identity')).toContainText('2 membres')
  await panel.getByTestId('group-rename').click()
  await panel.getByTestId('group-title-field').fill('Randonnée du dimanche')
  await panel.getByRole('button', { name: 'Renommer' }).click()
  await expect(panel.getByTestId('info-title')).toHaveText('Randonnée du dimanche')
  // The Ajouter button keeps the id of the old « Ajouter un membre » row on its label.
  await expect(panel.getByTestId('info.action.add').getByTestId('add-member-button')).toBeVisible()
  await panel.getByTestId('add-member-button').click()
  await panel.getByLabel('Rechercher une personne').fill(anneName)
  await panel.getByTestId('add-member-user').click()
  await expect(panel.getByTestId('info-identity')).toContainText('3 membres')
  await expect(panel.getByRole('listitem').filter({ hasText: anneName })).toBeVisible()
  await panel.getByTestId('group-photo-picker').setInputFiles({ name: 'groupe.png', mimeType: 'image/png', buffer: RED_PNG })
  // The admin's photo opens its menu (#224): see, choose, remove.
  await expect(panel.getByTestId('info-photo')).toBeVisible()
  await panel.getByTestId('info-photo').click()
  await expect(panel.getByTestId('group-photo-remove')).toBeVisible()
  await panel.getByTestId('group-photo-view').click()
  await expect(page.getByRole('dialog', { name: 'Photo de Randonnée du dimanche' })).toBeVisible()
  await page.keyboard.press('Escape')

  // Mute « Toujours »: what the apps send (year 4001).
  await panel.getByTestId('info.action.mute').click()
  await panel.getByTestId('mute.always').click()
  await expect(panel.getByTestId('info.action.mute')).toHaveText('En silence')
  await expect(panel.getByTestId('mute-state')).toHaveText('En silence : Toujours')
  await panel.getByTestId('info.action.mute').click()
  await expect(panel.getByTestId('mute.always')).toHaveAttribute('aria-checked', 'true')
  await page.keyboard.press('Escape')
  await expect.poll(async () => {
    const { snapshot } = await (await page.request.get('/sync?since=0')).json()
    const me = snapshot.members.find((m: { conversation_id: string; user_id: string }) => m.conversation_id === conversation && m.user_id !== tom.id && m.user_id !== anne.id)
    return me.muted_until
  }).toMatch(/^4001-01-01/)

  // The group's quick reactions, seen by Tom; then mine here, for me only.
  await panel.getByTestId('info.quickReactions').click()
  await panel.getByTestId('info-quick-group').click()
  await expect(panel.getByTestId('quick-reactions-state')).toHaveText('Aucune liste du groupe : chacun voit la sienne')
  await panel.getByRole('button', { name: 'Retirer 😢' }).click()
  await expect(panel.getByTestId('quick-reactions-state')).toHaveText('Liste du groupe')
  await expect.poll(async () => {
    const { snapshot } = await (await api(request, tom.token).get('/sync?since=0')).json()
    return snapshot.conversations.find((c: { id: string }) => c.id === conversation).quick_reactions
  }).toEqual(['👍', '❤️', '😂', '😮', '🙏'])
  await panel.getByRole('button', { name: '‹ Réactions rapides' }).click()
  await panel.getByTestId('info-quick-mine').click()
  await expect(panel.getByTestId('quick-reactions-state')).toHaveText('Aucune liste à moi ici · la liste du groupe s’applique')
  await panel.getByRole('button', { name: 'Retirer 🙏' }).click()
  await expect(panel.getByTestId('quick-reactions-state')).toHaveText('Ma liste pour cette conversation')
  await expect(panel.getByTestId('quick-reactions-reset')).toHaveText('Revenir à la liste du groupe')
  await page.keyboard.press('Escape')
  await page.keyboard.press('Escape')
  await page.keyboard.press('Escape')
  await expect(panel).toHaveCount(0)
  await expect(page.getByTestId('messages').getByText(new RegExp(`${anneName} a rejoint la conversation`))).toBeVisible()
  await expect.poll(async () => (await (await page.request.get('/quick-reactions')).json()).conversations).toEqual([{ conversation_id: conversation, emojis: ['👍', '❤️', '😂', '😮'] }])
})

test('the summary (#70): from 10 unread, the pill holds the read; the panel says when the AI is off, then sums up', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const leaId = (await (await page.request.get('/auth/web/session')).json()).user.id
  const created = await page.request.post('/conversations', { headers: { 'X-Bije-Client': 'web' }, data: { kind: 'group', title: 'Rando', member_ids: [tom.id] } })
  const conversation = (await created.json()).conversation.id
  await readAll(page, conversation)
  const readSeq = await leaReadSeq(page, conversation, leaId)
  for (let i = 0; i < 12; i++) {
    await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: `Étape ${i + 1}`, media_id: null, reply_to_id: null })
  }
  await page.goto(`/c/${conversation}`)
  const pill = page.getByTestId('summary-pill')
  await expect(pill).toHaveText('Résumer ce que j’ai raté')
  const messages = page.getByTestId('messages')
  await messages.evaluate((el) => (el.scrollTop = el.scrollHeight))
  await page.waitForTimeout(500)
  expect(await leaReadSeq(page, conversation, leaId)).toBe(readSeq)

  // The local server has no AI (AI_PROVIDER=none): the panel says so and offers to try again.
  await pill.click()
  const panel = page.getByTestId('summary')
  await expect(panel).toContainText('L’IA est hors ligne')
  await expect(panel).toContainText('La messagerie fonctionne, réessaie le résumé plus tard.')

  // An answer like the contract's example.
  await page.route('**/ai/summary', (route) => route.fulfill({ json: { summary: '**Sortie de samedi** : Tom propose 10 h.', from_seq: 1, to_seq: 12, model: 'fake', unread_count: 12 } }))
  await panel.getByRole('button', { name: 'Réessayer' }).click()
  await expect(panel).toContainText('12 messages non lus')
  await expect(panel.getByText('Sortie de samedi')).toHaveClass(/\bb\b/)
  await expect(panel).toContainText('Visible uniquement par toi.')
  expect(await leaReadSeq(page, conversation, leaId)).toBe(readSeq)

  // Closing releases the hold: the newest message on screen is read, and the pill is gone for this visit.
  await panel.getByRole('button', { name: 'Fermer' }).click()
  await expect(pill).toHaveCount(0)
  await expect.poll(() => leaReadSeq(page, conversation, leaId)).toBe(readSeq + 12)
})

test('the crown, the group’s leaderboard and « Mes stats » (#70)', async ({ page, request }) => {
  const tomName = `Tom${uid()}`
  const tom = await registerApp(request, tomName)
  await registerWeb(page, `Léa${uid()}`)
  const created = await page.request.post('/conversations', { headers: { 'X-Bije-Client': 'web' }, data: { kind: 'group', title: 'Podium', member_ids: [tom.id] } })
  const conversation = (await created.json()).conversation.id
  const say = async (body: string) => (await (await api(request, tom.token).post(`/conversations/${conversation}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body, media_id: null, reply_to_id: null })).json()).id as string
  const first = await say('Qui vient samedi ?')
  const second = await say('Je ramène le gâteau')
  for (const [id, emoji] of [[first, '👍'], [second, '😂']]) {
    const resp = await page.request.put(`/messages/${id}/reactions/${encodeURIComponent(emoji)}`, { headers: { 'X-Bije-Client': 'web' } })
    expect(resp.ok()).toBe(true)
  }
  await page.goto(`/c/${conversation}`)

  // Tom has the most reactions: the crown sits on his avatar.
  await expect(page.getByTestId('messages').getByRole('img', { name: 'Roi de la conversation' })).toBeVisible()
  await page.getByTitle('Infos du groupe').click()
  await page.getByTestId('info.action.leaderboard').click()
  const board = page.getByTestId('leaderboard')
  await expect(board).toContainText('Classement : depuis le début')
  await expect(board.locator('li').first()).toContainText(tomName)
  await expect(board.locator('li').first().locator('.score')).toHaveText('2')
  await expect(board.locator('li').first().getByRole('img', { name: 'Roi de la conversation' })).toBeVisible()
  await page.keyboard.press('Escape')
  await page.keyboard.press('Escape')

  await page.getByTitle('Profil').click()
  await page.getByRole('menuitem', { name: 'Réglages' }).click()
  await page.getByTestId('settings-my-stats').click()
  const stats = page.getByTestId('my-stats')
  await expect(stats.getByRole('radio', { name: '7 jours' })).toHaveAttribute('aria-checked', 'true')
  const given = stats.locator('.count').nth(1)
  await expect(given.locator('.count-value')).toHaveText('2')
  await expect(given).toContainText('+2 vs période précédente')
  await expect(stats).toContainText('Tes coups de cœur')
  await expect(stats.locator('.people').first()).toContainText(tomName)
  await stats.getByRole('radio', { name: 'Depuis le début' }).click()
  await expect(given.locator('.count-value')).toHaveText('2')
  await expect(stats).not.toContainText('période précédente')
  await stats.getByRole('button', { name: '‹ Réglages' }).click()
  await expect(page.getByTestId('settings-my-stats')).toBeVisible()
})

test('public groups: the button beside the pencil, its dot for a new group, how alive each group is', async ({ page, request }) => {
  const tom = await registerApp(request, `Tom${uid()}`)
  await registerWeb(page, `Léa${uid()}`)
  const button = page.getByTestId('public-groups-button')
  const dot = page.getByTestId('public-groups-dot')
  const panel = page.getByRole('dialog', { name: 'Groupes publics' })

  // A first visit: the groups already there are not new any more.
  const seen = page.waitForResponse((r) => r.url().endsWith('/conversations/public/seen') && r.request().method() === 'PUT')
  await button.click()
  expect((await seen).status()).toBe(204)
  await expect(dot).toBeHidden()
  await panel.getByRole('button', { name: 'Fermer' }).click()

  // Tom makes a public group and writes in it: the dot comes without a reload.
  const title = `Voisins${uid()}`
  const created = await api(request, tom.token).post('/conversations', { kind: 'group', title, member_ids: [], visibility: 'public' })
  const id = (await created.json()).conversation.id
  await api(request, tom.token).post(`/conversations/${id}/messages`, { client_id: crypto.randomUUID(), kind: 'text', body: 'Apéro vendredi ?', media_id: null, reply_to_id: null })
  await expect(dot).toBeVisible()
  await expect(button).toHaveAttribute('aria-label', 'Groupes publics, nouveaux groupes')

  // The list: the new group first, with its activity; the dot goes at once.
  await button.click()
  const row = panel.getByTestId('public-group').filter({ hasText: title })
  await expect(row.getByTestId('public-group-new')).toHaveText('Nouveau')
  await expect(panel.getByTestId('public-group').first()).toContainText(title)
  await expect(row.getByTestId('public-group-details')).toHaveText("1 membre · dernier message aujourd'hui")
  await expect(row.getByTestId('public-group-activity')).toHaveText(/^≈ \d+ messages? par mois$/)
  await expect(row.getByTestId('public-group-chart')).toBeVisible()
  await expect(dot).toBeHidden()
  await panel.getByRole('button', { name: 'Fermer' }).click()

  // The visit was recorded: the next time, the group is not new.
  await button.click()
  await expect(row.getByTestId('public-group-details')).toBeVisible()
  await expect(row.getByTestId('public-group-new')).toHaveCount(0)
  await expect(dot).toBeHidden()
})
