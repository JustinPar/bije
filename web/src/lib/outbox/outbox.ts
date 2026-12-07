// Sends waiting for the server, in order (research §8, same rules as the iPhone): a photo, a voice
// message, a file or a video is uploaded once and keeps its media id; a refusal (4xx other than 401, 408, 429)
// marks the send failed and lets the next one go; any other error stops the drain with the queue intact. There is
// no timer: the caller flushes after a sync, a reconnection or a new send. The session keeps the queue in
// the browser (`store/cache.ts`, #70): a reload sends again what was waiting.

import { ApiError } from '../api/client'
import { DEFAULT_FILE_NAME } from '../logic/file'
import { isTranslation } from '../logic/slashCommands'
import { uploadPercent } from '../logic/video'
import type { GifItem, Message, MessageFile, MessageImage, Upload, Uuid } from '../api/types'

export interface OutboxApi {
  sendMessage(conversationId: Uuid, send: { client_id: string; kind: OutboxKind; body: string | null; media_id: Uuid | null; reply_to_id: Uuid | null }): Promise<Message>
  upload(file: Blob, purpose?: 'message' | 'voice' | 'file', fileName?: string): Promise<Upload>
  uploadVideo(video: Blob, poster: Blob | null, onProgress?: (sent: number, total: number) => void): Promise<Upload>
  uploadGif(gifId: string): Promise<Upload>
}

export type OutboxKind = 'text' | 'image' | 'voice' | 'file' | 'video'

export interface OutboxItem {
  client_id: string
  conversation_id: Uuid
  kind: OutboxKind
  body: string
  reply_to_id: Uuid | null
  status: 'pending' | 'failed'
  created_at: string
  /** The photo to upload, until it has a media id. */
  jpeg: Blob | null
  /** The m4a of a voice message (#14), until it has a media id. */
  audio: Blob | null
  /** The take's or the video's length, shown by the pending bubble (null: a video the browser could not read). */
  duration_ms: number | null
  /** The bytes of a file message or of a video, until it has a media id. */
  attachment: Blob | null
  /** The file's name, size and type, shown by the pending bubble. */
  file: MessageFile | null
  media_id: Uuid | null
  /** A GIF of the panel (#13), uploaded by its Klipy id; its preview shows meanwhile. */
  gif_id?: string | null
  /** The pending bubble's size and `animated` (#13): an own GIF or one of the panel. */
  image?: MessageImage | null
  /** A video's poster (JPEG), uploaded with it and kept for the pending bubble; null when the browser could not make one. */
  poster?: Blob | null
  /** A video's display size, for the pending bubble (0 when unknown). */
  video?: { width: number; height: number } | null
}

export class Outbox {
  items: OutboxItem[] = []
  private draining: Promise<void> | null = null
  private again = false

  constructor(
    private api: OutboxApi,
    /** The server's message for a send that went through. */
    private deliver: (message: Message) => void,
    private onChange: (items: OutboxItem[]) => void = () => {},
    /** A send the server refused for good, already marked failed (a « / » command's usage error, #267). */
    private onRefused: (item: OutboxItem, error: ApiError) => void = () => {},
    /** How much of a video has left (#355), 0 to 100, for its pending bubble; null once the upload is over (sent,
     *  failed or cut): the bubble waits again. Kept in memory only: a retry starts again from 0. */
    private onProgress: (clientId: string, percent: number | null) => void = () => {},
  ) {}

  sendText(conversationId: Uuid, text: string, replyTo: Uuid | null): Promise<void> {
    const body = text.trim()
    if (!body) return Promise.resolve()
    this.enqueue({ conversation_id: conversationId, kind: 'text', body, reply_to_id: replyTo, jpeg: null, audio: null, duration_ms: null, attachment: null, file: null })
    return this.flush()
  }

