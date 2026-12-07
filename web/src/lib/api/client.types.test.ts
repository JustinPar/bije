import { describe, expect, it } from 'vitest'
import { Api } from './client'

/**
 * Calls the type checker (`npm run check`) must refuse, each marked `@ts-expect-error`: if the typing of `call` grew
 * lax, the mark would be unused and the check would fail. Never run.
 */
class Probe extends Api {
  requests() {
    // @ts-expect-error: a path the server does not have
    void this.call('get', '/nope', {})
    // @ts-expect-error: a method the path does not have
    void this.call('delete', '/sync', {})
    // @ts-expect-error: a required query parameter left out
    void this.call('get', '/sync', {})
    // @ts-expect-error: a query parameter the server does not read
    void this.call('get', '/sync', { query: { since: 0, after: 1 } })
    // @ts-expect-error: a query parameter of the wrong type
    void this.call('get', '/sync', { query: { since: '0' } })
    // @ts-expect-error: a path parameter left out
    void this.call('get', '/bijoux/{id}', {})
    // @ts-expect-error: a body field the server does not read
    void this.call('delete', '/users/me', { body: { password: 'x', reason: 'y' } })
    // @ts-expect-error: a required body field left out
    void this.call('delete', '/users/me', { body: {} })
    // @ts-expect-error: a body for a route that reads none
    void this.call('post', '/auth/logout', { body: {} })
  }

  answer(): Promise<{ nope: string }> {
    // @ts-expect-error: the answer has no `nope`
    return this.call('get', '/health', {})
  }
}

describe('Api.call', () => {
  it('is typed by the server description (checked by `npm run check`, not here)', () => {
    expect(typeof Probe).toBe('function')
  })
})
