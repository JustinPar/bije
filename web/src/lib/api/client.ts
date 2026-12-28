// HTTP calls to the server, on the same origin: the session cookie travels on its own. Every
// request that changes something carries `X-Bije-Client: web`, which the server requires of a
// cookie session (protection against requests forged by another site).
//
// Every call goes through `call`, typed by `schema.d.ts` (generated from the server's OpenAPI description): a path,
// a method, a parameter or a body field the server does not have is a type error, and so is an answer that does
// not fit the type a method promises.

import type { PathsWithMethod, SuccessResponse } from 'openapi-typescript-helpers'
import type { components, paths } from './schema'
import type { AiMemory, AiSettings, AiSettingsRequest, AiTest, AskAnswer, AuthSetup, Me, ServerInfo, Invite, InviteList, Bijou, BijouEdit, BijouDraft, BijouPage, BijouStatus, BijouSuggestion, CalendarFeed, Conversation, ConversationWithMembers, Device, GifPage, Leaderboard, Message, MessagesPage, MyStats, NewBijou, NewPoll, PrivateTranslationResp, PublicConversation, PublicConversations, QuickReactions, Reminder, SearchPage, SettingsChanges, SettingsResp, SharedPage, SharedTab, SlashCommand, StatsPeriod, SummaryResp, SyncResponse, Timestamp, TranslationLanguage, Upload, User, Uuid, Visibility, WebPushKey, WebSession } from './types'
import { isTranslation } from '../logic/slashCommands'

export class ApiError extends Error {
  constructor(public status: number, public code: string, message: string) {
    super(message)
  }
}

type Fetch = typeof fetch

/**
 * How long a request may take before it fails like a network error (status 0, code `timeout`, #310): without it, a
 * request lost during a sleep or a network change never ends, and the sync waiting on it never runs again.
 * An ordinary call answers in well under a second; 30 s leaves a slow connection and a big snapshot time.
 */
export const REQUEST_TIMEOUT_MS = 30_000
/** The first full sync (`since=0`) carries the whole snapshot: twice the time. */
export const FIRST_SYNC_TIMEOUT_MS = 60_000
/** `/media`, at most: a 25 MB file over a slow upload (about 0.4 Mbit/s) still goes through. */
export const UPLOAD_MAX_TIMEOUT_MS = 600_000
/** The slowest upload speed waited for (about 0.3 Mbit/s), in bytes per millisecond. */
const UPLOAD_MIN_BYTES_PER_MS = 40

/**
 * `/media`: 30 s plus the time to send the file at 40 KB/s, 10 minutes at most. The outbox sends one item at a time,
 * so a stalled small upload must give up quickly rather than hold everything behind it.
 */
export function uploadTimeoutMs(bytes: number, max = UPLOAD_MAX_TIMEOUT_MS): number {
  return Math.min(REQUEST_TIMEOUT_MS + Math.floor(bytes / UPLOAD_MIN_BYTES_PER_MS), max)
}
/** A video (100 MB at most) at the same slowest speed: 30 minutes at most. */
export const VIDEO_UPLOAD_MAX_TIMEOUT_MS = 1_800_000
/**
 * A « /traduire » or « /reecrire »: the server waits up to 60 s for a free slot (AI_QUEUE_TIMEOUT_SECS), then 120 s
 * for the AI (AI_TIMEOUT_SECS), before storing the message; 20 s of margin, like the summary.
 */
export const TRANSLATION_TIMEOUT_MS = 200_000
/** The AI summary: the server waits up to 60 s for a free slot, then 120 s for the AI (AI_*_TIMEOUT_SECS). */
export const SUMMARY_TIMEOUT_MS = 200_000
/** « Demander à l’IA »: two AI calls, each after waiting up to 60 s for a free slot and up to 120 s for the AI (360 s), and a margin. */
export const ASK_TIMEOUT_MS = 400_000