  sendPhoto(conversationId: Uuid, jpeg: Blob, caption: string, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'image', body: caption.trim(), reply_to_id: replyTo, jpeg, audio: null, duration_ms: null, attachment: null, file: null })
    return this.flush()
  }

  /** An own animated GIF or WebP (#13), uploaded as is like a photo. */
  sendAnimated(conversationId: Uuid, bytes: Blob, info: { mime: string; width: number; height: number }, caption: string, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'image', body: caption.trim(), reply_to_id: replyTo, jpeg: bytes, audio: null, duration_ms: null, attachment: null, file: null,
      image: { mime: info.mime, width: info.width, height: info.height, animated: true } })
    return this.flush()
  }

  /** A GIF touched in the panel (#13): no bytes, no caption. */
  sendGif(conversationId: Uuid, gif: GifItem, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'image', body: '', reply_to_id: replyTo, jpeg: null, audio: null, duration_ms: null, attachment: null, file: null,
      gif_id: gif.id, image: { mime: 'image/webp', width: gif.width, height: gif.height, animated: true } })
    return this.flush()
  }

  sendVoice(conversationId: Uuid, audio: Blob, durationMs: number, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'voice', body: '', reply_to_id: replyTo, jpeg: null, audio, duration_ms: durationMs, attachment: null, file: null })
    return this.flush()
  }

  /** Any file, sent as it is under its name; the text is its caption. */
  sendFile(conversationId: Uuid, file: File, caption: string, replyTo: Uuid | null): Promise<void> {
    const shown = { name: file.name || DEFAULT_FILE_NAME, size: file.size, mime: file.type || 'application/octet-stream' }
    this.enqueue({ conversation_id: conversationId, kind: 'file', body: caption.trim(), reply_to_id: replyTo, jpeg: null, audio: null, duration_ms: null, attachment: file, file: shown })
    return this.flush()
  }

  /** A video sent as it is (docs/superpowers/specs/2026-11-12-video-messages-design.md), with the poster the browser
   *  made and the length and size it read (null and 0 when it could not); the text is its caption. */
  sendVideo(conversationId: Uuid, video: Blob, poster: Blob | null, info: { duration_ms: number | null; width: number; height: number }, caption: string, replyTo: Uuid | null): Promise<void> {
    this.enqueue({ conversation_id: conversationId, kind: 'video', body: caption.trim(), reply_to_id: replyTo, jpeg: null, audio: null, duration_ms: info.duration_ms, attachment: video, file: null,
      poster, video: { width: info.width, height: info.height } })
    return this.flush()
  }

  retry(clientId: string): Promise<void> {
    const item = this.items.find((i) => i.client_id === clientId)
    if (!item) return Promise.resolve()
    this.update([...this.items.filter((i) => i !== item), { ...item, status: 'pending' }])
    return this.flush()
  }

  /** The sends kept by the browser before a reload (#70), ahead of any made since; the next flush sends them. */
  restore(items: OutboxItem[]): void {
    const known = new Set(this.items.map((i) => i.client_id))
    this.update([...items.filter((i) => !known.has(i.client_id)), ...this.items])
  }

  discard(clientId: string): void {
    this.update(this.items.filter((i) => i.client_id !== clientId))
  }

  flush(): Promise<void> {
    if (this.draining) {
      this.again = true
      return this.draining
    }
    this.draining = this.drainLoop().finally(() => {
      this.draining = null
    })
    return this.draining
  }

  private enqueue(item: Omit<OutboxItem, 'client_id' | 'status' | 'created_at' | 'media_id'>): void {
    this.update([...this.items, { ...item, client_id: crypto.randomUUID().toLowerCase(), status: 'pending', created_at: new Date().toISOString(), media_id: null }])
  }

  private async drainLoop(): Promise<void> {
    do {
      this.again = false
      await this.drain()
    } while (this.again)
  }

  private async drain(): Promise<void> {
    for (;;) {
      const item = this.items.find((i) => i.status === 'pending')
      if (!item) return
      try {
        let mediaId = item.media_id
        if (item.kind === 'image' && !mediaId) {
          mediaId = (item.gif_id ? await this.api.uploadGif(item.gif_id) : await this.api.upload(item.jpeg!, 'message', item.image?.animated ? animatedFileName(item.image.mime) : undefined)).id
          this.replace(item.client_id, { media_id: mediaId, jpeg: null })
        }
        if (item.kind === 'voice' && !mediaId) {
          mediaId = (await this.api.upload(item.audio!, 'voice')).id
          this.replace(item.client_id, { media_id: mediaId, audio: null })
        }
        if (item.kind === 'file' && !mediaId) {
          mediaId = (await this.api.upload(item.attachment!, 'file', item.file!.name)).id
          this.replace(item.client_id, { media_id: mediaId, attachment: null })
        }
        if (item.kind === 'video' && !mediaId) {
          let shown: number | null = null
          try {
            mediaId = (await this.api.uploadVideo(item.attachment!, item.poster ?? null, (sent, total) => {
              const percent = uploadPercent(sent, total)
              if (percent === shown) return
              shown = percent
              this.onProgress(item.client_id, percent)
            })).id
          } finally {
            if (shown !== null) this.onProgress(item.client_id, null)
          }
          // The poster stays for the pending bubble until the server's message replaces it.
          this.replace(item.client_id, { media_id: mediaId, attachment: null })
        }
        const message = await this.api.sendMessage(item.conversation_id, {
          client_id: item.client_id,
          kind: item.kind,
          body: item.body || (item.kind === 'text' ? null : ''),
          media_id: mediaId,
          reply_to_id: item.reply_to_id,
        })
        this.update(this.items.filter((i) => i.client_id !== item.client_id))
        this.deliver(message)
      } catch (error) {
        if (!isDefinitive(error, !!item.gif_id && !item.media_id, item.kind === 'text' && isTranslation(item.body))) return
        this.replace(item.client_id, { status: 'failed' })
        this.onRefused({ ...item, status: 'failed' }, error as ApiError)
      }
    }
  }

  private replace(clientId: string, change: Partial<OutboxItem>): void {
    this.update(this.items.map((i) => (i.client_id === clientId ? { ...i, ...change } : i)))
  }

  private update(items: OutboxItem[]): void {
    this.items = items
    this.onChange(items)
  }
}

/** The multipart file name of an own animated image: it matches its type (#13). */
function animatedFileName(mime: string): string {
  return mime === 'image/webp' ? 'photo.webp' : 'photo.gif'
}

/** A 4xx other than 401, 408 and 429 is final; so is a Klipy GIF the server cannot fetch (503 `gifs_unavailable`),
 * so the queue moves on and « Réessayer » stays on the bubble (#13), and a « /traduire » the AI cannot make (503
 * `ai_unavailable`, any 504): nothing was stored, the text goes back to the field. */
function isDefinitive(error: unknown, gif = false, translation = false): boolean {
  if (!(error instanceof ApiError)) return false
  if (gif && error.status === 503 && error.code === 'gifs_unavailable') return true
  // Any 504, even without the server's body (cut by a proxy): sending it again would ask the AI again, in a loop.
  if (translation && ((error.status === 503 && error.code === 'ai_unavailable') || error.status === 504)) return true
  return error.status >= 400 && error.status < 500 && ![401, 408, 429].includes(error.status)
}
