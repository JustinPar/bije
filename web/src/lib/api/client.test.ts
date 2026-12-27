import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { Api, ApiError, REQUEST_TIMEOUT_MS, TRANSLATION_TIMEOUT_MS, uploadTimeoutMs, VIDEO_UPLOAD_MAX_TIMEOUT_MS } from './client'

function recording(status: number, body: unknown = null) {
  const calls: { path: string; init: RequestInit }[] = []
  const api = new Api(async (path, init) => {
    calls.push({ path: String(path), init: init ?? {} })
    return new Response(body === null ? null : JSON.stringify(body), { status })
  })
  return { api, calls }
}

describe('Api.deleteAccount', () => {
  it('sends DELETE /users/me with the password and the web header', async () => {
    const { api, calls } = recording(204)
    await api.deleteAccount('correct horse')
    expect(calls).toHaveLength(1)
    expect(calls[0].path).toBe('/users/me')
    expect(calls[0].init.method).toBe('DELETE')
    expect(calls[0].init.credentials).toBe('same-origin')
    expect((calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
    expect(JSON.parse(calls[0].init.body as string)).toEqual({ password: 'correct horse' })
  })

  it('a wrong password is an error, not a dead session', async () => {
    const { api } = recording(401, { error: { code: 'invalid_credentials', message: 'invalid password' } })
    let died = false
    api.onUnauthorized = () => (died = true)
    const error = await api.deleteAccount('nope').catch((e) => e)
    expect(error).toBeInstanceOf(ApiError)
    expect(error.code).toBe('invalid_credentials')
    expect(died).toBe(false)
  })

  it('a 401 elsewhere still ends the session', async () => {
    const { api } = recording(401, { error: { code: 'invalid_credentials', message: 'gone' } })
    let died = false
    api.onUnauthorized = () => (died = true)
    await api.sync(0).catch(() => {})
    expect(died).toBe(true)
  })
})

describe('« Marquer comme non lu »', () => {
  it('PUT …/unread without a body, PUT …/read with the seq, both with the web header', async () => {
    const { api, calls } = recording(204)
    await api.markUnread('c1')
    expect(calls[0].path).toBe('/conversations/c1/unread')
    expect(calls[0].init.method).toBe('PUT')
    expect(calls[0].init.body).toBeUndefined()
    expect((calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
    const read = recording(200, { seq: 4 })
    expect(await read.api.markRead('c1', 4)).toEqual({ seq: 4 })
    expect(read.calls[0].path).toBe('/conversations/c1/read')
    expect(read.calls[0].init.method).toBe('PUT')
    expect(JSON.parse(read.calls[0].init.body as string)).toEqual({ seq: 4 })
  })
})

describe('« Médias, liens et fichiers »', () => {
  it('GET …/shared with the tab, from the newest or before a seq, 50 by default', async () => {
    const { api, calls } = recording(200, { messages: [] })
    expect(await api.shared('c1', 'media')).toEqual({ messages: [] })
    await api.shared('c1', 'links', 42)
    await api.shared('c1', 'files', 7, 10)
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([
      ['GET', '/conversations/c1/shared?tab=media&limit=50'],
      ['GET', '/conversations/c1/shared?tab=links&before=42&limit=50'],
      ['GET', '/conversations/c1/shared?tab=files&before=7&limit=10'],
    ])
    expect(calls[0].init.headers).toEqual({})
  })
})

describe('message search (#31)', () => {
  it('GET /search/messages with the query encoded, then the conversation, the page and the limit when given', async () => {
    const { api, calls } = recording(200, { messages: [], next_before: null })
    expect(await api.searchMessages('l’ami & co')).toEqual({ messages: [], next_before: null })
    await api.searchMessages('gare', { conversationId: 'c1', before: 'm9', limit: 30 })
    await api.searchMessages('gare', { before: null })
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([
      ['GET', '/search/messages?q=l%E2%80%99ami%20%26%20co'],
      ['GET', '/search/messages?q=gare&conversation_id=c1&before=m9&limit=30'],
      ['GET', '/search/messages?q=gare'],
    ])
    expect(calls[0].init.headers).toEqual({})
  })

  it('an older server answers 404', async () => {
    const { api } = recording(404, { error: { code: 'not_found', message: 'not found' } })
    expect(((await api.searchMessages('gare').catch((e) => e)) as ApiError).status).toBe(404)
  })

  it('a conversation’s search asks for its Bijoux’ discussions too (spec 2026-11-20); never the global one', async () => {
    const { api, calls } = recording(200, { messages: [], next_before: null })
    await api.searchMessages('gare', { conversationId: 'c1', includeBijoux: true, before: 'm9', limit: 30 })
    await api.searchMessages('gare', { includeBijoux: true })
    expect(calls.map((c) => c.path)).toEqual([
      '/search/messages?q=gare&conversation_id=c1&include_bijoux=true&before=m9&limit=30',
      '/search/messages?q=gare',
    ])
  })
})

describe('the Bijoux of a conversation (spec 2026-11-20)', () => {
  it('GET /conversations/{id}/bijoux', async () => {
    const { api, calls } = recording(200, { bijoux: [] })
    expect(await api.conversationBijoux('c1')).toEqual({ bijoux: [] })
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([['GET', '/conversations/c1/bijoux']])
  })
})

describe('« Demander à l’IA »', () => {
  it('POST /search/ask with the question and the conversation (null for all of them), with the web header', async () => {
    const answer = { answer: 'Le 12.', sources: [], queries: ['anniv'], model: 'm' }
    const { api, calls } = recording(200, answer)
    expect(await api.askAi('c’est quand ?')).toEqual(answer)
    await api.askAi('le code ?', 'c1')
    expect(calls.map((c) => [c.init.method, c.path, JSON.parse(c.init.body as string)])).toEqual([
      ['POST', '/search/ask', { question: 'c’est quand ?', conversation_id: null }],
      ['POST', '/search/ask', { question: 'le code ?', conversation_id: 'c1' }],
    ])
    expect((calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
  })
})

describe('Api.upload', () => {
  it('a file goes with its name, its type and purpose=file', async () => {
    const { api, calls } = recording(201, { id: 'f1', width: 0, height: 0, size: 5, mime: 'application/pdf', duration_ms: null, file_name: 'Été.pdf' })
    const upload = await api.upload(new Blob(['%PDF-'], { type: 'application/pdf' }), 'file', 'Été.pdf')
    expect(upload.file_name).toBe('Été.pdf')
    expect(calls[0].path).toBe('/media')
    const form = calls[0].init.body as FormData
    expect(form.get('purpose')).toBe('file')
    expect(form.get('file_name')).toBe('Été.pdf')
    const part = form.get('file') as File
    expect([part.name, part.type, part.size]).toEqual(['Été.pdf', 'application/pdf', 5])
  })

  it('a photo keeps its old form', async () => {
    const { api, calls } = recording(201, { id: 'p1', width: 1, height: 1, size: 1, mime: 'image/jpeg', duration_ms: null, file_name: null })
    await api.upload(new Blob(['x'], { type: 'image/jpeg' }))
    const form = calls[0].init.body as FormData
    expect(form.get('purpose')).toBe('message')
    expect(form.get('file_name')).toBeNull()
    expect((form.get('file') as File).name).toBe('photo.jpg')
  })
})

describe('Api.uploadVideo', () => {
  it('sends purpose=video first, then the poster, then the video', async () => {
    const { api, calls } = recording(201, { id: 'v1', width: 720, height: 1280, size: 3, mime: 'video/mp4', duration_ms: 42_000, file_name: null })
    const upload = await api.uploadVideo(new Blob(['mp4'], { type: 'video/mp4' }), new Blob(['jpg'], { type: 'image/jpeg' }), () => {}, 'clip.mov')
    expect(upload.duration_ms).toBe(42_000)
    const form = calls[0].init.body as FormData
    expect([...form.keys()]).toEqual(['purpose', 'poster', 'file'])
    expect(form.get('purpose')).toBe('video')
    expect((form.get('poster') as File).name).toBe('poster.jpg')
    expect((form.get('file') as File).name).toBe('clip.mov')
  })

  it('a video the browser could not read goes without a poster', async () => {
    const { api, calls } = recording(201, { id: 'v1', width: 0, height: 0, size: 3, mime: 'video/mp4', duration_ms: 1000, file_name: null })
    await api.uploadVideo(new Blob(['mp4']), null)
    const form = calls[0].init.body as FormData
    expect([...form.keys()]).toEqual(['purpose', 'file'])
    expect((form.get('file') as File).name).toBe('video.mp4')
  })
})

/** A stand-in for `XMLHttpRequest`: records what is sent, and lets the test play the upload and the answer. */
class FakeXhr {
  method = ''
  path = ''
  headers: Record<string, string> = {}
  timeout = 0
  body: unknown = null
  status = 0
  statusText = ''
  responseText = ''
  upload: { onprogress: ((event: { loaded: number; total: number; lengthComputable: boolean }) => void) | null } = { onprogress: null }
  onload: (() => void) | null = null
  onerror: (() => void) | null = null
  ontimeout: (() => void) | null = null
  onabort: (() => void) | null = null
  open(method: string, path: string) { this.method = method; this.path = path }
  setRequestHeader(name: string, value: string) { this.headers[name] = value }
  send(body: unknown) { this.body = body }
  progress(loaded: number, total: number, lengthComputable = true) { this.upload.onprogress?.({ loaded, total, lengthComputable }) }
  answer(status: number, body: unknown = null) {
    this.status = status
    this.responseText = body === null ? '' : JSON.stringify(body)
    this.onload?.()
  }
}

describe('Api.uploadVideo with progress (#355)', () => {
  const uploaded = { id: 'v1', width: 720, height: 1280, size: 3, mime: 'video/mp4', duration_ms: 42_000, file_name: null }
  function withXhr() {
    const sent: FakeXhr[] = []
    const api = new Api(async () => { throw new Error('fetch is not used for a video') }, () => {
      const xhr = new FakeXhr()
      sent.push(xhr)
      return xhr as unknown as XMLHttpRequest
    })
    return { api, sent }
  }

  it('posts the same form with the web header and the video deadline, and tells how far it got', async () => {
    const { api, sent } = withXhr()
    const progress: [number, number][] = []
    const result = api.uploadVideo(new Blob([new Uint8Array(4_000_000)]), new Blob(['jpg']), (s, t) => progress.push([s, t]))
    const xhr = sent[0]
    expect([xhr.method, xhr.path]).toEqual(['POST', '/media'])
    expect(xhr.headers['X-Bije-Client']).toBe('web')
    expect(xhr.timeout).toBe(uploadTimeoutMs(4_000_003, VIDEO_UPLOAD_MAX_TIMEOUT_MS))
    expect([...(xhr.body as FormData).keys()]).toEqual(['purpose', 'poster', 'file'])
    xhr.progress(1_680_000, 4_000_000)
    xhr.progress(10, 0, false)
    xhr.answer(201, uploaded)
    expect(await result).toEqual(uploaded)
    expect(progress).toEqual([[1_680_000, 4_000_000], [10, 0]])
  })

  it("gives the server's refusal, a network error or the deadline like the other calls", async () => {
    const { api, sent } = withXhr()
    const tooBig = api.uploadVideo(new Blob(['x']), null).catch((e) => e)
    sent[0].answer(413, { error: { code: 'payload_too_large', message: 'too large' } })
    expect(await tooBig).toMatchObject({ status: 413, code: 'payload_too_large' })
    const tooLong = api.uploadVideo(new Blob(['x']), null).catch((e) => e)
    sent[1].answer(400, { error: { code: 'video_too_long', message: 'too long' } })
    expect(await tooLong).toMatchObject({ status: 400, code: 'video_too_long' })
    const cut = api.uploadVideo(new Blob(['x']), null).catch((e) => e)
    sent[2].onerror?.()
    expect(await cut).toMatchObject({ status: 0, code: 'network' })
    const slow = api.uploadVideo(new Blob(['x']), null).catch((e) => e)
    sent[3].ontimeout?.()
    expect(await slow).toMatchObject({ status: 0, code: 'timeout' })
    const proxy = api.uploadVideo(new Blob(['x']), null).catch((e) => e)
    sent[4].status = 502
    sent[4].statusText = 'Bad Gateway'
    sent[4].responseText = '<html>'
    sent[4].onload?.()
    expect(await proxy).toMatchObject({ status: 502, code: 'internal', message: 'Bad Gateway' })
  })

  it('a 401 ends the session', async () => {
    const { api, sent } = withXhr()
    let died = false
    api.onUnauthorized = () => (died = true)
    const result = api.uploadVideo(new Blob(['x']), null).catch((e) => e)
    sent[0].answer(401, { error: { code: 'unauthorized', message: 'gone' } })
    expect(await result).toBeInstanceOf(ApiError)
    expect(died).toBe(true)
  })
})

describe('public groups (#15)', () => {
  it('lists them with a GET, joins with a POST carrying the web header', async () => {
    const { api, calls } = recording(200, { conversations: [] })
    await api.publicConversations()
    await api.joinConversation('c1')
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([['GET', '/conversations/public'], ['POST', '/conversations/c1/join']])
    expect((calls[1].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
  })

  it('records my visit with a PUT without body, carrying the web header; an older server is an error to ignore', async () => {
    const { api, calls } = recording(204)
    await api.markPublicGroupsSeen()
    expect(calls.map((c) => [c.init.method, c.path, c.init.body ?? null])).toEqual([['PUT', '/conversations/public/seen', null]])
    expect((calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
    await expect(recording(405).api.markPublicGroupsSeen()).rejects.toMatchObject({ status: 405 })
  })

  it('records my visit as of the list I saw: the list\'s listed_at in the body', async () => {
    const { api, calls } = recording(204)
    await api.markPublicGroupsSeen('2026-10-20T09:15:02.123456Z')
    expect(calls.map((c) => [c.init.method, c.path, c.init.body])).toEqual([['PUT', '/conversations/public/seen', '{"listed_at":"2026-10-20T09:15:02.123456Z"}']])
    expect((calls[0].init.headers as Record<string, string>)['Content-Type']).toBe('application/json')
  })

  it('a group that is not public is a 404 not_found', async () => {
    const { api } = recording(404, { error: { code: 'not_found', message: 'not found' } })
    await expect(api.joinConversation('c1')).rejects.toMatchObject({ status: 404, code: 'not_found' })
  })

  it('the visibility travels in the PATCH', async () => {
    const { api, calls } = recording(200, {})
    await api.updateConversation('c1', { visibility: 'public' })
    expect(calls[0].init.method).toBe('PATCH')
    expect(JSON.parse(calls[0].init.body as string)).toEqual({ visibility: 'public' })
  })
})

describe('group roles calls', () => {
  it('PATCH a member role, PUT the owner, DELETE a member', async () => {
    const { api, calls } = recording(204)
    await api.setMemberRole('g', 'bob', 'admin')
    await api.transferOwner('g', 'bob')
    await api.removeMember('g', 'me')
    expect(calls.map((c) => [c.init.method, c.path, c.init.body ?? null])).toEqual([
      ['PATCH', '/conversations/g/members/bob', JSON.stringify({ role: 'admin' })],
      ['PUT', '/conversations/g/owner', JSON.stringify({ user_id: 'bob' })],
      ['DELETE', '/conversations/g/members/me', null],
    ])
    expect(calls.every((c) => (c.init.headers as Record<string, string>)['X-Bije-Client'] === 'web')).toBe(true)
  })
})

describe('Api settings', () => {
  it('PATCH /settings sends only the given field, with the web header', async () => {
    const answer = { show_others_styles: true, conversations: [] }
    const { api, calls } = recording(200, answer)
    expect(await api.updateSettings({ show_others_styles: true })).toEqual(answer)
    expect(calls[0].path).toBe('/settings')
    expect(calls[0].init.method).toBe('PATCH')
    expect((calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
    expect(JSON.parse(calls[0].init.body as string)).toEqual({ show_others_styles: true })
  })

  it('PATCH /conversations/{id}/settings: my choice there, or an explicit null to remove it', async () => {
    const answer = { show_others_styles: false, conversations: [{ conversation_id: 'c1', show_others_styles: true }] }
    const { api, calls } = recording(200, answer)
    expect(await api.updateConversationSettings('c1', true)).toEqual(answer)
    await api.updateConversationSettings('c1', null)
    expect(calls.map((c) => [c.init.method, c.path, JSON.parse(c.init.body as string)])).toEqual([
      ['PATCH', '/conversations/c1/settings', { show_others_styles: true }],
      ['PATCH', '/conversations/c1/settings', { show_others_styles: null }],
    ])
    expect((calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
  })

  it('reads the photo saving settings, which an older server leaves out', async () => {
    const overrides = [{ conversation_id: 'c1', auto_save_photos: false }]
    const { api } = recording(200, { show_others_styles: true, auto_save_photos: true, auto_save_photos_overrides: overrides })
    expect(await api.settings()).toEqual({ show_others_styles: true, auto_save_photos: true, auto_save_photos_overrides: overrides })
    const older = recording(200, { show_others_styles: true })
    expect((await older.api.settings()).auto_save_photos).toBeUndefined()
  })

  it('a server older than the settings answers 404', async () => {
    const { api } = recording(404)
    await expect(api.settings()).rejects.toMatchObject({ status: 404 })
  })
})

describe('catch-up calls (#70)', () => {
  const sent = (call: { init: RequestInit }) => JSON.parse(call.init.body as string)

  it('profile: PATCH /users/me with the name, or the photo (null removes it)', async () => {
    const { api, calls } = recording(200, { id: 'u', display_name: 'Léa', avatar_media_id: null, kind: 'human' })
    await api.updateProfile({ display_name: 'Léa' })
    await api.updateProfile({ avatar_media_id: null })
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([['PATCH', '/users/me'], ['PATCH', '/users/me']])
    expect(sent(calls[0])).toEqual({ display_name: 'Léa' })
    expect(sent(calls[1])).toEqual({ avatar_media_id: null })
  })

  it('devices: GET /devices, DELETE /devices/{id}', async () => {
    const { api, calls } = recording(200, { devices: [] })
    await api.devices()
    await api.revokeDevice('d1')
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([['GET', '/devices'], ['DELETE', '/devices/d1']])
  })

  it('a photo for a profile or a group is uploaded with purpose=avatar', async () => {
    const { api, calls } = recording(201, { id: 'm', width: 200, height: 200, size: 1, mime: 'image/jpeg' })
    await api.upload(new Blob(['x'], { type: 'image/jpeg' }), 'avatar')
    expect((calls[0].init.body as FormData).get('purpose')).toBe('avatar')
  })

  it('groups: create, add a member, rename, photo, mute, quick reactions', async () => {
    const { api, calls } = recording(201, { conversation: {}, members: [] })
    await api.createGroup('Famille', ['a', 'b'], 'public')
    await api.addMember('c1', 'u1')
    await api.updateConversation('c1', { title: 'Cousins', avatar_media_id: 'm1', quick_reactions: ['🔥'] })
    await api.updateConversation('c1', { avatar_emoji: '🏡' })
    await api.updateConversation('c1', { avatar_media_id: null, avatar_emoji: null })
    await api.mute('c1', '4001-01-01T00:00:00.000Z')
    await api.mute('c1', null)
    await api.setConversationQuickReactions('c1', ['🎉'])
    await api.setConversationQuickReactions('c1', null)
    expect(calls.map((c) => [c.init.method, c.path])).toEqual([
      ['POST', '/conversations'], ['POST', '/conversations/c1/members'], ['PATCH', '/conversations/c1'],
      ['PATCH', '/conversations/c1'], ['PATCH', '/conversations/c1'],
      ['PUT', '/conversations/c1/mute'], ['PUT', '/conversations/c1/mute'],
      ['PUT', '/conversations/c1/quick-reactions'], ['PUT', '/conversations/c1/quick-reactions'],
    ])
    expect(sent(calls[0])).toEqual({ kind: 'group', title: 'Famille', member_ids: ['a', 'b'], visibility: 'public' })
    expect(sent(calls[1])).toEqual({ user_id: 'u1' })
    expect(sent(calls[2])).toEqual({ title: 'Cousins', avatar_media_id: 'm1', quick_reactions: ['🔥'] })
    // The group emoji; removing sends both nulls, whichever is set.
    expect(sent(calls[3])).toEqual({ avatar_emoji: '🏡' })
    expect(sent(calls[4])).toEqual({ avatar_media_id: null, avatar_emoji: null })
    expect(sent(calls[5])).toEqual({ muted_until: '4001-01-01T00:00:00.000Z' })
    expect(sent(calls[6])).toEqual({ muted_until: null })
    expect(sent(calls[7])).toEqual({ emojis: ['🎉'] })
    expect(sent(calls[8])).toEqual({ emojis: null })
  })
})

describe('Bijoux routes', () => {
  it('lists a page with its cursor, answers with the status, shares with a client id', async () => {
    const list = recording(200, { bijoux: [], next: null })
    await list.api.bijoux('past', 'a b')
    expect(list.calls[0].path).toBe('/bijoux?when=past&before=a%20b')
    expect(list.calls[0].init.method).toBe('GET')
    await list.api.bijoux('upcoming')
    expect(list.calls[1].path).toBe('/bijoux?when=upcoming')
    const respond = recording(200, {})
    await respond.api.respondBijou('b1', 'going')
    expect(respond.calls[0].path).toBe('/bijoux/b1/response')
    expect(respond.calls[0].init.method).toBe('PUT')
    expect(JSON.parse(respond.calls[0].init.body as string)).toEqual({ status: 'going' })
    expect((respond.calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
    const share = recording(201, {})
    await share.api.shareBijou('b1', 'c1', 'x1', true)
    expect(share.calls[0].path).toBe('/bijoux/b1/share')
    expect(JSON.parse(share.calls[0].init.body as string)).toEqual({ conversation_id: 'c1', client_id: 'x1', invite_members: true })
    const invite = recording(200, {})
    await invite.api.inviteToBijou('b1', ['u1'])
    expect(JSON.parse(invite.calls[0].init.body as string)).toEqual({ user_ids: ['u1'] })
    const uninvite = recording(200, {})
    await uninvite.api.uninviteFromBijou('b1', 'u1')
    expect(uninvite.calls[0].path).toBe('/bijoux/b1/invitations/u1')
    expect(uninvite.calls[0].init.method).toBe('DELETE')
  })

  it('the other routes', async () => {
    const r = recording(204)
    await r.api.cancelBijou('b1')
    await r.api.bijouSuggestions()
    await r.api.dismissBijouSuggestion('s1')
    await r.api.calendarFeed()
    await r.api.resetCalendarFeed()
    await r.api.updateBijou('b1', { location: null })
    expect(r.calls.map((c) => `${c.init.method} ${c.path}`)).toEqual([
      'POST /bijoux/b1/cancel', 'GET /bijoux/suggestions', 'DELETE /bijoux/suggestions/s1', 'GET /me/calendar-feed',
      'POST /me/calendar-feed/reset', 'PATCH /bijoux/b1',
    ])
    expect(JSON.parse(r.calls[5].init.body as string)).toEqual({ location: null })
  })

  it('a banner goes up with purpose=banner', async () => {
    const r = recording(201, { id: 'm1', width: 1, height: 1, size: 1, mime: 'image/jpeg' })
    await r.api.upload(new Blob(['x'], { type: 'image/jpeg' }), 'banner')
    const form = r.calls[0].init.body as FormData
    expect(form.get('purpose')).toBe('banner')
    expect((form.get('file') as File).name).toBe('photo.jpg')
  })
})

describe('Api timeouts (#310)', () => {
  // A server that never answers: the promise only ends when the request is aborted, like fetch.
  function hanging() {
    const signals: AbortSignal[] = []
    const api = new Api((_path, init) => new Promise<Response>((_resolve, reject) => {
      const signal = init?.signal
      if (!signal) return
      signals.push(signal)
      if (signal.aborted) return reject(signal.reason)
      signal.addEventListener('abort', () => reject(signal.reason))
    }))
    return { api, signals }
  }
  const settle = (promise: Promise<unknown>) => promise.then(() => 'ok', (e: unknown) => e)

  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('gives up on an ordinary request after 30 s, as a network failure', async () => {
    const { api } = hanging()
    const result = settle(api.sync(5))
    await vi.advanceTimersByTimeAsync(29_999)
    expect(await Promise.race([result, 'pending'])).toBe('pending')
    await vi.advanceTimersByTimeAsync(1)
    const error = await result
    expect(error).toBeInstanceOf(ApiError)
    expect((error as ApiError).status).toBe(0)
    expect((error as ApiError).code).toBe('timeout')
  })

  it('gives the first full sync 60 s, its snapshot being the biggest answer', async () => {
    const { api } = hanging()
    const result = settle(api.sync(0))
    await vi.advanceTimersByTimeAsync(59_999)
    expect(await Promise.race([result, 'pending'])).toBe('pending')
    await vi.advanceTimersByTimeAsync(1)
    expect(((await result) as ApiError).code).toBe('timeout')
  })

  it('leaves a small upload 30 s, so a stalled one does not hold the outbox for long', async () => {
    const { api } = hanging()
    const result = settle(api.upload(new Blob(['x']), 'file', 'a.pdf'))
    await vi.advanceTimersByTimeAsync(29_999)
    expect(await Promise.race([result, 'pending'])).toBe('pending')
    await vi.advanceTimersByTimeAsync(1)
    expect(((await result) as ApiError).code).toBe('timeout')
  })

  it('leaves an upload more time the bigger it is, 10 minutes at most', () => {
    expect(uploadTimeoutMs(0)).toBe(30_000)
    expect(uploadTimeoutMs(4_000_000)).toBe(130_000)
    expect(uploadTimeoutMs(25_000_000)).toBe(600_000)
    // A video: 30 minutes at most.
    expect(uploadTimeoutMs(25_000_000, VIDEO_UPLOAD_MAX_TIMEOUT_MS)).toBe(655_000)
    expect(uploadTimeoutMs(100_000_000, VIDEO_UPLOAD_MAX_TIMEOUT_MS)).toBe(1_800_000)
  })

  it('times a big upload by its size', async () => {
    const { api } = hanging()
    const result = settle(api.upload(new Blob([new Uint8Array(4_000_000)]), 'file', 'a.pdf'))
    await vi.advanceTimersByTimeAsync(129_999)
    expect(await Promise.race([result, 'pending'])).toBe('pending')
    await vi.advanceTimersByTimeAsync(1)
    expect(((await result) as ApiError).code).toBe('timeout')
  })

  it('leaves the summary as long as the server waits for the AI', async () => {
    const { api } = hanging()
    const result = settle(api.summary('g'))
    await vi.advanceTimersByTimeAsync(180_000)
    expect(await Promise.race([result, 'pending'])).toBe('pending')
    await vi.advanceTimersByTimeAsync(20_000)
    expect(((await result) as ApiError).code).toBe('timeout')
  })

  it('leaves « Demander à l’IA » 360 s at least: two AI calls, each after the wait for a free slot', async () => {
    const { api } = hanging()
    const result = settle(api.askAi('le code ?'))
    await vi.advanceTimersByTimeAsync(360_000)
    expect(await Promise.race([result, 'pending'])).toBe('pending')
    await vi.advanceTimersByTimeAsync(40_000)
    expect(((await result) as ApiError).code).toBe('timeout')
  })

  it("still honours the caller's own signal", async () => {
    const { api, signals } = hanging()
    const caller = new AbortController()
    const result = settle(api.gifsTrending(0, caller.signal))
    caller.abort()
    const error = await result
    expect((error as ApiError).code).toBe('network')
    expect(signals[0].aborted).toBe(true)
  })

  it('a caller signal already aborted aborts at once', async () => {
    const { api, signals } = hanging()
    const caller = new AbortController()
    caller.abort()
    const result = settle(api.gifsSearch('chat', 0, caller.signal))
    expect(((await result) as ApiError).status).toBe(0)
    expect(signals[0].aborted).toBe(true)
  })

  it('clears its timer once answered', async () => {
    const { api } = recording(200, { events: [], cursor: 1, has_more: false, snapshot: null })
    await api.sync(0)
    expect(vi.getTimerCount()).toBe(0)
  })
})

describe('Api timeouts, the body (#310)', () => {
  beforeEach(() => vi.useFakeTimers())
  afterEach(() => vi.useRealTimers())

  it('an answer whose body stalls fails too', async () => {
    const api = new Api(async (_path, init) => {
      const body = new ReadableStream({
        start(controller) {
          init?.signal?.addEventListener('abort', () => controller.error(init.signal!.reason))
        },
      })
      return new Response(body, { status: 200 })
    })
    const result = api.sync(5).then(() => 'ok', (e: unknown) => e)
    await vi.advanceTimersByTimeAsync(30_000)
    expect(((await result) as ApiError).code).toBe('timeout')
  })
})

describe('POST …/messages (« /traduire »)', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('sends the browser language as locale, with polls too', async () => {
    vi.stubGlobal('navigator', { language: 'pt-BR' })
    const { api, calls } = recording(200, {})
    await api.sendMessage('c1', { client_id: 'k', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null })
    await api.sendPoll('c1', 'k2', { question: 'Où ?', options: ['Ici', 'Là'], multiple: false, anonymous: false, allow_add: false, closes_at: null })
    expect(calls.map((c) => c.path)).toEqual(['/conversations/c1/messages', '/conversations/c1/messages'])
    expect(JSON.parse(calls[0].init.body as string)).toEqual({ client_id: 'k', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null, locale: 'pt-BR' })
    expect(JSON.parse(calls[1].init.body as string).locale).toBe('pt-BR')
  })

  it('leaves locale out when the browser gives none', async () => {
    vi.stubGlobal('navigator', { language: '' })
    const { api, calls } = recording(200, {})
    await api.sendMessage('c1', { client_id: 'k', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null })
    expect('locale' in JSON.parse(calls[0].init.body as string)).toBe(false)
  })

  it('waits for the AI longer than an ordinary request', async () => {
    vi.useFakeTimers()
    try {
      const api = new Api((_path, init) => new Promise((_resolve, reject) => init?.signal?.addEventListener('abort', () => reject(init.signal!.reason))))
      const translation = api.sendMessage('c1', { client_id: 'k', kind: 'text', body: '/traduire anglais Salut', media_id: null, reply_to_id: null }).catch((e) => e)
      const ordinary = api.sendMessage('c1', { client_id: 'l', kind: 'text', body: 'Salut', media_id: null, reply_to_id: null }).catch((e) => e)
      await vi.advanceTimersByTimeAsync(REQUEST_TIMEOUT_MS)
      expect((await ordinary).code).toBe('timeout')
      let settled = false
      void translation.then(() => (settled = true))
      await vi.advanceTimersByTimeAsync(0)
      expect(settled).toBe(false)
      await vi.advanceTimersByTimeAsync(TRANSLATION_TIMEOUT_MS)
      expect((await translation).code).toBe('timeout')
    } finally {
      vi.useRealTimers()
    }
  })
})

describe('Api private translation', () => {
  afterEach(() => vi.unstubAllGlobals())

  it('posts the language and the browser locale', async () => {
    vi.stubGlobal('navigator', { language: 'fr-FR' })
    const answer = { message_id: 'm1', to: 'fr', from: 'en', label: '🌐 Traduit de l\'anglais', text: 'On se voit samedi ?' }
    const { api, calls } = recording(200, answer)
    expect(await api.translateMessage('m1', { lang: 'es' })).toEqual(answer)
    expect(calls[0].path).toBe('/messages/m1/translation')
    expect(calls[0].init.method).toBe('POST')
    expect(JSON.parse(calls[0].init.body as string)).toEqual({ lang: 'es', locale: 'fr-FR' })
    await api.translateMessage('m1')
    expect(JSON.parse(calls[1].init.body as string)).toEqual({ lang: null, locale: 'fr-FR' })
  })

  it('waits for the AI as long as a « /traduire »', async () => {
    vi.useFakeTimers()
    try {
      const api = new Api((_path, init) => new Promise((_resolve, reject) => init?.signal?.addEventListener('abort', () => reject(init.signal!.reason))))
      let settled = false
      const translation = api.translateMessage('m1').catch((e) => e).finally(() => (settled = true))
      await vi.advanceTimersByTimeAsync(REQUEST_TIMEOUT_MS)
      expect(settled).toBe(false)
      await vi.advanceTimersByTimeAsync(TRANSLATION_TIMEOUT_MS)
      expect((await translation).code).toBe('timeout')
    } finally {
      vi.useRealTimers()
    }
  })

  it('reads the languages once', async () => {
    const { api, calls } = recording(200, [{ code: 'fr', name: 'français' }])
    expect(await api.translationLanguages()).toEqual([{ code: 'fr', name: 'français' }])
    expect(await api.translationLanguages()).toEqual([{ code: 'fr', name: 'français' }])
    expect(calls.map((c) => c.path)).toEqual(['/translation/languages'])
  })

  it('asks again for the languages after a failure', async () => {
    const { api, calls } = recording(503, { error: { code: 'internal', message: 'down' } })
    await expect(api.translationLanguages()).rejects.toBeInstanceOf(ApiError)
    await expect(api.translationLanguages()).rejects.toBeInstanceOf(ApiError)
    expect(calls.length).toBe(2)
  })
})

describe('Api report, block and terms (#3)', () => {
  it('sends the sign-up with accepted_terms, then the report, the block and the terms routes', async () => {
    const { api, calls } = recording(204)
    await api.reportMessage('m1', 'Insultes')
    await api.reportMessage('m1', null)
    await api.blockUser('max')
    await api.unblockUser('max')
    await api.acceptTerms()
    expect(calls.map((c) => [c.init.method, c.path, c.init.body ?? null])).toEqual([
      ['POST', '/messages/m1/report', JSON.stringify({ reason: 'Insultes' })],
      ['POST', '/messages/m1/report', JSON.stringify({ reason: null })],
      ['PUT', '/users/max/block', null],
      ['DELETE', '/users/max/block', null],
      ['PUT', '/users/me/terms', null],
    ])
    expect(calls.every((c) => (c.init.headers as Record<string, string>)['X-Bije-Client'] === 'web')).toBe(true)
    const signUp = recording(200, { user: {}, device_id: 'd' })
    await signUp.api.register('code', 'Léa', 'motdepasse', 'Firefox', true)
    expect(JSON.parse(signUp.calls[0].init.body as string)).toEqual({ invite_code: 'code', display_name: 'Léa', password: 'motdepasse', device_name: 'Firefox', accepted_terms: true })
  })
})

describe('Serveur en un clic', () => {
  it('GET /auth/setup, without the web header', async () => {
    const { api, calls } = recording(200, { needs_first_account: true, setup_code: false })
    expect(await api.authSetup()).toEqual({ needs_first_account: true, setup_code: false })
    expect(calls[0].path).toBe('/auth/setup')
    expect(calls[0].init.method).toBe('GET')
  })

  it('POST /invites with the sign-ups, GET /invites, DELETE /invites/{code}', async () => {
    const created = recording(201, { code: 'abc', link: 'https://x/invite/abc', uses_left: 10, expires_at: '2027-01-03T09:15:00Z', created_at: '2026-12-27T09:15:00Z' })
    expect((await created.api.createInvite(10)).code).toBe('abc')
    expect(created.calls[0].path).toBe('/invites')
    expect(created.calls[0].init.method).toBe('POST')
    expect((created.calls[0].init.headers as Record<string, string>)['X-Bije-Client']).toBe('web')
    expect(JSON.parse(created.calls[0].init.body as string)).toEqual({ uses: 10 })
    const listed = recording(200, { invites: [] })
    expect(await listed.api.invites()).toEqual({ invites: [] })
    expect(listed.calls[0].path).toBe('/invites')
    const revoked = recording(204)
    await revoked.api.revokeInvite('a b')
    expect(revoked.calls[0].path).toBe('/invites/a%20b')
    expect(revoked.calls[0].init.method).toBe('DELETE')
  })
})
