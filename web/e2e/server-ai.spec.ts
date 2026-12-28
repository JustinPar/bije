import { createServer, type Server } from 'node:http'
import { execFileSync } from 'node:child_process'
import type { AddressInfo } from 'node:net'
import { expect, test, type Page } from '@playwright/test'
import { invite, SERVER, serverEnv } from './env'

// « L'IA du serveur » (docs/superpowers/specs/2026-12-28-ai-providers-design.md), from the key to @ia's answer: the real
// server, the real AI process (ai/dist), a provider played here. Ollama's cloud models are an outside service, even
// through a local Ollama: that is what a group must allow.

const IA = '00000000-0000-4000-8000-000000000001'
const KEY = 'sk-e2e-secret'
let provider: Server
let url: string
/** What the provider answers next: a reply, or an HTTP error. */
let answer: { status: number; text: string } = { status: 200, text: 'ok' }
let asked: { authorization?: string; body: string }[] = []

test.beforeAll(async () => {
  provider = createServer((req, res) => {
    let body = ''
    req.on('data', (chunk) => (body += chunk))
    req.on('end', () => {
      asked.push({ authorization: req.headers.authorization, body })
      res.writeHead(answer.status, { 'content-type': 'application/json' })
      res.end(JSON.stringify(answer.status === 200
        ? { model: 'fake:cloud', created_at: '2026-12-28T10:00:00Z', message: { role: 'assistant', content: answer.text }, done: true, done_reason: 'stop', prompt_eval_count: 5, eval_count: 2 }
        : { error: answer.text }))
    })
  })
  await new Promise<void>((resolve) => provider.listen(0, '127.0.0.1', resolve))
  url = `http://127.0.0.1:${(provider.address() as AddressInfo).port}`
})
test.afterAll(() => { provider.close() })

async function registerAdmin(page: Page, name: string) {
  await page.goto(new URL(invite()).pathname)
  await page.getByLabel('Ton nom').fill(name)
  await page.getByLabel('Mot de passe').fill('correct horse')
  await page.getByTestId('register-terms').check()
  await page.getByRole('button', { name: 'Créer mon compte' }).click()
  await expect(page.getByLabel('Rechercher une conversation')).toBeVisible()
  execFileSync(SERVER, ['admin', name, 'on'], { env: serverEnv })
  await page.reload()
}

test('the administrator pastes a key, a group allows the service, @ia answers', async ({ page }) => {
  await registerAdmin(page, `Admin${Date.now().toString(36)}`)
  const post = (path: string, data: unknown) => page.request.post(path, { headers: { 'X-Bije-Client': 'web' }, data })
  const group = (await (await post('/conversations', { kind: 'group', title: 'Voyage', member_ids: [IA] })).json()).conversation.id
  try {
    await page.getByRole('button', { name: 'Réglages' }).click()
    const section = page.getByTestId('server-ai')
    await section.getByTestId('server-ai-provider').selectOption('ollama')
    await section.getByTestId('server-ai-url').fill(url)
    await section.getByTestId('server-ai-model').fill('fake:cloud')
    await section.getByTestId('server-ai-key').fill(KEY)

    // Out of credit: said, and nothing saved.
    answer = { status: 402, text: 'you have run out of credits' }
    await section.getByTestId('server-ai-save').click()
    await expect(section.getByTestId('server-ai-result')).toContainText('Plus de crédit')
    await section.screenshot({ path: 'e2e/test-results/server-ai-refused.png' })

    answer = { status: 200, text: 'ok' }
    await section.getByTestId('server-ai-model').fill('fake2:cloud')
    await section.getByTestId('server-ai-save').click()
    await expect(section.getByTestId('server-ai-saved')).toBeVisible()
    await expect(section.getByTestId('server-ai-key')).toHaveValue('')
    await section.screenshot({ path: 'e2e/test-results/server-ai-saved.png' })
    expect(asked.at(-1)!.authorization).toBe(`Bearer ${KEY}`)
    expect(await (await page.request.get('/server/ai')).text()).not.toContain(KEY)

    // The group has not allowed it: @ia says so, and the provider hears nothing.
    asked = []
    await page.goto(`/c/${group}`)
    const say = async (text: string) => { await page.getByTestId('composer').fill(text); await page.getByTestId('composer').press('Enter') }
    await say('@ia on part où ?')
    await expect(page.getByTestId('messages')).toContainText('Un admin du groupe doit d\'abord l\'autoriser')
    expect(asked).toEqual([])

    await page.getByTitle('Infos du groupe').click()
    const panel = page.getByRole('dialog', { name: 'Infos du groupe' })
    await panel.getByTestId('cloud-ai-toggle').click()
    await expect(panel.getByRole('alertdialog')).toContainText('Ollama Cloud')
    await page.screenshot({ path: 'e2e/test-results/cloud-ai-question.png' })
    await panel.getByRole('button', { name: 'Autoriser' }).click()
    await expect(panel.getByTestId('cloud-ai-toggle')).toBeChecked()
    await page.screenshot({ path: 'e2e/test-results/cloud-ai-allowed.png' })
    await page.keyboard.press('Escape')
    await expect(page.getByTestId('messages')).toContainText('un service extérieur')

    answer = { status: 200, text: 'À Lisbonne !' }
    await say('@ia et maintenant ?')
    await expect(page.getByTestId('messages')).toContainText('À Lisbonne !')
    expect(asked[0].body).toContain('et maintenant')

    // The credit runs out later: @ia says it in the group, without the provider's words.
    answer = { status: 402, text: 'you have run out of credits' }
    await say('@ia encore ?')
    await expect(page.getByTestId('messages')).toContainText('crédit')
    await expect(page.getByTestId('messages')).not.toContainText('run out')
    await page.screenshot({ path: 'e2e/test-results/ia-quota.png' })
  } finally {
    // The other tests expect a server without AI.
    await page.request.delete('/server/ai', { headers: { 'X-Bije-Client': 'web' } })
  }
})
