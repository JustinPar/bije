// @vitest-environment jsdom
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/svelte'
import ConversationList from './ConversationList.svelte'
import type { Session } from '../lib/session.svelte'
import type { AskAnswer, Conversation, Member, Message, SearchPage, User } from '../lib/api/types'
import { ApiError } from '../lib/api/client'
import { emptyData } from '../lib/sync/data'

const ME: User = { id: 'me', display_name: 'Moi', avatar_media_id: null, kind: 'human' }
const LEA: User = { id: 'lea', display_name: 'Léa', avatar_media_id: null, kind: 'human' }
const TOM: User = { id: 'tom', display_name: 'Tom', avatar_media_id: null, kind: 'human' }

const conversation = (id: string, kind: 'direct' | 'group', title: string | null): Conversation =>
  ({ id, kind, title, avatar_media_id: null, last_seq: 0, created_at: '2026-11-01T10:00:00Z' })
const member = (conversationId: string, userId: string, nickname: string | null = null): Member =>
  ({ conversation_id: conversationId, user_id: userId, role: 'member', joined_at: '2026-11-01T10:00:00Z', last_read_seq: 0, muted_until: null, nickname })
const message = (id: string, conversationId: string, author: string, body: string): Message => ({
  id, conversation_id: conversationId, seq: 7, author_id: author, kind: 'text', body, media_id: null, reply_to_id: null,
  client_id: null, created_at: '2026-11-01T10:00:00Z', edited_at: null, deleted_at: null,
})

/**
 * A group « Famille » (Léa, called « Lili » there, and me) and a direct conversation with Tom; `answers`, the message
 * search's call after call; `asks`, the AI's.
 */
function setup(answers: (SearchPage | Error | Promise<SearchPage>)[], asks: (AskAnswer | Error | Promise<AskAnswer>)[] = []) {
  const data = emptyData()
  data.users = { me: ME, lea: LEA, tom: TOM }
  data.conversations = { g: conversation('g', 'group', 'Famille'), d: conversation('d', 'direct', null) }
  data.members = { g: { me: member('g', 'me'), lea: member('g', 'lea', 'Lili') }, d: { me: member('d', 'me'), tom: member('d', 'tom') } }
  const asked: [string, string | null][] = []
  const searchMessages = vi.fn(async (query: string, options: { before: string | null }) => {
    const answer = answers[asked.length] ?? new Error('offline')
    asked.push([query, options.before])
    if (answer instanceof Error) throw answer
    return answer
  })
  const questions: [string, string | null][] = []
  const askAi = vi.fn(async (question: string, conversationId: string | null) => {
    const answer = asks[questions.length] ?? new Error('offline')
    questions.push([question, conversationId])
    if (answer instanceof Error) throw answer
    return answer
  })
  const askSupport = { search: true, ask: true }
  const session = { me: ME, data, outbox: [], ready: true, refreshDirectory: async () => {}, searchMessages, askAi, askSupport } as unknown as Session
  const onOpenMessage = vi.fn()
  render(ConversationList, { props: { session, selectedId: null, onSelect: vi.fn(), onOpenMessage } })
  const type = (text: string) => fireEvent.input(screen.getByRole('searchbox'), { target: { value: text } })
  return { asked, questions, askSupport, onOpenMessage, type }
}

const results = () => screen.queryAllByTestId('search-message')

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

describe('« Messages » in the list search (#31)', () => {
  it('shows each result under its conversation, the author and the words found, and opens it on a click', async () => {
    const inGroup = message('m1', 'g', 'lea', 'On se retrouve à la gare ?')
    const mine = message('m2', 'd', 'me', 'Gare de Lyon')
    const theirs = message('m3', 'd', 'tom', 'La gare, enfin')
    const { asked, onOpenMessage, type } = setup([{ messages: [inGroup, mine, theirs], next_before: null }])
    await type('gare')
    expect(screen.getByRole('status').textContent).toBe('Recherche dans les messages…')
    await waitFor(() => expect(results()).toHaveLength(3))
    expect(asked).toEqual([['gare', null]])
    expect(screen.getByText('Messages')).toBeTruthy()
    expect(results().map((r) => r.querySelector('.title')!.textContent)).toEqual(['Famille', 'Tom', 'Tom'])
    expect(results().map((r) => r.querySelector('.excerpt')!.textContent)).toEqual(['Lili @Léa : On se retrouve à la gare ?', 'Toi : Gare de Lyon', 'La gare, enfin'])
    expect([...results()[1].querySelectorAll('strong')].map((b) => b.textContent)).toEqual(['Gare'])
    expect(screen.queryByText(/Aucun résultat/)).toBeNull()
    await fireEvent.click(results()[0])
    expect(onOpenMessage).toHaveBeenCalledWith(inGroup)
  })

  it('« Aucun message » under the conversations found; « Aucun résultat » only when nothing at all was found', async () => {
    const { type } = setup([{ messages: [], next_before: null }, { messages: [], next_before: null }])
    await type('famille')
    await screen.findByText('Aucun message')
    expect(screen.getByText('Groupes')).toBeTruthy()
    await type('zzz')
    await screen.findByText('Aucun résultat pour « zzz »')
    expect(screen.queryByText('Messages')).toBeNull()
  })

  it('an older server (404): no section at all', async () => {
    const { type } = setup([new ApiError(404, 'not_found', '')])
    await type('zzz')
    await screen.findByText('Aucun résultat pour « zzz »')
    expect(screen.queryByText('Messages')).toBeNull()
  })

  it('too many searches (429), or a failure with « Réessayer »', async () => {
    const { asked, type } = setup([new ApiError(429, 'rate_limited', ''), new ApiError(0, 'network', ''), { messages: [message('m1', 'g', 'lea', 'zzz')], next_before: null }])
    await type('zzz')
    await screen.findByText(/Trop de recherches, réessaie dans un instant\./)
    await fireEvent.click(screen.getByText('Réessayer'))
    await screen.findByText(/Impossible de chercher dans les messages\./)
    await fireEvent.click(screen.getByText('Réessayer'))
    await waitFor(() => expect(results()).toHaveLength(1))
    expect(asked).toEqual([['zzz', null], ['zzz', null], ['zzz', null]])
  })

  it('one character: no message search', async () => {
    const { asked, type } = setup([])
    await type('z')
    await new Promise((resolve) => setTimeout(resolve, 400))
    expect(asked).toEqual([])
    expect(screen.getByText('Aucun résultat pour « z »')).toBeTruthy()
  })
})