type Method = 'get' | 'post' | 'put' | 'patch' | 'delete'
type Operation<P extends keyof paths, M extends Method> = NonNullable<paths[P][M]>
/** `O[K]`, `undefined` included when `K` is optional; `never` when `O` has no `K`. */
type Field<O, K extends string> = K extends keyof O ? O[K] : never
/** `{ key: T }`, `{ key?: T }` when `T` may be absent, no `key` at all when there is nothing to send. */
type Part<T, Key extends string> = [NonNullable<T>] extends [never] ? { [K in Key]?: never } : undefined extends T ? { [K in Key]?: NonNullable<T> } : { [K in Key]: T }
type ContentOf<B> = B extends { content: infer C } ? C[keyof C] : never
/** The request body, `undefined` included when it is optional. */
type Body<O> = Field<O, 'requestBody'> extends infer B ? (undefined extends B ? ContentOf<NonNullable<B>> | undefined : ContentOf<B>) : never
type Parameters<O, In extends string> = Field<Field<O, 'parameters'>, In>
/** What a call sends: the path's parameters, the query, the body, as the server's description has them. */
type Init<O> = Part<Parameters<O, 'path'>, 'path'> & Part<Parameters<O, 'query'>, 'query'> & Part<Body<O>, 'body'>
type Responses<O> = Field<O, 'responses'> extends infer R extends Record<string | number, unknown> ? R : never
/** The body of the operation's success answers (`void` for a 204). */
type Answer<O> = [SuccessResponse<Responses<O>, `${string}/${string}`>] extends [never] ? void : SuccessResponse<Responses<O>, `${string}/${string}`>

type MediaUpload = components['schemas']['MediaUpload']

interface RequestOptions {
  /** A 401 means a wrong password, not a dead session. */
  checksPassword?: boolean
  /** The caller's own way to cancel (the GIF panel). */
  signal?: AbortSignal
  timeoutMs?: number
  /** Send the body as `multipart/form-data` (`POST /media`), its file part named so. */
  form?: { fileName: string }
}

/**
 * A signal that aborts after `ms`, or as soon as the caller's own does. Written by hand rather than with
 * `AbortSignal.timeout` and `AbortSignal.any` (Safari 17.4, Firefox 124): the timer can be cleared once answered.
 */
function deadline(ms: number, caller?: AbortSignal): { signal: AbortSignal; done: () => void } {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(new DOMException('request timed out', 'TimeoutError')), ms)
  const forward = () => controller.abort(caller?.reason)
  if (caller?.aborted) forward()
  else caller?.addEventListener('abort', forward, { once: true })
  return {
    signal: controller.signal,
    done: () => {
      clearTimeout(timer)
      caller?.removeEventListener('abort', forward)
    },
  }
}

/** The browser's language (`fr-FR`, `pt-BR`), left out when it gives none. */
function browserLocale(): string | undefined {
  return (typeof navigator !== 'undefined' && navigator.language) || undefined
}

export class Api {
  /** Called on a 401 from a signed-in call: the session died (logout from another device). */
  onUnauthorized: () => void = () => {}

  constructor(
    private fetcher: Fetch = (...args) => fetch(...args),
    /** A video's upload goes through `XMLHttpRequest`, the only way to follow its progress (#355); null where there
     *  is none (the tests), and the upload goes through `fetcher`. */
    private xhr: (() => XMLHttpRequest) | null = typeof XMLHttpRequest === 'undefined' ? null : () => new XMLHttpRequest(),
  ) {}

  private async request<T>(method: string, path: string, body?: unknown, options: RequestOptions = {}): Promise<T> {
    const headers: Record<string, string> = {}
    if (method !== 'GET') headers['X-Bije-Client'] = 'web'
    let payload: BodyInit | undefined
    if (body instanceof FormData) payload = body
    else if (body !== undefined) {
      headers['Content-Type'] = 'application/json'
      payload = JSON.stringify(body)
    }
    const timeoutMs = options.timeoutMs ?? REQUEST_TIMEOUT_MS
    const { signal, done } = deadline(timeoutMs, options.signal)
    const timedOut = () => signal.aborted && signal.reason instanceof DOMException && signal.reason.name === 'TimeoutError'
    let resp: Response
    let json: unknown
    try {
      resp = await this.fetcher(path, { method, headers, body: payload, credentials: 'same-origin', signal })
      // The deadline covers the body too: a stalled answer must not hang either.
      json = resp.status === 204 ? null : await resp.json().catch((e) => {
        if (signal.aborted) throw e
        return null
      })
    } catch {
      throw timedOut() ? new ApiError(0, 'timeout', 'request timed out') : new ApiError(0, 'network', 'network unreachable')
    } finally {
      done()
    }
    return this.settle<T>(path, resp.status, resp.statusText, json, options)
  }

  /** The server's answer: its JSON, or an `ApiError` (a 401 from a signed-in call ends the session). */
  private settle<T>(path: string, status: number, statusText: string, json: unknown, options: RequestOptions): T {
    if (status === 204) return undefined as T
    if (status < 200 || status > 299) {
      const error = (json as { error?: { code?: string; message?: string } } | null)?.error ?? {}
      if (status === 401 && !path.startsWith('/auth/web/') && !options.checksPassword) this.onUnauthorized()
      throw new ApiError(status, error.code ?? 'internal', error.message ?? statusText)
    }
    return json as T
  }

