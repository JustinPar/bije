import { describe, expect, it } from 'vitest'
import { emptyData } from '../lib/sync/data'
import type { Message } from '../lib/api/types'
import type { OutboxItem } from '../lib/outbox/outbox'
import { timeline } from './timeline'

const at = (minutes: number) => new Date(Date.UTC(2026, 9, 6, 10, minutes)).toISOString()
const message = (id: string, seq: number, author: string, minutes: number, client_id: string | null = null): Message => ({
  id, conversation_id: 'g', seq, author_id: author, kind: 'text', body: id, media_id: null, reply_to_id: null, client_id,
  created_at: at(minutes), edited_at: null, deleted_at: null,
})
const pending = (client_id: string, minutes: number): OutboxItem => ({
  client_id, conversation_id: 'g', kind: 'text', body: client_id, reply_to_id: null, status: 'pending', created_at: at(minutes), jpeg: null, audio: null, duration_ms: null, attachment: null, file: null, media_id: null,
})

describe('timeline', () => {
  it('puts my pending sends after the messages and groups them with mine', () => {
    const data = emptyData()
    data.messages.g = [message('a', 1, 'tom', 0), message('b', 2, 'me', 1)]
    const rows = timeline(data, [pending('p', 1)], 'g', 'me', new Date(at(5)), 'Europe/Paris')
    expect(rows.map((r) => r.key)).toEqual(['a', 'b', 'local:p'])
    expect(rows.map((r) => r.position.startsRun)).toEqual([true, true, false])
    expect(rows[0].position.daySeparator).toBe("Aujourd'hui")
  })

  it('a send the server already returned shows once', () => {
    const data = emptyData()
    data.messages.g = [message('a', 1, 'me', 0, 'p')]
    expect(timeline(data, [pending('p', 0)], 'g', 'me', new Date(at(5))).map((r) => r.key)).toEqual(['a'])
  })
})