describe('« Demander à l’IA » in the list search', () => {
  const none: SearchPage = { messages: [], next_before: null }
  const source = message('m9', 'g', 'lea', 'On fait ça le 12\nchez Tom')
  const reply: AskAnswer = { answer: 'Le 12 novembre, chez Tom.', sources: [source], queries: ['anniv', 'anniversaire Léa'], model: 'm' }

  it('the first row from 2 characters, even when nothing is found; touched, the card: the wait, the answer, its sources', async () => {
    let answer!: (a: AskAnswer) => void
    const { questions, onOpenMessage, type } = setup([none, none], [new Promise<AskAnswer>((resolve) => (answer = resolve))])
    await type('t')
    expect(screen.queryByTestId('ask-ai')).toBeNull()
    await type('c’est quand l’anniv ?')
    const row = screen.getByTestId('ask-ai')
    expect(row.textContent).toContain('Demander à l’IA')
    expect(row.textContent).toContain('« c’est quand l’anniv ? »')
    // First of the results.
    expect(screen.getByRole('listbox').querySelector('li')!.contains(row)).toBe(true)
    await screen.findByText('Aucun résultat pour « c’est quand l’anniv ? »')

    await fireEvent.click(row)
    expect(questions).toEqual([['c’est quand l’anniv ?', null]])
    expect(screen.getByTestId('ask-card').textContent).toContain('L’IA cherche dans tes messages…')
    answer(reply)
    await screen.findByText('Le 12 novembre, chez Tom.')
    expect(screen.getByText('Sources')).toBeTruthy()
    const sources = screen.getAllByTestId('ask-source')
    expect(sources).toHaveLength(1)
    expect(sources[0].querySelector('.title')!.textContent).toBe('Famille')
    expect(sources[0].querySelector('.excerpt')!.textContent).toBe('Lili @Léa : On fait ça le 12 chez Tom')
    expect(sources[0].querySelector('strong')).toBeNull()
    expect(screen.getByTestId('ask-searched').textContent).toBe('Cherché : anniv · anniversaire Léa')
    expect(screen.getByText('Réponse privée, d’après tes messages : l’IA peut se tromper.')).toBeTruthy()

    // A source opens its conversation on it, like a result.
    await fireEvent.click(sources[0])
    expect(onOpenMessage).toHaveBeenCalledWith(source)
    // Editing the question brings the row back.
    await type('c’est quand l’anniv de Léa ?')
    expect(screen.queryByTestId('ask-card')).toBeNull()
    expect(screen.getByTestId('ask-ai').textContent).toContain('« c’est quand l’anniv de Léa ? »')
  })

  it('an error says so, with « Réessayer »; 429 without', async () => {
    const { questions, type } = setup([none, none], [new ApiError(503, 'ai_unavailable', ''), reply, new ApiError(429, 'rate_limited', '')])
    await type('anniv')
    await fireEvent.click(screen.getByTestId('ask-ai'))
    await screen.findByText(/L’IA est indisponible pour le moment\./)
    await fireEvent.click(screen.getByText('Réessayer'))
    await screen.findByText('Le 12 novembre, chez Tom.')
    await type('anniversaire')
    await fireEvent.click(screen.getByTestId('ask-ai'))
    await screen.findByText(/Trop de questions à l’IA, réessaie plus tard\./)
    expect(screen.queryByText('Réessayer')).toBeNull()
    expect(questions.map(([q]) => q)).toEqual(['anniv', 'anniv', 'anniversaire'])
  })

  it('a 404 says so, then no row any more', async () => {
    const { askSupport, type } = setup([none, none], [new ApiError(404, 'not_found', '')])
    await type('anniv')
    await fireEvent.click(screen.getByTestId('ask-ai'))
    await screen.findByText('L’IA n’est pas disponible sur ce serveur.')
    expect(askSupport.ask).toBe(false)
    await type('anniversaire')
    expect(screen.queryByTestId('ask-ai')).toBeNull()
  })

  it('no row once the message search answered 404', async () => {
    const { type } = setup([new ApiError(404, 'not_found', '')])
    await type('anniv')
    expect(screen.getByTestId('ask-ai')).toBeTruthy()
    await screen.findByText('Aucun résultat pour « anniv »')
    expect(screen.queryByTestId('ask-ai')).toBeNull()
  })
})