  /**
   * A form sent with `XMLHttpRequest`, which tells how many bytes have left (`fetch` does not), with the same headers,
   * deadline and errors as `request`. Same origin: the session cookie goes along.
   */
  private sendWithProgress<T>(path: string, form: FormData, timeoutMs: number, onProgress: (sent: number, total: number) => void): Promise<T> {
    return new Promise<T>((resolve, reject) => {
      const xhr = this.xhr!()
      xhr.open('POST', path)
      xhr.setRequestHeader('X-Bije-Client', 'web')
      xhr.timeout = timeoutMs
      xhr.upload.onprogress = (event) => onProgress(event.loaded, event.lengthComputable ? event.total : 0)
      xhr.onload = () => {
        let json: unknown = null
        try {
          json = xhr.status === 204 || !xhr.responseText ? null : JSON.parse(xhr.responseText)
        } catch {
          json = null
        }
        try {
          resolve(this.settle<T>(path, xhr.status, xhr.statusText, json, {}))
        } catch (error) {
          reject(error)
        }
      }
      xhr.ontimeout = () => reject(new ApiError(0, 'timeout', 'request timed out'))
      xhr.onerror = () => reject(new ApiError(0, 'network', 'network unreachable'))
      xhr.onabort = () => reject(new ApiError(0, 'network', 'network unreachable'))
      xhr.send(form)
    })
  }

  /**
   * `request`, typed by the server's description: `{name}` in the path takes `init.path.name` (URL-encoded), the
   * query is appended in the order given (null and absent values left out).
   */
  protected call<M extends Method, P extends PathsWithMethod<paths, M>>(
    method: M,
    path: P,
    init: Init<Operation<P, M>>,
    options: RequestOptions = {},
  ): Promise<Answer<Operation<P, M>>> {
    const { path: params, query, body } = init as { path?: Record<string, unknown>; query?: Record<string, unknown>; body?: unknown }
    let url = String(path).replace(/\{(\w+)\}/g, (_, name: string) => encodeURIComponent(String(params?.[name])))
    const pairs = Object.entries(query ?? {}).filter(([, value]) => value !== undefined && value !== null)
    if (pairs.length) url += '?' + pairs.map(([key, value]) => `${key}=${encodeURIComponent(String(value))}`).join('&')
    const { form, ...rest } = options
    const payload = form ? formOf(body as MediaUpload, form.fileName) : body
    return this.request(method.toUpperCase(), url, payload, rest)
  }

