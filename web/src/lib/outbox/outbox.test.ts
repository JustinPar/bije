import { describe, expect, it } from 'vitest'
import { Outbox, type OutboxApi } from './outbox'
import { ApiError } from '../api/client'
import type { Message } from '../api/types'

type Send = { client_id: string; kind: 'text' | 'image' | 'voice' | 'file' | 'video'; body: string | null; media_id: string | null; reply_to_id: string | null }

function serverMessage(conversation_id: string, send: Send): Message {
  return { id: `id-${send.client_id}`, conversation_id, seq: 1, author_id: 'me', kind: send.kind, body: send.body ?? '', media_id: send.media_id,
    reply_to_id: send.reply_to_id, client_id: send.client_id, created_at: '', edited_at: null, deleted_at: null }
}

/** Answers in order: null = success, an ApiError = that failure. Then success forever. */
function fakeApi(failures: (ApiError | null)[] = []) {
  const calls: (Send & { conversation: string })[] = []
  let uploads = 0
  const purposes: string[] = []
  const names: (string | undefined)[] = []
  const gifUploads: string[] = []
  const videos: { video: Blob; poster: Blob | null }[] = []
  const api: OutboxApi = {
    async sendMessage(conversation, send) {
      calls.push({ conversation, ...send })
      const failure = failures.shift()
      if (failure) throw failure
      return serverMessage(conversation, send)
    },
    async upload(_file: Blob, purpose: 'message' | 'voice' | 'file' = 'message', fileName?: string) {
      uploads++
      purposes.push(purpose)
      names.push(fileName)
      return { id: 'media-1', width: 1, height: 1, size: 1, mime: purpose === 'voice' ? 'audio/mp4' : 'image/jpeg' }
    },
    async uploadVideo(video: Blob, poster: Blob | null) {
      uploads++
      purposes.push('video')
      videos.push({ video, poster })
      return { id: 'media-video', width: 720, height: 1280, size: video.size, mime: 'video/mp4', duration_ms: 42_000, file_name: null }
    },
    async uploadGif(gifId: string) {
      gifUploads.push(gifId)
      if (gifId === 'inconnu') throw new ApiError(404, 'not_found', 'unknown gif')
      return { id: 'media-gif', width: 498, height: 280, size: 1, mime: 'image/webp' }
    },
  }
  return { api, calls, uploads: () => uploads, purposes, names, gifUploads, videos }
}

const offline = () => new ApiError(0, 'network', 'offline')

