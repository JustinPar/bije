import { mkdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, test, type APIRequestContext, type Browser, type Page } from '@playwright/test'
import { BASE, invite } from './env'

// Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md) on the web, against the local server. With
// BIJE_SHOT_DIR set, every screen is photographed in light and dark mode.

const SHOTS = process.env.BIJE_SHOT_DIR

/** `tall`: a long page (a Bijou's), photographed whole in a taller window. */
async function shot(page: Page, name: string, tall = false) {
  if (!SHOTS) return
  mkdirSync(SHOTS, { recursive: true })
  const size = page.viewportSize()
  if (tall && size) await page.setViewportSize({ width: size.width, height: 1240 })
  for (const scheme of ['light', 'dark'] as const) {
    await page.emulateMedia({ colorScheme: scheme })
    await page.waitForTimeout(150)
    await page.screenshot({ path: join(SHOTS, `${name}-${scheme}.png`) })
  }
  await page.emulateMedia({ colorScheme: 'light' })
  if (tall && size) await page.setViewportSize(size)
}

let n = 0
const uid = () => `${Date.now().toString(36)}${n++}`

async function registerApp(request: APIRequestContext, name: string) {
  const code = invite().split('/').pop()
  const resp = await request.post(`${BASE}/auth/register`, { data: { invite_code: code, display_name: name, password: 'correct horse', device_name: 'test', accepted_terms: true } })
  expect(resp.status()).toBe(201)
  const body = await resp.json()
  return { token: body.token as string, id: body.user.id as string }
}

async function registerWeb(page: Page, name: string): Promise<string> {
  await page.goto(new URL(invite()).pathname)
  await page.getByLabel('Ton nom').fill(name)
  await page.getByLabel('Mot de passe').fill('correct horse')
  await page.getByTestId('register-terms').check()
  await page.getByRole('button', { name: 'Créer mon compte' }).click()
  await expect(page.getByLabel('Rechercher une conversation')).toBeVisible()
  return (await (await page.request.get('/auth/web/session')).json()).user.id
}

async function webPage(browser: Browser): Promise<Page> {
  const context = await browser.newContext({ locale: 'fr-FR', timezoneId: 'Europe/Paris' })
  await context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: BASE })
  return context.newPage()
}

const web = (page: Page) => ({
  post: (path: string, data?: unknown) => page.request.post(path, { headers: { 'X-Bije-Client': 'web' }, data }),
})

