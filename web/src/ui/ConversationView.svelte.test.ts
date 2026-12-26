// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import ConversationView from './ConversationView.svelte'
import type { Session } from '../lib/session.svelte'
import type { AskAnswer, Conversation, Member, Message, SearchPage, User } from '../lib/api/types'
import { ApiError } from '../lib/api/client'
import { emptyData } from '../lib/sync/data'
import { SavedMedia } from '../lib/store/savedMedia.svelte'
import { messageFocus } from './focus.svelte'
import { router } from './router.svelte'

// Search inside a conversation (#31): the magnifier, the results over the messages, the bar in place of the composer,
// and the walk back through the history to a result the browser does not hold yet.

const ME: User = { id: 'me', display_name: 'Moi', avatar_media_id: null, kind: 'human' }
const LEA: User = { id: 'lea', display_name: 'Léa', avatar_media_id: null, kind: 'human' }

const message = (seq: number, body = `message ${seq}`): Message => ({
  id: `m${seq}`, conversation_id: 'c', seq, author_id: seq % 2 ? 'lea' : 'me', kind: 'text', body, media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-11-01T10:00:00Z', edited_at: null, deleted_at: null,
})
const member = (userId: string): Member =>
  ({ conversation_id: 'c', user_id: userId, role: 'member', joined_at: '2026-11-01T10:00:00Z', last_read_seq: 50, muted_until: null })

/** Messages 41 to 50 held; the history below comes page by page. `answers`: the search's, call after call; `asks`, the AI's. */
function setup(answers: SearchPage[], asks: (AskAnswer | Error)[] = []) {
  const data = $state(emptyData())
  data.users = { me: ME, lea: LEA }
  const conversation: Conversation = { id: 'c', kind: 'group', title: 'Famille', avatar_media_id: null, last_seq: 50, created_at: '2026-11-01T10:00:00Z' }
  data.conversations = { c: conversation }
  data.members = { c: { me: member('me'), lea: member('lea') } }
  data.messages = { c: Array.from({ length: 10 }, (_, i) => message(41 + i)) }
  const older: [string, number | undefined][] = []
  const loadOlder = vi.fn(async (conversationId: string, limit?: number) => {
    older.push([conversationId, limit])
    const list = data.messages.c
    const oldest = list[0].seq
    const page = Array.from({ length: Math.min(limit ?? 50, oldest - 1) }, (_, i) => message(oldest - 1 - i)).reverse()
    list.unshift(...page)
    return list[0].seq > 1
  })
  const asked: [string, string | undefined, string | null][] = []
  const searchMessages = vi.fn(async (query: string, options: { conversationId?: string; before: string | null }) => {
    asked.push([query, options.conversationId, options.before])
    return answers[asked.length - 1] ?? { messages: [], next_before: null }
  })
  const questions: [string, string | null][] = []
  const askAi = vi.fn(async (question: string, conversationId: string | null) => {
    const answer = asks[questions.length] ?? new Error('offline')
    questions.push([question, conversationId])
    if (answer instanceof Error) throw answer
    return answer
  })
  const base = {
    blocked: new Set(), writeRefused: {},
    me: ME, data, outbox: [], online: {}, typing: {}, quick: null, settled: true, commands: [], refusedCommand: null,
    savedMedia: new SavedMedia('me'), showOthersStylesIn: () => true, loadOlder, searchMessages, markRead: vi.fn(async () => {}),
    askAi, askSupport: { search: true, ask: true },
  }
  // Anything else the screen may call does nothing.
  const session = new Proxy(base, { get: (target, key) => (key in target ? target[key as keyof typeof target] : () => undefined) }) as unknown as Session
  render(ConversationView, { props: { session, conversationId: 'c' } })
  return { asked, older, questions, data, searchMessages }
}

beforeEach(() => {
  localStorage.clear()
  Element.prototype.scrollIntoView = () => {}
})
afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