describe('Outbox (research §8)', () => {
  it('shows the send at once, then hands the server message over', async () => {
    const { api } = fakeApi()
    const delivered: Message[] = []
    const outbox = new Outbox(api, (m) => delivered.push(m))
    const sending = outbox.sendText('g', '  Salut  ', null)
    expect(outbox.items.map((i) => [i.body, i.status])).toEqual([['Salut', 'pending']])
    expect(outbox.items[0].client_id).toMatch(/^[0-9a-f-]{36}$/)
    await sending
    expect(delivered.map((m) => m.body)).toEqual(['Salut'])
    expect(outbox.items).toEqual([])
  })

  it('a transient failure stops the drain and keeps the order; the retry reuses the client_id', async () => {
    const { api, calls } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendText('g', 'a', null)
    await outbox.sendText('g', 'b', null)
    expect(calls.map((c) => c.body)).toEqual(['a', 'a', 'b'])
    expect(calls[0].client_id).toBe(calls[1].client_id)
  })

  it('a server error waits, a refusal fails and lets the next one go', async () => {
    const { api, calls } = fakeApi([new ApiError(503, 'ai_unavailable', 'down')])
    const outbox = new Outbox(api, () => {})
    await outbox.sendText('g', 'a', null)
    expect(outbox.items[0].status).toBe('pending')

    const second = fakeApi([new ApiError(403, 'not_member', 'no')])
    const refused = new Outbox(second.api, () => {})
    await refused.sendText('g', 'a', null)
    await refused.sendText('g', 'b', null)
    expect(refused.items.map((i) => [i.body, i.status])).toEqual([['a', 'failed']])
    expect(second.calls.map((c) => c.body)).toEqual(['a', 'b'])
    expect(calls).toHaveLength(1)
  })

  it('reports a refusal, for a « / » command\'s usage error (#267)', async () => {
    const { api } = fakeApi([new ApiError(400, 'bad_request', 'usage')])
    const refusals: [string, string, number][] = []
    const outbox = new Outbox(api, () => {}, () => {}, (item, error) => refusals.push([item.body, item.status, error.status]))
    await outbox.sendText('g', '/rappel 2h', null)
    expect(refusals).toEqual([['/rappel 2h', 'failed', 400]])
  })

  it('a translation the AI cannot make (503, 504) fails for good and is reported; the next one goes', async () => {
    for (const failure of [new ApiError(503, 'ai_unavailable', 'down'), new ApiError(504, 'ai_timeout', 'slow')]) {
      const { api, calls } = fakeApi([failure])
      const refusals: [string, number][] = []
      const outbox = new Outbox(api, () => {}, () => {}, (item, error) => refusals.push([item.body, error.status]))
      await outbox.sendText('g', '/traduire anglais Salut', null)
      await outbox.sendText('g', 'b', null)
      expect(outbox.items.map((i) => [i.body, i.status])).toEqual([['/traduire anglais Salut', 'failed']])
      expect(refusals).toEqual([['/traduire anglais Salut', failure.status]])
      expect(calls.map((c) => c.body)).toEqual(['/traduire anglais Salut', 'b'])
    }
  })

  it('a translation that gets any 504, even without the server\'s body (a proxy), fails for good: no loop on the AI', async () => {
    const { api, calls } = fakeApi([new ApiError(504, 'internal', 'Gateway Timeout')])
    const refusals: [string, number][] = []
    const outbox = new Outbox(api, () => {}, () => {}, (item, error) => refusals.push([item.body, error.status]))
    await outbox.sendText('g', '/traduire anglais Salut', null)
    expect(outbox.items.map((i) => i.status)).toEqual(['failed'])
    expect(refusals).toEqual([['/traduire anglais Salut', 504]])
    expect(calls).toHaveLength(1)

    const ordinary = new Outbox(fakeApi([new ApiError(504, 'internal', 'Gateway Timeout')]).api, () => {})
    await ordinary.sendText('g', 'Salut', null)
    expect(ordinary.items[0].status).toBe('pending')
  })

  it('a refused translation in reply is reported with the message it answered', async () => {
    const { api } = fakeApi([new ApiError(503, 'ai_unavailable', 'down')])
    const refusals: [string, string | null][] = []
    const outbox = new Outbox(api, () => {}, () => {}, (item) => refusals.push([item.body, item.reply_to_id]))
    await outbox.sendText('g', '/traduire', 'm1')
    expect(refusals).toEqual([['/traduire', 'm1']])
  })

  it('401, 408 and 429 are not definitive', async () => {
    for (const status of [401, 408, 429]) {
      const { api } = fakeApi([new ApiError(status, 'x', 'x')])
      const outbox = new Outbox(api, () => {})
      await outbox.sendText('g', 'a', null)
      expect(outbox.items[0].status).toBe('pending')
    }
  })

  it('retry puts a failed send back at the end of the queue; discard drops it', async () => {
    const { api, calls } = fakeApi([new ApiError(400, 'bad_request', 'no')])
    const outbox = new Outbox(api, () => {})
    await outbox.sendText('g', 'a', null)
    await outbox.retry(outbox.items[0].client_id)
    expect(outbox.items).toEqual([])
    expect(calls).toHaveLength(2)

    const other = new Outbox(fakeApi([new ApiError(400, 'bad_request', 'no')]).api, () => {})
    await other.sendText('g', 'x', null)
    other.discard(other.items[0].client_id)
    expect(other.items).toEqual([])
  })

  it('a photo is uploaded once, then sent with its caption, even after a failure', async () => {
    const { api, calls, uploads } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendPhoto('g', new Blob(['jpeg']), 'Légende', 'm0')
    await outbox.flush()
    expect(uploads()).toBe(1)
    expect(calls.map((c) => [c.kind, c.media_id, c.body, c.reply_to_id])).toEqual([
      ['image', 'media-1', 'Légende', 'm0'],
      ['image', 'media-1', 'Légende', 'm0'],
    ])
  })

  it('a photo too large (413) fails for good', async () => {
    const api: OutboxApi = {
      sendMessage: async () => { throw new Error('not reached') },
      upload: async () => { throw new ApiError(413, 'media_too_large', 'big') },
      uploadVideo: async () => { throw new Error('not reached') },
      uploadGif: async () => { throw new Error('not reached') },
    }
    const outbox = new Outbox(api, () => {})
    await outbox.sendPhoto('g', new Blob(['x']), '', null)
    expect(outbox.items[0].status).toBe('failed')
  })

  it('a GIF answering 503 gifs_unavailable fails for good and the next text still leaves', async () => {
    const { api, calls } = fakeApi()
    const failing: OutboxApi = { ...api, uploadGif: async () => { throw new ApiError(503, 'gifs_unavailable', 'down') } }
    const outbox = new Outbox(failing, () => {})
    await outbox.sendGif('g', { id: 'g1', title: '', width: 1, height: 1 }, null)
    await outbox.sendText('g', 'après', null)
    expect(outbox.items.map((i) => i.status)).toEqual(['failed'])
    expect(calls.map((c) => c.body)).toEqual(['après'])
  })

  it('an own animated image is uploaded under a name matching its type', async () => {
    const { api, names } = fakeApi()
    const outbox = new Outbox(api, () => {})
    await outbox.sendAnimated('g', new Blob(['x']), { mime: 'image/gif', width: 1, height: 1 }, '', null)
    await outbox.sendAnimated('g', new Blob(['x']), { mime: 'image/webp', width: 1, height: 1 }, '', null)
    await outbox.sendPhoto('g', new Blob(['x']), '', null)
    expect(names).toEqual(['photo.gif', 'photo.webp', undefined])
  })

  it('an empty text is not queued', async () => {
    const { api, calls } = fakeApi()
    const outbox = new Outbox(api, () => {})
    await outbox.sendText('g', ' \n ', null)
    expect(outbox.items).toEqual([])
    expect(calls).toEqual([])
  })

  it('a flush asked during a drain runs once more', async () => {
    const { api, calls } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendText('g', 'a', null)
    await Promise.all([outbox.flush(), outbox.flush()])
    expect(calls.map((c) => c.body)).toEqual(['a', 'a'])
    expect(outbox.items).toEqual([])
  })

  it('a voice is uploaded as a voice, then sent with an empty body', async () => {
    const { api, calls, purposes } = fakeApi()
    const outbox = new Outbox(api, () => {})
    const sending = outbox.sendVoice('g', new Blob([new Uint8Array([1, 2, 3])], { type: 'audio/mp4' }), 4_200, null)
    expect(outbox.items[0]).toMatchObject({ kind: 'voice', duration_ms: 4_200, status: 'pending' })
    await sending
    expect(purposes).toEqual(['voice'])
    expect(calls[0]).toMatchObject({ kind: 'voice', body: '', media_id: 'media-1' })
  })

  it('a voice is uploaded once, even when its send has to wait', async () => {
    const { api, calls, uploads } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendVoice('g', new Blob([new Uint8Array([1])]), 2_000, null)
    expect(outbox.items[0].media_id).toBe('media-1')
    expect(outbox.items[0].audio).toBeNull()
    await outbox.flush()
    expect(uploads()).toBe(1)
    expect(calls.map((c) => c.media_id)).toEqual(['media-1', 'media-1'])
  })

  it('a file is uploaded once under its name, then sent with its caption', async () => {
    const { api, calls, purposes, names, uploads } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    const file = new File(['%PDF-'], 'rapport.pdf', { type: 'application/pdf' })
    const sending = outbox.sendFile('g', file, '  Le compte rendu ', 'm0')
    expect(outbox.items[0]).toMatchObject({ kind: 'file', body: 'Le compte rendu', status: 'pending', file: { name: 'rapport.pdf', size: 5, mime: 'application/pdf' } })
    await sending
    expect(outbox.items[0].media_id).toBe('media-1')
    expect(outbox.items[0].attachment).toBeNull()
    await outbox.flush()
    expect(uploads()).toBe(1)
    expect(purposes).toEqual(['file'])
    expect(names).toEqual(['rapport.pdf'])
    expect(calls.map((c) => [c.kind, c.media_id, c.body, c.reply_to_id])).toEqual([
      ['file', 'media-1', 'Le compte rendu', 'm0'],
      ['file', 'media-1', 'Le compte rendu', 'm0'],
    ])
  })

  it('a file without caption or type is sent with an empty body', async () => {
    const { api, calls } = fakeApi()
    const outbox = new Outbox(api, () => {})
    const sending = outbox.sendFile('g', new File(['x'], 'notes'), '', null)
    expect(outbox.items[0].file).toEqual({ name: 'notes', size: 1, mime: 'application/octet-stream' })
    await sending
    expect(calls[0]).toMatchObject({ kind: 'file', body: '' })
  })

  it('a video is uploaded once with its poster, then sent with its caption; the poster stays for the bubble', async () => {
    const { api, calls, purposes, uploads, videos } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    const video = new Blob([new Uint8Array([0, 0, 0, 24])], { type: 'video/mp4' })
    const poster = new Blob(['jpg'], { type: 'image/jpeg' })
    const sending = outbox.sendVideo('g', video, poster, { duration_ms: 42_000, width: 720, height: 1280 }, ' Jules ', 'm0')
    expect(outbox.items[0]).toMatchObject({ kind: 'video', body: 'Jules', duration_ms: 42_000, video: { width: 720, height: 1280 }, status: 'pending' })
    await sending
    expect(outbox.items[0].media_id).toBe('media-video')
    expect(outbox.items[0].attachment).toBeNull()
    expect(outbox.items[0].poster).toBe(poster)
    await outbox.flush()
    expect(uploads()).toBe(1)
    expect(purposes).toEqual(['video'])
    expect(videos).toEqual([{ video, poster }])
    expect(calls.map((c) => [c.kind, c.media_id, c.body, c.reply_to_id])).toEqual([
      ['video', 'media-video', 'Jules', 'm0'],
      ['video', 'media-video', 'Jules', 'm0'],
    ])
    expect(outbox.items).toEqual([])
  })

  it('a video the browser could not read leaves without a poster, with an empty caption', async () => {
    const { api, calls, videos } = fakeApi()
    const outbox = new Outbox(api, () => {})
    await outbox.sendVideo('g', new Blob(['x']), null, { duration_ms: null, width: 0, height: 0 }, '', null)
    expect(videos[0].poster).toBeNull()
    expect(calls[0]).toMatchObject({ kind: 'video', body: '', media_id: 'media-video' })
  })

  it('a video the server refuses fails, and the next send goes', async () => {
    const { api, calls } = fakeApi()
    const refusing: OutboxApi = { ...api, uploadVideo: async () => { throw new ApiError(400, 'video_too_long', 'videos last at most 5 minutes') } }
    const outbox = new Outbox(refusing, () => {})
    await outbox.sendVideo('g', new Blob(['x']), null, { duration_ms: null, width: 0, height: 0 }, '', null)
    await outbox.sendText('g', 'Après', null)
    expect(outbox.items.map((i) => [i.kind, i.status])).toEqual([['video', 'failed']])
    expect(calls.map((c) => c.body)).toEqual(['Après'])
  })

  it("tells how much of a video has left, once per percent, then waits again; a cut upload starts again from 0 (#355)", async () => {
    const { api } = fakeApi()
    let attempt = 0
    const sending: OutboxApi = {
      ...api,
      async uploadVideo(video, poster, onProgress) {
        attempt++
        onProgress?.(0, 8_000_000)
        onProgress?.(3_360_000, 8_000_000)
        onProgress?.(3_360_001, 8_000_000)
        if (attempt === 1) throw offline()
        onProgress?.(8_000_000, 8_000_000)
        return api.uploadVideo(video, poster)
      },
    }
    const shown: [string, number | null][] = []
    const outbox = new Outbox(sending, () => {}, () => {}, () => {}, (id, percent) => shown.push([id, percent]))
    await outbox.sendVideo('g', new Blob(['x']), null, { duration_ms: null, width: 0, height: 0 }, '', null)
    const id = outbox.items[0].client_id
    expect(shown).toEqual([[id, 0], [id, 42], [id, null]])
    expect(outbox.items[0].status).toBe('pending')
    await outbox.flush()
    expect(shown.slice(3)).toEqual([[id, 0], [id, 42], [id, 100], [id, null]])
    expect(outbox.items).toEqual([])
  })

  it('a GIF of the panel is uploaded by its id, once, with the reply', async () => {
    const { api, calls, uploads, gifUploads } = fakeApi([offline()])
    const outbox = new Outbox(api, () => {})
    await outbox.sendGif('g', { id: 'chat-qui-danse-7Hx2', title: 'Chat', width: 220, height: 124 }, 'm0')
    expect(outbox.items[0].image).toEqual({ mime: 'image/webp', width: 220, height: 124, animated: true })
    expect(outbox.items[0].gif_id).toBe('chat-qui-danse-7Hx2')
    await outbox.flush()
    expect(gifUploads).toEqual(['chat-qui-danse-7Hx2'])
    expect(uploads()).toBe(0)
    expect(calls.map((c) => [c.kind, c.media_id, c.body, c.reply_to_id])).toEqual([
      ['image', 'media-gif', '', 'm0'],
      ['image', 'media-gif', '', 'm0'],
    ])
  })

  it('an unknown GIF fails for good', async () => {
    const { api } = fakeApi()
    const outbox = new Outbox(api, () => {})
    await outbox.sendGif('g', { id: 'inconnu', title: '', width: 1, height: 1 }, null)
    expect(outbox.items[0].status).toBe('failed')
  })

  it('an own animated GIF is uploaded as is, with its image', async () => {
    const { api, purposes, calls } = fakeApi()
    const outbox = new Outbox(api, () => {})
    const blob = new Blob([new Uint8Array([0x47, 0x49, 0x46])], { type: 'image/gif' })
    await outbox.sendAnimated('g', blob, { mime: 'image/gif', width: 4, height: 4 }, ' Danse ', null)
    expect(purposes).toEqual(['message'])
    expect(calls.map((c) => [c.kind, c.media_id, c.body])).toEqual([['image', 'media-1', 'Danse']])
    expect(outbox.items).toHaveLength(0)
  })
})