  session(): Promise<WebSession> { return this.call('get', '/auth/web/session', {}) }
  login(display_name: string, password: string, device_name: string): Promise<WebSession> {
    return this.call('post', '/auth/web/login', { body: { display_name, password, device_name } })
  }
  /** `accepted_terms`: the box « J'accepte les conditions d'utilisation » was ticked (#3). */
  register(invite_code: string, display_name: string, password: string, device_name: string, accepted_terms: boolean): Promise<WebSession> {
    return this.call('post', '/auth/web/register', { body: { invite_code, display_name, password, device_name, accepted_terms } })
  }
  /** Whether the server waits for its first account, and whether a setup code is set (public); 404 from an older server. */
  authSetup(): Promise<AuthSetup> { return this.call('get', '/auth/setup', {}) }
  /** The server's name, short name, colour and icon (public); 404 from an older server. */
  serverInfo(): Promise<ServerInfo> { return this.call('get', '/server/info', {}) }
  /** Me, with what only I see (`server_admin`). An older server answers 405. */
  me(): Promise<Me> { return this.call('get', '/users/me', {}) }
  /** « Mon serveur » (the administrator; 403 `forbidden` otherwise, 400 out of the rules). Absent: unchanged. */
  updateServerInfo(changes: { name?: string; short_name?: string; color?: string | null }): Promise<ServerInfo> {
    return this.call('patch', '/server/info', { body: changes })
  }
  /** The server's icon: an image first uploaded with `purpose=avatar`. */
  setServerIcon(mediaId: Uuid): Promise<ServerInfo> { return this.call('put', '/server/icon', { body: { media_id: mediaId } }) }
  removeServerIcon(): Promise<ServerInfo> { return this.call('delete', '/server/icon', {}) }
  /** « L'IA du serveur » (the administrator): 403 `forbidden` otherwise, 404 from an older server. Never the key. */
  serverAi(): Promise<AiSettings> { return this.call('get', '/server/ai', {}) }
  setServerAi(settings: AiSettingsRequest): Promise<AiSettings> { return this.call('put', '/server/ai', { body: settings }) }
  /** Back to the server's variables. */
  resetServerAi(): Promise<AiSettings> { return this.call('delete', '/server/ai', {}) }
  /** Asks the provider for one word, saving nothing. As slow as an answer. */
  testServerAi(settings: AiSettingsRequest): Promise<AiTest> {
    return this.call('post', '/server/ai/test', { body: settings }, { timeoutMs: ASK_TIMEOUT_MS })
  }
  /** A new invitation link (`uses` sign-ups, valid 7 days); 400 `bad_request` past 20 running, 404 from an older server. */
  createInvite(uses: number): Promise<Invite> { return this.call('post', '/invites', { body: { uses } }) }
  /** My running invitations, the most recent first. */
  invites(): Promise<InviteList> { return this.call('get', '/invites', {}) }
  /** Withdraws one of my invitations. 204; 404 `not_found` when it is gone or not mine. */
  revokeInvite(code: string): Promise<void> { return this.call('delete', '/invites/{code}', { path: { code } }) }
  /** Accepts the terms of use, once for the account (#3). 204. */
  acceptTerms(): Promise<void> { return this.call('put', '/users/me/terms', {}) }
  /** Reports a message to the server's operator (#3); `reason` up to 500 characters. 204; 400, 403 `not_member`, 404. */
  reportMessage(messageId: Uuid, reason: string | null): Promise<void> {
    return this.call('post', '/messages/{id}/report', { path: { id: messageId }, body: { reason } })
  }
  /** Blocks a person (#3), idempotent. 204; 400 for me or an account that is not a person. */
  blockUser(userId: Uuid): Promise<void> { return this.call('put', '/users/{id}/block', { path: { id: userId } }) }
  unblockUser(userId: Uuid): Promise<void> { return this.call('delete', '/users/{id}/block', { path: { id: userId } }) }
  logout(): Promise<void> { return this.call('post', '/auth/logout', {}) }
  /** Deletes my account for good (#86); 401 `invalid_credentials` on a wrong password. */
  deleteAccount(password: string): Promise<void> { return this.call('delete', '/users/me', { body: { password } }, { checksPassword: true }) }
  /** The server's VAPID key (#70); 503 `web_push_unavailable` when it has none. */
  webPushKey(): Promise<WebPushKey> { return this.call('get', '/devices/web-push-key', {}) }
  /** This browser's push subscription (`PushSubscription.toJSON()`) for this device. */
  setWebPush(subscription: PushSubscriptionJSON): Promise<void> {
    return this.call('post', '/devices/push-token', { body: { web_push: subscription } })
  }

  sync(since: number): Promise<SyncResponse> {
    return this.call('get', '/sync', { query: { since } }, { timeoutMs: since === 0 ? FIRST_SYNC_TIMEOUT_MS : REQUEST_TIMEOUT_MS })
  }
  history(conversationId: Uuid, before: number, limit = 50): Promise<MessagesPage> {
    return this.call('get', '/conversations/{id}/messages', { path: { id: conversationId }, query: { before, limit } })
  }
  /** « Médias, liens et fichiers »: the whole history's, newest first, from `before` (a seq) down. */
  shared(conversationId: Uuid, tab: SharedTab, before?: number, limit = 50): Promise<SharedPage> {
    return this.call('get', '/conversations/{id}/shared', { path: { id: conversationId }, query: { tab, before, limit } })
  }
  /**
   * Message search (#31), the whole history's, newest first: every conversation of mine, or one. `before`: the previous
   * page's `next_before`. 404 from a server older than it, 429 past 60 searches a minute.
   */
  searchMessages(query: string, options: { conversationId?: Uuid; includeBijoux?: boolean; before?: Uuid | null; limit?: number; signal?: AbortSignal } = {}): Promise<SearchPage> {
    return this.call('get', '/search/messages', {
      query: {
        q: query,
        conversation_id: options.conversationId || undefined,
        // The discussions of the Bijoux born in that conversation too (spec 2026-11-20); an older server ignores it.
        include_bijoux: options.conversationId && options.includeBijoux ? true : undefined,
        before: options.before || undefined,
        limit: options.limit,
      },
    }, { signal: options.signal })
  }
  /**
   * « Demander à l'IA »: a question on all my conversations, or one, answered for me alone. Slow (up to 5 minutes).
   * 404 from a server older than it.
   */
  askAi(question: string, conversationId: Uuid | null = null, signal?: AbortSignal): Promise<AskAnswer> {
    return this.call('post', '/search/ask', { body: { question, conversation_id: conversationId } }, { timeoutMs: ASK_TIMEOUT_MS, signal })
  }
  /** The « / » commands (#267); 404 from an older server. */
  commands(): Promise<SlashCommand[]> { return this.call('get', '/commands', {}) }
  /** « /rappel … » or « /rappelperso … » as typed (#285): no message is created. */
  scheduleReminder(conversationId: Uuid, clientId: string, text: string, replyToId: Uuid | null): Promise<Reminder> {
    return this.call('post', '/conversations/{id}/reminders', { path: { id: conversationId }, body: { client_id: clientId, text, reply_to_id: replyToId } })
  }
  myReminders(): Promise<Reminder[]> { return this.call('get', '/me/reminders', {}) }
  cancelReminder(id: Uuid): Promise<void> { return this.call('delete', '/reminders/{id}', { path: { id } }) }
  bijouDraft(text: string): Promise<BijouDraft> { return this.call('post', '/commands/bijou-draft', { body: { text } }) }
  quickReactions(): Promise<QuickReactions> { return this.call('get', '/quick-reactions', {}) }
  /** 404 from a server older than the settings. */
  settings(): Promise<SettingsResp> { return this.call('get', '/settings', {}) }