describe('search inside a conversation (#31)', () => {
  it('finds, goes from one result to the next (loading the history and the next page), and closes', async () => {
    const recent = message(48, 'On se retrouve à la gare ?')
    const old = { ...message(20, 'La gare de Lyon'), author_id: 'lea' }
    const oldest = message(6, 'Gare du Nord')
    const { asked, older } = setup([{ messages: [recent, old], next_before: 'm20' }, { messages: [oldest], next_before: null }])
    await fireEvent.click(screen.getByRole('button', { name: 'Rechercher dans la conversation' }))
    const field = screen.getByRole('searchbox', { name: 'Rechercher dans la conversation' })
    await waitFor(() => expect(document.activeElement).toBe(field))
    // The composer goes away while searching.
    expect(document.querySelector('.composer-area')!.hasAttribute('hidden')).toBe(true)

    await fireEvent.input(field, { target: { value: 'gare' } })
    const results = await screen.findAllByTestId('search-result')
    expect(asked).toEqual([['gare', 'c', null]])
    expect(results.map((r) => r.querySelector('.result-author')!.textContent)).toEqual(['Toi', 'Léa'])
    expect(results[0].querySelector('strong')!.textContent).toBe('gare')

    // A result held already: no history asked.
    await fireEvent.click(results[0])
    expect(screen.queryByTestId('search-results')).toBeNull()
    expect(screen.getByTestId('search-position').textContent).toBe('1 sur 2+')
    expect((screen.getByRole('button', { name: 'Plus récent' }) as HTMLButtonElement).disabled).toBe(true)
    expect(older).toEqual([])

    // ↑: seq 20 is older than what is held: a page of 100 (« Chargement du message… » meanwhile).
    await fireEvent.click(screen.getByRole('button', { name: 'Plus ancien' }))
    expect(screen.getByTestId('search-position').textContent).toBe('2 sur 2+')
    await waitFor(() => expect(screen.queryByTestId('jumping')).toBeNull())
    expect(older).toEqual([['c', 100]])
    expect(document.querySelector('[data-row="m20"]')).not.toBeNull()

    // ↑ on the last result loaded: the next page of results, then on.
    await fireEvent.click(screen.getByRole('button', { name: 'Plus ancien' }))
    await waitFor(() => expect(screen.getByTestId('search-position').textContent).toBe('3 sur 3'))
    expect(asked).toEqual([['gare', 'c', null], ['gare', 'c', 'm20']])
    expect((screen.getByRole('button', { name: 'Plus ancien' }) as HTMLButtonElement).disabled).toBe(true)
    // Held already since the last page: nothing more to load.
    expect(older).toHaveLength(1)
    expect(screen.queryByRole('alert')).toBeNull()

    // « Résultats » opens the list again; Escape closes the search.
    await fireEvent.click(screen.getByRole('button', { name: 'Résultats' }))
    expect(screen.getAllByTestId('search-result')).toHaveLength(3)
    await fireEvent.keyDown(window, { key: 'Escape' })
    expect(screen.queryByRole('searchbox')).toBeNull()
    expect(screen.queryByTestId('search-results')).toBeNull()
    expect(document.querySelector('.composer-area')!.hasAttribute('hidden')).toBe(false)
  })

  it('covers the Bijoux born here (spec 2026-11-20): listed, skipped by ↑/↓ and the count, opened in their discussion', async () => {
    const BIJOU = 'b0000000-0000-4000-8000-000000000009'
    const recent = message(48, 'On se retrouve à la gare ?')
    const inBijou = { ...message(3, 'Rendez-vous à la gare'), id: 'mb', conversation_id: BIJOU, author_id: 'lea' }
    const unknown = { ...message(2, 'La gare, encore'), id: 'mx', conversation_id: 'x' }
    const old = { ...message(45, 'Gare du Nord'), author_id: 'lea' }
    const { asked, data, searchMessages } = setup([{ messages: [recent, inBijou, unknown, old], next_before: null }])
    data.conversations[BIJOU] = { id: BIJOU, kind: 'group', title: 'Pique-nique', avatar_media_id: null, last_seq: 3, created_at: '2026-11-01T10:00:00Z' }
    const go = vi.spyOn(router, 'go').mockImplementation(() => {})
    await fireEvent.click(screen.getByRole('button', { name: 'Rechercher dans la conversation' }))
    await fireEvent.input(screen.getByRole('searchbox'), { target: { value: 'gare' } })
    const results = await screen.findAllByTestId('search-result')
    expect(searchMessages.mock.calls[0][1]).toMatchObject({ conversationId: 'c', includeBijoux: true })
    expect(asked).toEqual([['gare', 'c', null]])
    // The unknown discussion's result is left out.
    expect(results.map((r) => r.querySelector('.result-author')!.textContent)).toEqual(['Toi', '💎 Pique-nique · Léa', 'Léa'])

    // ↑ and ↓ skip the Bijou's result; the count leaves it out.
    await fireEvent.click(results[0])
    expect(screen.getByTestId('search-position').textContent).toBe('1 sur 2')
    await fireEvent.click(screen.getByRole('button', { name: 'Plus ancien' }))
    await waitFor(() => expect(screen.getByTestId('search-position').textContent).toBe('2 sur 2'))
    expect((screen.getByRole('button', { name: 'Plus ancien' }) as HTMLButtonElement).disabled).toBe(true)
    await fireEvent.click(screen.getByRole('button', { name: 'Plus récent' }))
    expect(screen.getByTestId('search-position').textContent).toBe('1 sur 2')

    // Its result opens its discussion on the message, and the search here closes.
    await fireEvent.click(screen.getByRole('button', { name: 'Résultats' }))
    await fireEvent.click(screen.getAllByTestId('search-result')[1])
    expect(go).toHaveBeenCalledWith(`/c/${BIJOU}`)
    expect(messageFocus.takeRequest(BIJOU)).toEqual({ conversationId: BIJOU, messageId: 'mb', seq: 3 })
    expect(screen.queryByRole('searchbox')).toBeNull()
    expect(screen.queryByTestId('search-results')).toBeNull()
  })

  it('« Aucun message trouvé »', async () => {
    setup([{ messages: [], next_before: null }])
    await fireEvent.click(screen.getByRole('button', { name: 'Rechercher dans la conversation' }))
    await fireEvent.input(screen.getByRole('searchbox'), { target: { value: 'zzz' } })
    await screen.findByText('Aucun message trouvé')
  })
})

