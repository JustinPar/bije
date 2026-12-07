import { describe, expect, it } from 'vitest'
import { MessageFocus } from './focus.svelte'

describe('message focus (#50)', () => {
  it('hands the message out once, to its own conversation only', () => {
    const focus = new MessageFocus()
    focus.set('c1', 'm1')
    expect(focus.take('c2')).toBeNull()
    expect(focus.take('c1')).toBe('m1')
    expect(focus.take('c1')).toBeNull()
  })

  it('an opening without a message drops the request', () => {
    const focus = new MessageFocus()
    focus.set('c1', 'm1')
    focus.set('c2', null)
    expect(focus.take('c1')).toBeNull()
  })

  it('a search result comes with its seq (#31)', () => {
    const focus = new MessageFocus()
    focus.set('c1', 'm1', 42)
    expect(focus.takeRequest('c1')).toEqual({ conversationId: 'c1', messageId: 'm1', seq: 42 })
    focus.set('c1', 'm2')
    expect(focus.takeRequest('c1')?.seq).toBeNull()
  })

  it('the newest request wins', () => {
    const focus = new MessageFocus()
    focus.set('c1', 'm1')
    focus.set('c1', 'm2')
    expect(focus.take('c1')).toBe('m2')
  })
})