  /** With the browser's language (`locale`): « /traduire » in reply, without a language, translates into it. */
  sendMessage(conversationId: Uuid, send: { client_id: string; kind: 'text' | 'image' | 'voice' | 'file' | 'video'; body: string | null; media_id: Uuid | null; reply_to_id: Uuid | null }): Promise<Message> {
    const translation = send.kind === 'text' && !!send.body && isTranslation(send.body)
    return this.call('post', '/conversations/{id}/messages', { path: { id: conversationId }, body: { ...send, locale: browserLocale() } },
      translation ? { timeoutMs: TRANSLATION_TIMEOUT_MS } : {})
  }
  /** « Traduire » from the message's menu: for me alone, nothing posted. `lang` a code or a name of the list; without it,
   * the browser's language. As slow as a « /traduire ». */
  translateMessage(messageId: Uuid, options: { lang?: string | null } = {}): Promise<PrivateTranslationResp> {
    return this.call('post', '/messages/{id}/translation', { path: { id: messageId }, body: { lang: options.lang ?? null, locale: browserLocale() ?? null } },
      { timeoutMs: TRANSLATION_TIMEOUT_MS })
  }
  private languages: Promise<TranslationLanguage[]> | null = null
  /** What « Traduire en… » offers: asked once, then kept (asked again after a failure). */
  translationLanguages(): Promise<TranslationLanguage[]> {
    this.languages ??= this.call('get', '/translation/languages', {}).catch((error: unknown) => {
      this.languages = null
      throw error
    })
    return this.languages
  }
  sendPoll(conversationId: Uuid, clientId: string, poll: NewPoll): Promise<Message> {
    return this.call('post', '/conversations/{id}/messages', { path: { id: conversationId }, body: { client_id: clientId, kind: 'poll', body: null, poll, locale: browserLocale() } })
  }
  /** Replaces my answers (an empty list takes my vote back). 409 `poll_closed` once it has ended. */
  votePoll(messageId: Uuid, optionIds: Uuid[]): Promise<Message> {
    return this.call('put', '/messages/{id}/poll/votes', { path: { id: messageId }, body: { option_ids: optionIds } })
  }
  addPollOption(messageId: Uuid, text: string): Promise<Message> {
    return this.call('post', '/messages/{id}/poll/options', { path: { id: messageId }, body: { text } })
  }
  /** The author, or an admin of the group. */
  closePoll(messageId: Uuid): Promise<Message> {
    return this.call('post', '/messages/{id}/poll/close', { path: { id: messageId } })
  }
  /** A photo (JPEG), a Bijou's banner (JPEG), a voice message (m4a, #14) or a file of any type, shown under `fileName`. */
  upload(file: Blob, purpose: 'message' | 'avatar' | 'banner' | 'voice' | 'file' = 'message', fileName?: string): Promise<Upload> {
    const parts: MediaUpload = { file, purpose }
    if (purpose === 'file' && fileName !== undefined) parts.file_name = fileName
    const form = { fileName: fileName ?? (purpose === 'voice' ? 'voice.m4a' : 'photo.jpg') }
    return this.call('post', '/media', { body: parts }, { timeoutMs: uploadTimeoutMs(file.size), form })
  }
  /**
   * A video (docs/superpowers/specs/2026-11-12-video-messages-design.md), sent as it is: `purpose=video` first, then
   * the poster (a JPEG the app made, optional), then the video, so that the server knows the type before the bytes.
   * `onProgress`: the bytes sent so far and in all (0 when unknown), for the pending bubble (#355).
   */
  uploadVideo(video: Blob, poster: Blob | null, onProgress: (sent: number, total: number) => void = () => {}, fileName = 'video.mp4') {
    const form = new FormData()
    form.append('purpose', 'video')
    if (poster) form.append('poster', poster, 'poster.jpg')
    form.append('file', video, fileName)
    const timeoutMs = uploadTimeoutMs(video.size + (poster?.size ?? 0), VIDEO_UPLOAD_MAX_TIMEOUT_MS)
    if (this.xhr) return this.sendWithProgress<Upload>('/media', form, timeoutMs, onProgress)
    return this.request<Upload>('POST', '/media', form, { timeoutMs })
  }
  /** The GIF panel (#13): the trends, or a search (text already trimmed, at most 100 characters). */
  gifsTrending(page: number, signal?: AbortSignal): Promise<GifPage> {
    return this.call('get', '/gifs/trending', { query: { page } }, { signal })
  }
  gifsSearch(query: string, page: number, signal?: AbortSignal): Promise<GifPage> {
    return this.call('get', '/gifs/search', { query: { q: query, page } }, { signal })
  }
  /** A GIF of the panel: the server fetches it from Klipy by id (`purpose=gif`, no file part). */
  uploadGif(gifId: string): Promise<Upload> {
    return this.call('post', '/media', { body: { purpose: 'gif', gif_id: gifId } }, { form: { fileName: 'gif' } })
  }
  /** Also clears my « non lu » mark, even when `seq` does not move my position. */
  markRead(conversationId: Uuid, seq: number): Promise<{ seq: number }> {
    return this.call('put', '/conversations/{id}/read', { path: { id: conversationId }, body: { seq } })
  }
  /** « Marquer comme non lu »: my read position does not move. 204. */
  markUnread(conversationId: Uuid): Promise<void> {
    return this.call('put', '/conversations/{id}/unread', { path: { id: conversationId } })
  }
  setReaction(messageId: Uuid, emoji: string): Promise<void> {
    return this.call('put', '/messages/{id}/reactions/{emoji}', { path: { id: messageId, emoji } })
  }
  unsetReaction(messageId: Uuid, emoji: string): Promise<void> {
    return this.call('delete', '/messages/{id}/reactions/{emoji}', { path: { id: messageId, emoji } })
  }
  editMessage(messageId: Uuid, body: string): Promise<Message> {
    return this.call('patch', '/messages/{id}', { path: { id: messageId }, body: { body } })
  }
  deleteMessage(messageId: Uuid): Promise<Message> {
    return this.call('delete', '/messages/{id}', { path: { id: messageId } })
  }
  /** My general quick reactions; null goes back to the built-in emojis. */
  setQuickReactions(emojis: string[] | null): Promise<void> {
    return this.call('put', '/quick-reactions', { body: { emojis } })
  }
  /** Absent fields are left alone; the answer holds all my settings after the change. */
  updateSettings(changes: SettingsChanges): Promise<SettingsResp> {
    return this.call('patch', '/settings', { body: changes })
  }
  /**
   * My « Styles des autres » for one conversation: null removes my choice (the general one applies), so it is
   * always sent (an absent field changes nothing). The answer holds all my settings. 403 `not_member`.
   */
  updateConversationSettings(conversationId: Uuid, showOthersStyles: boolean | null): Promise<SettingsResp> {
    return this.call('patch', '/conversations/{id}/settings', { path: { id: conversationId }, body: { show_others_styles: showOthersStyles } })
  }
  /** Group admins: absent fields are left alone, null clears. A photo and an emoji exclude each other (setting one removes the other). */
  updateConversation(id: Uuid, body: { title?: string; avatar_media_id?: Uuid | null; avatar_emoji?: string | null; quick_reactions?: string[] | null; description?: string | null; ai_instructions?: string | null; visibility?: Visibility; new_member_role?: 'admin' | 'member'; ai_memory_enabled?: boolean; ai_memory_backfill?: boolean; agents_blocked?: boolean; ai_cloud_provider?: string | null }): Promise<Conversation> {
    return this.call('patch', '/conversations/{id}', { path: { id }, body })
  }
  /** Everyone, the AI personas included, by name: the people the list's search offers (#46). */
  users(): Promise<{ users: User[] }> {
    return this.call('get', '/users', {})
  }
  /** My direct conversation with someone: the existing one (200) or a new one (201). */
  createDirect(userId: Uuid): Promise<ConversationWithMembers> {
    return this.call('post', '/conversations', { body: { kind: 'direct', title: null, member_ids: [userId] } })
  }
  /** Every public group of the server (#15), member or not: the new ones first, then by name. */
  publicConversations(): Promise<PublicConversations> {
    return this.call('get', '/conversations/public', {})
  }
  /**
   * Records my visit of the public groups as of `listedAt`, the `listed_at` of the list I saw (a group made public
   * after it stays new); without it, now. Their dot goes on every device. 204; 404 or 405 from an older server.
   */
  markPublicGroupsSeen(listedAt?: Timestamp): Promise<void> {
    return this.call('put', '/conversations/public/seen', { body: listedAt ? { listed_at: listedAt } : undefined })
  }
  /** What the AI remembers of a group (members); 404 from a server older than the feature. */
  aiMemory(id: Uuid): Promise<AiMemory> {
    return this.call('get', '/conversations/{id}/ai/memory', { path: { id } })
  }
  /** Joins a public group (#15); also 200 when already a member. 404 `not_found` when it is not one. */
  joinConversation(id: Uuid): Promise<ConversationWithMembers> {
    return this.call('post', '/conversations/{id}/join', { path: { id } })
  }
  /** Group admins: gives or takes the admin role (never the owner's). */
  setMemberRole(conversationId: Uuid, userId: Uuid, role: 'admin' | 'member'): Promise<void> {
    return this.call('patch', '/conversations/{id}/members/{user_id}', { path: { id: conversationId, user_id: userId }, body: { role } })
  }
  /** My nickname and title in a group (#261): both fields every time, null removes one. 204. */
  setNickname(conversationId: Uuid, nickname: string | null, title: string | null): Promise<void> {
    return this.call('put', '/conversations/{id}/nickname', { path: { id: conversationId }, body: { nickname, title } })
  }
  /** The owner hands the group to another human member, who becomes admin too. */
  transferOwner(conversationId: Uuid, userId: Uuid): Promise<void> {
    return this.call('put', '/conversations/{id}/owner', { path: { id: conversationId }, body: { user_id: userId } })
  }
  /** Admins remove someone; anyone removes themselves (leaves the group). */
  removeMember(conversationId: Uuid, userId: Uuid): Promise<void> {
    return this.call('delete', '/conversations/{id}/members/{user_id}', { path: { id: conversationId, user_id: userId } })
  }
  /** My name or photo (absent: unchanged; `avatar_media_id: null` removes the photo). */
  updateProfile(changes: { display_name?: string; avatar_media_id?: Uuid | null }): Promise<Me> {
    return this.call('patch', '/users/me', { body: changes })
  }
  /** The devices signed in to my account, this browser among them (`current`). */
  devices(): Promise<{ devices: Device[] }> { return this.call('get', '/devices', {}) }
  /** Signs a device out for good; this browser's own revocation ends the session. */
  revokeDevice(id: Uuid): Promise<void> { return this.call('delete', '/devices/{device_id}', { path: { device_id: id } }) }
  /** A new group: I become its owner; `memberIds` join with role admin (the AIs as members). */
  createGroup(title: string, memberIds: Uuid[], visibility: Visibility): Promise<ConversationWithMembers> {
    return this.call('post', '/conversations', { body: { kind: 'group', title, member_ids: memberIds, visibility } })
  }
  /** Group admins: someone joins with the group's « Rôle des nouveaux membres ». 204. */
  addMember(conversationId: Uuid, userId: Uuid): Promise<void> {
    return this.call('post', '/conversations/{id}/members', { path: { id: conversationId }, body: { user_id: userId } })
  }
  /** My « Sourdine » of a conversation; null unmutes. 204. */
  mute(conversationId: Uuid, mutedUntil: string | null): Promise<void> {
    return this.call('put', '/conversations/{id}/mute', { path: { id: conversationId }, body: { muted_until: mutedUntil } })
  }
  /** My own quick reactions for one conversation; null removes them. 204. */
  setConversationQuickReactions(conversationId: Uuid, emojis: string[] | null): Promise<void> {
    return this.call('put', '/conversations/{id}/quick-reactions', { path: { id: conversationId }, body: { emojis } })
  }
  /** My unread messages summed up by the AI, for me only; slow (the LLM). 400 when nothing is unread. */
  summary(conversationId: Uuid): Promise<SummaryResp> {
    return this.call('post', '/conversations/{id}/ai/summary', { path: { id: conversationId } }, { timeoutMs: SUMMARY_TIMEOUT_MS })
  }
  /** A group's reactions since it began; 404 for a direct conversation (and from older servers). */
  leaderboard(conversationId: Uuid): Promise<Leaderboard> {
    return this.call('get', '/conversations/{id}/leaderboard', { path: { id: conversationId } })
  }
  /** « Mes stats »; 404 from a server older than them. */
  myStats(period: StatsPeriod): Promise<MyStats> {
    return this.call('get', '/users/me/stats', { query: { period } })
  }
  /** null goes back to the default bubbles. */
  setMessageStyle(style: components['schemas']['MessageStyleReq'] | null): Promise<Me> {
    return this.call('patch', '/users/me', { body: { message_style: style } })
  }

  // Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md). A Bijou I may not see answers 404 everywhere.

  /** 50 per page; `before` is the `next` of the previous page. 404 from a server older than the Bijoux. */
  bijoux(when: 'upcoming' | 'past', before?: string): Promise<BijouPage> {
    return this.call('get', '/bijoux', { query: { when, before: before || undefined } })
  }
  bijou(id: Uuid): Promise<Bijou> { return this.call('get', '/bijoux/{id}', { path: { id } }) }
  /**
   * The Bijoux born in a conversation that I see (spec 2026-11-20): coming ones first, soonest first, then the past
   * ones, latest first; 200 at most, no pages. 404 from a server older than it.
   */
  conversationBijoux(conversationId: Uuid): Promise<{ bijoux: Bijou[] }> {
    return this.call('get', '/conversations/{id}/bijoux', { path: { id: conversationId } })
  }
  /** 201, or 200 with the Bijou already made under this `client_id`. */
  createBijou(form: NewBijou): Promise<Bijou> { return this.call('post', '/bijoux', { body: form }) }
  updateBijou(id: Uuid, form: BijouEdit): Promise<Bijou> { return this.call('patch', '/bijoux/{id}', { path: { id }, body: form }) }
  /** 409 `bijou_closed` once cancelled or over; 403 for the owner answering `declined`. */
  respondBijou(id: Uuid, status: Exclude<BijouStatus, 'invited'>): Promise<Bijou> {
    return this.call('put', '/bijoux/{id}/response', { path: { id }, body: { status } })
  }
  /** At most 200 ids per call. */
  inviteToBijou(id: Uuid, userIds: Uuid[]): Promise<Bijou> {
    return this.call('post', '/bijoux/{id}/invitations', { path: { id }, body: { user_ids: userIds } })
  }
  /** 200 with the Bijou; 404 when they have no answer left, 409 `bijou_closed` (#271). */
  uninviteFromBijou(id: Uuid, userId: Uuid): Promise<Bijou> {
    return this.call('delete', '/bijoux/{id}/invitations/{user_id}', { path: { id, user_id: userId } })
  }
  /** The card posted in a conversation (201), or the one already posted under this `client_id` (200). */
  shareBijou(id: Uuid, conversationId: Uuid, clientId: string, inviteMembers: boolean): Promise<Message> {
    return this.call('post', '/bijoux/{id}/share', { path: { id }, body: { conversation_id: conversationId, client_id: clientId, invite_members: inviteMembers } })
  }
  cancelBijou(id: Uuid): Promise<Bijou> { return this.call('post', '/bijoux/{id}/cancel', { path: { id } }) }
  bijouSuggestions(): Promise<{ suggestions: BijouSuggestion[] }> { return this.call('get', '/bijoux/suggestions', {}) }
  /** 204; 404 when it is already gone. */
  dismissBijouSuggestion(id: Uuid): Promise<void> { return this.call('delete', '/bijoux/suggestions/{id}', { path: { id } }) }
  calendarFeed(): Promise<CalendarFeed> { return this.call('get', '/me/calendar-feed', {}) }
  /** A new address: the old one stops working. */
  resetCalendarFeed(): Promise<CalendarFeed> { return this.call('post', '/me/calendar-feed/reset', {}) }
}

/** `POST /media`'s form: the parts in the order given, the file named `fileName`. */
function formOf(parts: MediaUpload, fileName: string): FormData {
  const form = new FormData()
  for (const [name, value] of Object.entries(parts)) {
    if (value instanceof Blob) form.append(name, value, fileName)
    else if (value !== undefined && value !== null) form.append(name, String(value))
  }
  return form
}
