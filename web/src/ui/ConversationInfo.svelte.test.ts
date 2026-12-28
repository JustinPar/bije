// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { readFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import ConversationInfo from './ConversationInfo.svelte'
import type { Session } from '../lib/session.svelte'
import type { Bijou, Conversation, Member, ServerInfo, User } from '../lib/api/types'
import { ApiError } from '../lib/api/client'
import { emptyData } from '../lib/sync/data'
import { router } from './router.svelte'

// « Bijoux » in a conversation's infos (docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md): up to 3 rows
// of the tab, « Voir les N Bijoux » for the rest, hidden when there is nothing to show.

const ME: User = { id: 'me', display_name: 'Moi', avatar_media_id: null, kind: 'human' }
const LEA: User = { id: 'lea', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const fixture: { bijoux: Bijou[] } = JSON.parse(readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../../../contract/fixtures/conversation_bijoux.json'), 'utf8'))
const bijou = (i: number): Bijou => ({ ...fixture.bijoux[0], id: `b0000000-0000-4000-8000-00000000000${i}`, title: `Bijou ${i}` })
const member = (userId: string): Member =>
  ({ conversation_id: 'c', user_id: userId, role: 'member', joined_at: '2026-11-01T10:00:00Z', last_read_seq: 0, muted_until: null })

/** `answers`: what `GET /conversations/c/bijoux` gives, call after call (an Error is thrown). */
function setup(answers: (Bijou[] | Error)[]) {
  const data = $state(emptyData())
  data.users = { me: ME, lea: LEA }
  const conversation: Conversation = { id: 'c', kind: 'direct', title: null, avatar_media_id: null, last_seq: 0, created_at: '2026-11-01T10:00:00Z' }
  data.conversations = { c: conversation }
  data.members = { c: { me: member('me'), lea: member('lea') } }
  const bijouRevision = $state<Record<string, number>>({})
  let calls = 0
  const conversationBijoux = vi.fn(async (id: string) => {
    expect(id).toBe('c')
    const answer = answers[Math.min(calls++, answers.length - 1)]
    if (answer instanceof Error) throw answer
    return answer
  })
  const setBlocked = vi.fn(async () => {})
  const base = { me: ME, data, blocked: new Set(), writeRefused: {}, setBlocked, settings: null, perConversationSettings: false, quick: null, bijouRevision, conversationBijoux, leaderboard: async () => null }
  const session = new Proxy(base, { get: (target, key) => (key in target ? target[key as keyof typeof target] : () => undefined) }) as unknown as Session
  const onClose = vi.fn()
  render(ConversationInfo, { props: { session, conversationId: 'c', onClose } })
  return { conversationBijoux, bijouRevision, onClose, setBlocked }
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

describe('« Bijoux » in the infos', () => {
  it('3 rows at most, « Voir les N Bijoux » opens them all; a row opens the Bijou', async () => {
    const all = [1, 2, 3, 4, 5].map(bijou)
    const { onClose } = setup([all])
    const section = await screen.findByTestId('info-bijoux')
    expect(section.querySelector('h3')!.textContent).toBe('Bijoux')
    expect([...section.querySelectorAll('[data-testid="bijou-row"] .name')].map((n) => n.textContent)).toEqual(['Bijou 1', 'Bijou 2', 'Bijou 3'])
    expect(section.querySelector('[data-testid="bijou-row"]')!.textContent).toContain("✓ J'y vais")
    // Right after « Médias, liens et fichiers ».
    expect(screen.getByTestId('info-shared').closest('section')!.nextElementSibling).toBe(section)

    await fireEvent.click(screen.getByRole('button', { name: /Voir les 5 Bijoux/ }))
    const page = screen.getByTestId('info-bijoux-page')
    expect(page.querySelectorAll('[data-testid="bijou-row"]')).toHaveLength(5)

    const go = vi.spyOn(router, 'go').mockImplementation(() => {})
    await fireEvent.click(page.querySelectorAll('[data-testid="bijou-row"]')[3])
    expect(onClose).toHaveBeenCalled()
    expect(go).toHaveBeenCalledWith(`/b/${all[3].id}`)
  })

  it('no « Voir les N Bijoux » up to 3', async () => {
    setup([[bijou(1), bijou(2), bijou(3)]])
    await screen.findByTestId('info-bijoux')
    expect(screen.getAllByTestId('bijou-row')).toHaveLength(3)
    expect(screen.queryByTestId('info-bijoux-all')).toBeNull()
  })

  it('hidden when empty, on an error and on a 404 (an older server)', async () => {
    for (const answer of [[], new ApiError(0, 'offline', 'offline'), new ApiError(404, 'not_found', 'no route')]) {
      const { conversationBijoux } = setup([answer])
      await waitFor(() => expect(conversationBijoux).toHaveBeenCalled())
      await new Promise((resolve) => setTimeout(resolve, 0))
      expect(screen.queryByTestId('info-bijoux')).toBeNull()
      cleanup()
    }
  })

  it('reloads on a bijou.changed of a Bijou shown, not of another one', async () => {
    const { conversationBijoux, bijouRevision } = setup([[bijou(1)], [{ ...bijou(1), title: 'Pique-nique' }]])
    await screen.findByTestId('info-bijoux')
    expect(conversationBijoux).toHaveBeenCalledTimes(1)
    bijouRevision.other = 1
    await new Promise((resolve) => setTimeout(resolve, 0))
    expect(conversationBijoux).toHaveBeenCalledTimes(1)
    bijouRevision[bijou(1).id] = 1
    await waitFor(() => expect(screen.getByTestId('bijou-row').textContent).toContain('Pique-nique'))
    expect(conversationBijoux).toHaveBeenCalledTimes(2)
  })
})

describe('« Bloquer Léa » in the infos (#3)', () => {
  it('asks « Bloquer Léa ? » first, then blocks; Escape cancels without closing the infos', async () => {
    const { setBlocked, onClose } = setup([[]])
    await fireEvent.click(screen.getByTestId('info-block'))
    expect(screen.getByTestId('block-confirm').textContent).toContain('Bloquer Léa ?')
    await fireEvent.keyDown(screen.getByTestId('block-confirm'), { key: 'Escape' })
    expect(screen.queryByTestId('block-confirm')).toBeNull()
    expect(onClose).not.toHaveBeenCalled()
    expect(setBlocked).not.toHaveBeenCalled()
    await fireEvent.click(screen.getByTestId('info-block'))
    await fireEvent.click(screen.getByTestId('block-confirm-ok'))
    expect(setBlocked).toHaveBeenCalledWith('lea', true)
  })
})

describe('the outside AI service in the infos', () => {
  const INFO: ServerInfo = { name: 'A', short_name: 'A', color: null, icon_url: null, updated_at: '2026-12-28T10:00:00Z', ai_service: { id: 'mistral', name: 'Mistral' } }

  function open(kind: Conversation['kind'], role: Member['role'], allowed: string | null = null, info: ServerInfo = INFO) {
    const data = $state(emptyData())
    data.users = { me: ME, lea: LEA }
    data.conversations = { c: { id: 'c', kind, title: 'Famille', avatar_media_id: null, last_seq: 0, created_at: '2026-11-01T10:00:00Z', ai_cloud_provider: allowed } }
    data.members = { c: { me: { ...member('me'), role }, lea: member('lea') } }
    const setCloudAi = vi.fn(async (_: string, service: string | null) => { data.conversations.c.ai_cloud_provider = service })
    const base = { me: ME, data, serverInfo: info, setCloudAi, blocked: new Set(), writeRefused: {}, settings: null, perConversationSettings: false, quick: null, bijouRevision: {},
      conversationBijoux: async () => [], leaderboard: async () => null }
    const session = new Proxy(base, { get: (target, key) => (key in target ? target[key as keyof typeof target] : () => undefined) }) as unknown as Session
    render(ConversationInfo, { props: { session, conversationId: 'c', onClose: vi.fn() } })
    return { setCloudAi }
  }
  const box = () => screen.getByTestId('cloud-ai-toggle') as HTMLInputElement

  it('an admin allows it once told what it means, and withdraws at once', async () => {
    const { setCloudAi } = open('group', 'admin')
    expect(box().checked).toBe(false)
    await fireEvent.click(box())
    expect(setCloudAi).not.toHaveBeenCalled()
    expect(screen.getByRole('alertdialog').textContent).toContain('Autoriser l’IA avec Mistral ?')
    expect(screen.getByRole('alertdialog').textContent).toContain('y compris les anciens')
    await fireEvent.click(screen.getByRole('button', { name: 'Autoriser' }))
    expect(setCloudAi).toHaveBeenCalledWith('c', 'mistral')
    await waitFor(() => expect(box().checked).toBe(true))
    await fireEvent.click(box())
    expect(setCloudAi).toHaveBeenLastCalledWith('c', null)
  })

  it('« Annuler » changes nothing', async () => {
    const { setCloudAi } = open('group', 'admin')
    await fireEvent.click(box())
    await fireEvent.click(screen.getByRole('button', { name: 'Annuler' }))
    expect(setCloudAi).not.toHaveBeenCalled()
    expect(box().checked).toBe(false)
  })

  it('a member reads the state; a consent given to another service does not count', () => {
    open('group', 'member', 'openai')
    expect(screen.queryByTestId('cloud-ai-toggle')).toBeNull()
    expect(screen.getByTestId('info-cloud-ai').textContent).toContain('Non autorisée')
  })

  it('a direct conversation says it is never read, without a switch', () => {
    open('direct', 'member')
    expect(screen.queryByTestId('cloud-ai-toggle')).toBeNull()
    expect(screen.getByTestId('cloud-ai-hint').textContent).toContain('jamais les discussions à deux')
  })

  it('nothing when the AI runs at home', () => {
    open('group', 'admin', null, { ...INFO, ai_service: null })
    expect(screen.queryByTestId('info-cloud-ai')).toBeNull()
  })
})