/** Four days from now at 21 h, in the page's zone: a datetime-local value. */
function inFourDays(page: Page): Promise<string> {
  return page.evaluate(() => {
    const d = new Date(Date.now() + 4 * 86_400_000)
    d.setHours(21, 0, 0, 0)
    const pad = (x: number) => String(x).padStart(2, '0')
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`
  })
}

test('a guest answers from the Bijoux tab, adds it to a calendar and finds the Agenda Bije', async ({ browser, request }) => {
  const page = await webPage(browser)
  const tony = await registerApp(request, `Tony${uid()}`)
  const leaId = await registerWeb(page, `Léa${uid()}`)
  const headers = { Authorization: `Bearer ${tony.token}` }
  const group = (await (await request.post(`${BASE}/conversations`, { headers, data: { kind: 'group', title: 'Famille', member_ids: [leaId] } })).json()).conversation.id
  const start = new Date(Date.now() + 4 * 86_400_000)
  start.setUTCHours(19, 0, 0, 0)
  const created = await request.post(`${BASE}/bijoux`, {
    headers,
    data: {
      client_id: crypto.randomUUID(), title: 'Les 30 ans de Rob', description: 'Apportez un gâteau.', location: 'Le Perchoir, Paris 11e',
      starts_at: start.toISOString(), ends_at: new Date(start.getTime() + 5 * 3_600_000).toISOString(), origin_conversation_id: group,
      invite_user_ids: [], invite_origin_members: true,
    },
  })
  expect(created.status()).toBe(201)
  const bijou = await created.json()

  // The invitation reaches the column of icons without a reload.
  await expect(page.getByTestId('rail-bijoux-badge')).toHaveText('1')
  await page.getByTestId('rail-bijoux').click()
  await expect(page).toHaveURL(/\/b$/)
  const row = page.getByTestId('bijou-row').filter({ hasText: 'Les 30 ans de Rob' })
  await expect(row).toContainText('À répondre')
  await shot(page, 'list')
  await row.click()
  await expect(page).toHaveURL(new RegExp(`/b/${bijou.id}$`))
  await expect(page.getByTestId('bijou-title')).toHaveText('Les 30 ans de Rob')
  await expect(page.getByTestId('bijou-discussion')).toBeDisabled()
  await expect(page.getByText('Réponds pour rejoindre la discussion')).toBeVisible()
  await shot(page, 'guest-detail', true)

  // « Participer »: the answer, and no Agenda Bije offer (#253).
  await page.getByTestId('bijou-response').click()
  await expect(page.getByTestId('bijou-response')).toHaveText('✓ Je participe ▾')
  await expect(page.getByTestId('calendar-feed-google')).toHaveCount(0)
  await expect(page.getByTestId('rail-bijoux-badge')).toHaveCount(0)
  await expect(page.getByTestId('bijou-discussion')).toBeEnabled()
  await page.getByTestId('bijou-response').click()
  await page.getByTestId('bijou-choice-maybe').click()
  await expect(page.getByTestId('bijou-response')).toHaveText('Peut-être ▾')
  await page.getByTestId('bijou-response').click()
  await page.getByTestId('bijou-choice-going').click()
  await expect(page.getByTestId('bijou-response')).toHaveText('✓ Je participe ▾')

  // 📅: Google Agenda's form, or the .ics file.
  await page.getByLabel('Ajouter à mon agenda').click()
  await expect(page.getByTestId('bijou-calendar-google')).toHaveAttribute('href', /calendar\/render\?action=TEMPLATE&text=%F0%9F%92%8E%20Les%2030%20ans%20de%20Rob/)
  const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId('bijou-calendar-ics').click()])
  expect(download.suggestedFilename()).toBe('bijou.ics')
  const text = readFileSync((await download.path())!, 'utf8')
  expect(text).toContain('BEGIN:VEVENT')
  expect(text).toContain(`UID:${bijou.id}@`)

  // Réglages › « Agenda Bije ».
  await page.getByTestId('rail-settings').click()
  const feed = page.getByTestId('calendar-feed')
  await expect(feed.getByRole('heading', { name: 'Agenda Bije' })).toBeVisible()
  await expect(feed.getByTestId('calendar-feed-google')).toHaveAttribute('href', /^https:\/\/calendar\.google\.com\/calendar\/r\?cid=webcal%3A%2F%2F/)
  await feed.getByTestId('calendar-feed-copy').click()
  await expect(feed.getByTestId('calendar-feed-copy')).toHaveText('✓ Lien copié')
  expect(await page.evaluate(() => navigator.clipboard.readText())).toMatch(/\/agenda\/[0-9a-f]{64}\.ics$/)
  await feed.scrollIntoViewIfNeeded()
  await shot(page, 'settings-agenda')
  await page.getByRole('button', { name: 'Fermer' }).click()

  // The tab's « + »: a Bijou from nowhere, its page opens.
  await page.getByTestId('rail-bijoux').click()
  await page.getByTestId('new-bijou-button').click()
  const form = page.getByTestId('bijou-composer')
  await expect(form.getByTestId('bijou-invite-all')).toHaveCount(0)
  await form.getByTestId('bijou-title-field').fill('Pique-nique')
  await form.getByTestId('bijou-start-field').fill(await inFourDays(page))
  await form.getByTestId('bijou-submit').click()
  await expect(page.getByTestId('bijou-title')).toHaveText('Pique-nique')
  await expect(page.getByTestId('bijou-row').filter({ hasText: 'Pique-nique' })).toContainText("✓ J'y vais")
  await page.context().close()
})

test('a Bijou made from a conversation: the form, the card, an answer from the card, a share and its discussion', async ({ browser }) => {
  const lea = await webPage(browser)
  const tom = await webPage(browser)
  const leaName = `Léa${uid()}`
  const tomName = `Tom${uid()}`
  await registerWeb(lea, leaName)
  const tomId = await registerWeb(tom, tomName)
  const famille = (await (await web(lea).post('/conversations', { kind: 'group', title: 'Famille', member_ids: [tomId] })).json()).conversation.id
  const copains = (await (await web(lea).post('/conversations', { kind: 'group', title: 'Copains', member_ids: [tomId] })).json()).conversation.id

  // « + » › « Bijou »: a name first.
  await lea.goto(`/c/${famille}`)
  await lea.getByLabel('Joindre une photo, une vidéo ou un fichier').click()
  await lea.getByRole('menuitem', { name: 'Bijou' }).click()
  const form = lea.getByTestId('bijou-composer')
  await expect(form).toBeVisible()
  await form.getByTestId('bijou-submit').click()
  await expect(form.getByText('Donne un nom au Bijou.')).toBeVisible()
  await form.getByTestId('bijou-title-field').fill('Les 30 ans de Rob')
  await form.getByTestId('bijou-start-field').fill(await inFourDays(lea))
  await form.getByTestId('bijou-location-field').fill('Le Perchoir, Paris 11e')
  await form.getByTestId('bijou-description-field').fill('Rob passe la trentaine : chemise hawaïenne de rigueur.')
  await expect(form.getByTestId('bijou-invite-all')).toBeChecked()
  await expect(form.getByText('Inviter tous les membres de Famille')).toBeVisible()
  await shot(lea, 'form', true)
  await form.getByTestId('bijou-submit').click()
  await expect(form).toHaveCount(0)

  // The card, for me and for Tom (who is invited: his card fills in from the Bijou).
  const myCard = lea.getByTestId('bijou-card').filter({ hasText: '💎 Tu as créé un Bijou' })
  await expect(myCard).toBeVisible()
  await tom.goto(`/c/${famille}`)
  const tomCard = tom.getByTestId('bijou-card').filter({ hasText: `💎 ${leaName} a créé un Bijou` })
  await expect(tomCard).toBeVisible()
  await expect(tomCard).toContainText('Le Perchoir')
  await expect(tomCard.getByTestId('bijou-response')).toHaveText('Participer')
  await shot(tom, 'card')
  await tomCard.getByTestId('bijou-response').click()
  await expect(tomCard.getByTestId('bijou-response')).toHaveText('✓ Je participe ▾')
  // The card follows the Bijou live, also for Léa.
  await expect(myCard).toContainText(`${leaName} et ${tomName} participent`)

  // The organizer's page, then « ↗ Partager » in another conversation.
  await myCard.getByTestId('bijou-card-open').click()
  await expect(lea).toHaveURL(/\/b\/[0-9a-f-]{36}$/)
  const bijouId = lea.url().split('/').pop()!
  await expect(lea.getByText('Réglages du Bijou')).toBeVisible()
  await expect(lea.getByTestId('bijou-organizer-callout')).toBeVisible()
  await expect(lea.getByTestId('bijou-edit')).toBeVisible()
  await shot(lea, 'organizer-detail', true)
  await lea.getByTestId('bijou-edit').click()
  const editForm = lea.getByTestId('bijou-composer')
  await expect(editForm.getByTestId('bijou-organizers')).toBeVisible()
  await editForm.locator('.body').evaluate((el) => { el.scrollTop = el.scrollHeight })
  await shot(lea, 'edit-bottom')
  await editForm.getByRole('button', { name: 'Fermer' }).click()
  await expect(editForm).toHaveCount(0)
  await lea.getByTestId('bijou-share').click()
  const share = lea.getByTestId('bijou-share-dialog')
  await share.getByTestId('share-conversation').filter({ hasText: 'Copains' }).click()
  await expect(share.getByTestId('share-invite-all')).toBeChecked()
  await expect(share.getByText('Inviter tous les membres de Copains')).toBeVisible()
  await shot(lea, 'share')
  await share.getByTestId('share-send').click()
  await expect(share).toHaveCount(0)
  await expect(lea.getByText('Bijou partagé dans Copains.')).toBeVisible()
  await tom.goto(`/c/${copains}`)
  await expect(tom.getByTestId('bijou-card').filter({ hasText: `💎 Bijou partagé par ${leaName}` })).toBeVisible()

  // Its discussion: a calendar before its name, its title opens the Bijou.
  await lea.getByTestId('bijou-discussion').click()
  await expect(lea).toHaveURL(/\/c\/[0-9a-f-]{36}$/)
  const discussionRow = lea.getByTestId('conversation-row').filter({ hasText: 'Les 30 ans de Rob' })
  await expect(discussionRow.getByTestId('kind-bijou')).toBeAttached()
  await lea.getByTestId('conversation-header').click()
  await expect(lea).toHaveURL(new RegExp(`/b/${bijouId}$`))

  // « Qui est chaud ? »: the server needs an AI to find one, so this one is the server's example, for the bar alone.
  await lea.route('**/bijoux/suggestions', (route) => route.fulfill({
    json: { suggestions: [{ id: 'f0000000-0000-4000-8000-000000000001', conversation_id: famille, source_message_id: 'a0000000-0000-4000-8000-000000000004',
      title: 'Bière au Baron', starts_at: null, location: null, yes_user_ids: [tomId], created_at: new Date().toISOString() }] },
  }))
  await lea.goto(`/c/${famille}`)
  const bar = lea.getByTestId('bijou-suggestion')
  await expect(bar).toContainText('Créer un Bijou ?')
  await expect(bar).toContainText(`Bière au Baron · ${tomName} est chaud`)
  await shot(lea, 'suggestion')
  await bar.getByTestId('bijou-suggestion-create').click()
  await expect(lea.getByTestId('bijou-title-field')).toHaveValue('Bière au Baron')
  await expect(lea.getByTestId('bijou-invite-all')).not.toBeChecked()
  await lea.context().close()
  await tom.context().close()
})

test('an organizer uninvites: at once without an answer, confirmed for someone who goes (#271)', async ({ browser, request }) => {
  const page = await webPage(browser)
  const tonyId = await registerWeb(page, `Tony${uid()}`)
  const gabou = await registerApp(request, `Gabou${uid()}`)
  const rob = await registerApp(request, `Rob${uid()}`)
  const start = new Date(Date.now() + 4 * 86_400_000)
  start.setUTCHours(19, 0, 0, 0)
  const created = await web(page).post('/bijoux', {
    client_id: crypto.randomUUID(), title: 'Apéro', starts_at: start.toISOString(),
    invite_user_ids: [gabou.id, rob.id], invite_origin_members: false,
  })
  expect(created.status()).toBe(201)
  const bijou = await created.json()
  const gabouHeaders = { Authorization: `Bearer ${gabou.token}` }
  expect((await request.put(`${BASE}/bijoux/${bijou.id}/response`, { headers: gabouHeaders, data: { status: 'going' } })).status()).toBe(200)

  await page.goto(`/b/${bijou.id}`)
  await page.getByTestId('bijou-counts').click()
  const people = page.getByTestId('bijou-people')
  const person = (name: string) => people.getByTestId('bijou-person').filter({ hasText: name })
  await expect(person('Rob')).toBeVisible()
  await expect(person('Tony').getByTestId('bijou-uninvite')).toHaveCount(0)

  // No answer: the hover button, at once.
  await person('Rob').hover()
  await shot(page, 'uninvite-hover')
  const [resp] = await Promise.all([
    page.waitForResponse((r) => r.request().method() === 'DELETE' && r.url().includes('/invitations/')),
    person('Rob').getByTestId('bijou-uninvite').click(),
  ])
  expect(resp.status()).toBe(200)
  await expect(page.getByRole('alertdialog')).toHaveCount(0)
  await expect(person('Rob')).toHaveCount(0)

  // « Je participe »: right click, then the question.
  await person('Gabou').click({ button: 'right' })
  await page.getByTestId('bijou-uninvite-menu').click()
  await expect(page.getByRole('alertdialog')).toContainText('sera prévenu.')
  await shot(page, 'uninvite-confirm')
  await page.getByTestId('bijou-uninvite-confirm').click()
  await expect(person('Gabou')).toHaveCount(0)
  await shot(page, 'uninvite-after')

  // A private Bijou: hidden from them now.
  expect((await request.get(`${BASE}/bijoux/${bijou.id}`, { headers: gabouHeaders })).status()).toBe(404)
  expect((await request.get(`${BASE}/bijoux/${bijou.id}`, { headers: { Authorization: `Bearer ${rob.token}` } })).status()).toBe(404)
  expect(tonyId).toBe(bijou.owner_id)
  await page.context().close()
})
