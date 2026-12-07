// @vitest-environment jsdom
import { describe, expect, it } from 'vitest'
import { flushSync } from 'svelte'
import { applyEvent, emptyData, messagesOf, type Data } from './data'
import type { Message } from '../api/types'

// The session keeps `Data` in Svelte's `$state`: a change must reach what reads it, through the proxy.
// (A first message once landed in a raw array the page never saw: `(record[key] ??= [])`.)
describe('data inside $state', () => {
  it('the first message of a conversation and its reaction are seen', () => {
    const data: Data = $state(emptyData())
    data.conversations.g = { id: 'g', kind: 'direct', title: null, avatar_media_id: null, last_seq: 0, created_at: '2026-10-06T10:00:00Z' }
    let messages = -1
    let reactions = -1
    const stop = $effect.root(() => {
      $effect(() => { messages = messagesOf(data, 'g').length })
      $effect(() => { reactions = data.reactions.m?.length ?? 0 })
    })
    flushSync()
    const message: Message = { id: 'm', conversation_id: 'g', seq: 1, author_id: 't', kind: 'text', body: 'x', media_id: null, reply_to_id: null, client_id: null, created_at: '2026-10-06T10:00:00Z', edited_at: null, deleted_at: null }
    applyEvent(data, { id: 1, conversation_id: 'g', type: 'message.new', payload: { message } }, 'me')
    applyEvent(data, { id: 2, conversation_id: 'g', type: 'reaction.set', payload: { conversation_id: 'g', message_id: 'm', user_id: 't', emoji: '👍' } }, 'me')
    flushSync()
    expect(messages).toBe(1)
    expect(reactions).toBe(1)
    stop()
  })
})