describe('« Demander à l’IA » in a conversation', () => {
  const none: SearchPage = { messages: [], next_before: null }

  it('the first row of the results; the answer\'s source closes the search and goes to the message', async () => {
    const source = { ...message(20, 'Le code est 4521'), author_id: 'lea' }
    const reply: AskAnswer = { answer: 'C’est 4521.', sources: [source], queries: ['code portail'], model: 'm' }
    const { questions, older } = setup([none], [reply])
    await fireEvent.click(screen.getByRole('button', { name: 'Rechercher dans la conversation' }))
    await fireEvent.input(screen.getByRole('searchbox'), { target: { value: 'le code du portail ?' } })
    const row = screen.getByTestId('ask-ai')
    expect(screen.getByTestId('search-results').querySelector('li')!.contains(row)).toBe(true)
    await screen.findByText('Aucun message trouvé')
    expect(row.textContent).toContain('« le code du portail ? »')

    await fireEvent.click(row)
    await screen.findByText('C’est 4521.')
    expect(questions).toEqual([['le code du portail ?', 'c']])
    const sources = screen.getAllByTestId('ask-source')
    expect(sources.map((s) => [s.querySelector('.result-author')!.textContent, s.querySelector('.result-line')!.textContent])).toEqual([['Léa', 'Le code est 4521']])
    expect(screen.getByTestId('ask-searched').textContent).toBe('Cherché : code portail')

    // Not held yet: the search closes, a page of history comes, the message is there.
    await fireEvent.click(sources[0])
    expect(screen.queryByRole('searchbox')).toBeNull()
    expect(document.querySelector('.composer-area')!.hasAttribute('hidden')).toBe(false)
    await waitFor(() => expect(document.querySelector('[data-row="m20"]')).not.toBeNull())
    expect(older).toEqual([['c', 100]])

    // Reopened, the search starts blank: the card is forgotten.
    await fireEvent.click(screen.getByRole('button', { name: 'Rechercher dans la conversation' }))
    expect(screen.queryByTestId('ask-card')).toBeNull()
  })

  it('a slow AI (504): its text and « Réessayer »', async () => {
    const { questions } = setup([none], [new ApiError(504, 'ai_timeout', ''), new ApiError(503, 'ai_unavailable', '')])
    await fireEvent.click(screen.getByRole('button', { name: 'Rechercher dans la conversation' }))
    await fireEvent.input(screen.getByRole('searchbox'), { target: { value: 'anniv' } })
    await fireEvent.click(screen.getByTestId('ask-ai'))
    await screen.findByText(/L’IA met trop de temps, réessaie plus tard\./)
    await fireEvent.click(screen.getByRole('button', { name: 'Réessayer' }))
    await screen.findByText(/L’IA est indisponible pour le moment\./)
    expect(questions).toEqual([['anniv', 'c'], ['anniv', 'c']])
  })
})
