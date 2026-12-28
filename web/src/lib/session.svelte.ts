// The signed-in session: wires the API, the sync loop, the live socket and the outbox into one
// reactive object the components read. The browser keeps a copy of the data and of the outbox
// (`store/cache.ts`, #70): a reload shows it at once, resumes the sync from its cursor and sends again.

import { Api, ApiError } from './api/client'
import { SvelteSet } from 'svelte/reactivity'
import type { AiMemory, AiSettings, AiSettingsRequest, AiTest, AskAnswer, Bijou, BijouDraft, BijouEdit, BijouSuggestion, CalendarFeed, Device, GifItem, Invite, GifPage, Leaderboard, Message, MyStats, NewBijou, NewPoll, PublicConversation, PublicConversations, QuickReactions, Reminder, SearchPage, ServerFrame, ServerInfo, Settings, SettingsChanges, SettingsResp, SharedPage, SharedTab, SlashCommand, StatsPeriod, SummaryResp, TranslationLanguage, Me, User, Uuid, Visibility } from './api/types'
import { browserCache, type LocalCache } from './store/cache'
import { SavedMedia } from './store/savedMedia.svelte'
import type { MessageStyle } from './logic/style'
import { DEFAULT_SETTINGS, LEGACY_SHOW_OTHERS_KEY, normalizedSettings, showOthersStylesIn as resolvedShowOthersStyles, withConversationShowOthersStyles } from './logic/settings'
import { aboutChanges } from './logic/groupAbout'
import { isOldServer, UNAVAILABLE, type Role } from './logic/roles'
import { readDue } from './logic/reads'
import { sanitizedQuickReactions, type QuickScope } from './logic/quick'
import { LiveSocket, liveUrl, type SocketLike } from './live/socket'
import { Outbox, type OutboxItem } from './outbox/outbox'
import { addHistory, applyBijou, applyEvent, dropBijou, emptyData, messagesOf, reducedCardBijoux, replaceBijoux, setMyBijouStatus, type Data } from './sync/data'
import { badgeCount, isOver, type Answer } from './logic/bijou'
import { cleanNickname } from './logic/memberName'
import { Syncer } from './sync/syncer'
import { mirrorCalendarAdded, unsubscribeFromPush } from './push/webPush'
import { clearCalendarRecords } from './logic/calendarSync'
import { SEARCH_PAGE_SIZE } from './logic/messageSearch'
import { isAiNotAllowed } from './logic/aiConsent'
import type { AskSupport } from './logic/askAi'
import { keepsTranslation } from './logic/privateTranslation'
import { blockedIds, sendRefusedByBlock } from './logic/blocking'
import { readServerInfo } from './logic/serverInfo'

/** How long a « écrit… » lasts without a new typing frame (contract §6: no stop event). */
const TYPING_TTL_MS = 5_000
/** A setting an older server ignored: it answers without it. */
const OLD_SERVER = 'Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.'
/** The kept copy is written this long after a change. */
const SAVE_DELAY_MS = 500
/** Invitations per call (the server's limit). */
const INVITE_CHUNK = 200

/** `GET /bijoux` answered 404: a server older than the Bijoux. */
export class BijouxUnsupported extends Error {
  constructor() {
    super('Le serveur ne gère pas encore les Bijoux.')
  }
}

export type BijouList = 'upcoming' | 'past'

export class Session {
  data: Data = $state(emptyData())
  outbox: OutboxItem[] = $state([])
  /** A video being uploaded (#355): its send's client id → the share sent, 0 to 100. In memory only. */
  uploadProgress: Record<string, number> = $state({})
  online: Record<Uuid, true> = $state({})
  /** Bumped per group on every `ai_memory.changed`: an open memory panel reloads when its count moves. */
  aiMemoryRevision: Record<Uuid, number> = $state({})
  /** Bumped per Bijou on every `bijou.changed`: a conversation's infos showing it reload their « Bijoux » (spec 2026-11-20). */
  bijouRevision: Record<Uuid, number> = $state({})
  /** conversation id → user id → expiry (ms since epoch) */
  typing: Record<Uuid, Record<Uuid, number>> = $state({})
  quick: QuickReactions | null = $state(null)
  /** The « / » commands (#267): the last list known on this browser, then the server's; empty from an older server. */
  commands: SlashCommand[] = $state.raw(storedCommands())
  /** A « / » command the server refused (400, a usage error, #267): its conversation puts the text back in the field. */
  refusedCommand: { item: OutboxItem; message: string; status: number } | null = $state.raw(null)
  /** My settings, the same on every device. null until loaded, or from a server older than them: the defaults apply. */
  settings: Settings | null = $state(null)
  /** Whether the server knows a choice per conversation (`conversations` in its settings; absent before 2026-10-20). */
  perConversationSettings = $state(false)
  /** The people I blocked (#3), from my settings. */
  readonly blocked: ReadonlySet<Uuid> = $derived(blockedIds(this.settings))
  /** Direct conversations where a send was refused `blocked` (#3): « Tu ne peux pas écrire dans cette conversation. » */
  writeRefused: Record<Uuid, true> = $state({})
  connected = $state(false)
  /** Set when the first sync is done: the list can show « aucune conversation » rather than nothing. */
  ready = $state(false)
  /**
   * The first sync of this page is over, done or failed (#70): the conversation lands on fresh read positions,
   * not on the kept copy's, unless the server cannot be reached.
   */
  settled = $state(false)
  syncError: string | null = $state(null)
  /** Bijoux a route answered 404 for: gone for me (the page says « Ce Bijou n'est plus disponible. »). */
  bijouUnavailable = new SvelteSet<Uuid>()
  /** My Agenda Bije address, once asked for. */
  calendarFeed: CalendarFeed | null = $state(null)
  /** A list has a next page (`loadBijoux(when, true)`). */
  bijouHasMore: Record<BijouList, boolean> = $state({ upcoming: false, past: false })
  /** The photos and files this browser saved for my account: « Déjà enregistrée ». */
  readonly savedMedia: SavedMedia
  /** A 404 of the message search or of « Demander à l'IA »: its row stays hidden until the page reloads. */
  readonly askSupport: AskSupport = $state({ search: true, ask: true })
  /**
   * A group became public since my last visit of the public groups: the dot on their button. Not kept on the
   * device: read after the first successful sync, then after each sync that brought `public_groups.changed` or a
   * snapshot (which skips events), like Android and the iPhone.
   */
  hasNewPublicGroups = $state(false)

  /** New messages of others (from events, never from a snapshot): for notifications. */
  onIncoming: (messages: Message[]) => void = () => {}
  /** The session died (401): back to the sign-in screen. */
  onSignedOut: () => void = () => {}

  private syncer: Syncer
  private live: LiveSocket
  private outboxQueue: Outbox
  private typingTimer: ReturnType<typeof setInterval> | null = null
  private lastTypingSent = 0
  private pendingQuick: { emojis: string[] | null } | null = null
  private quickSaving: Promise<void> | null = null
  /** The server's last answer: what a refused change goes back to. */
  private serverSettings: Settings | null = null
  private settingsSaves = 0
  /** Messages already handed to `onIncoming`: two syncs that ran together report the same ones. */
  private notified = new Set<Uuid>()
  private cache: LocalCache | null
  /** The kept copy, read once before the first sync. */
  private restored: Promise<void> | null = null
  private saveTimer: ReturnType<typeof setTimeout> | null = null
  /** Signed out: the copy is erased and nothing is kept any more. */
  private closed = false
  private bijouCursors: Record<BijouList, string | null> = { upcoming: null, past: null }
  /** A form's banner, uploaded once per `client_id` (a retry or a double click reuses it). */
  private bannerUploads = new Map<string, { blob: Blob; mediaId: Uuid }>()
  /** Bijoux being asked for, and those to ask for again once the answer is in. */
  private bijouRefreshing = new Set<Uuid>()
  private bijouRefreshAgain = new Set<Uuid>()
  private bijouAsked = new Set<Uuid>()
  /** Bumped on each visit of the public groups: a read of the dot that started before it is stale. */
  private publicGroupsVisits = 0
  /** The dot is to be read again after the next successful sync: set at start, by `public_groups.changed` and a snapshot. */
  private publicGroupsDue = false

  me: Me = $state() as Me
  /** The server's name, short name, colour and icon (`GET /server/info`): null until loaded. */
  serverInfo: ServerInfo | null = $state(null)
  /** Messages whose private translation is on its way: « 🌐 Traduction… » under the bubble. */
  translating: Record<Uuid, true> = $state({})
  /** The languages of « Traduire en… » once the server gave them (names the language of « déjà en … »). */
  translationLanguagesKnown: TranslationLanguage[] | null = $state.raw(null)

  constructor(public api: Api, me: Me, public deviceId: Uuid, options: { createSocket?: (url: string) => SocketLike; cache?: LocalCache | null } = {}) {
    this.me = me
    this.cache = options.cache === undefined ? browserCache() : options.cache
    this.savedMedia = new SavedMedia(me.id)
    api.onUnauthorized = () => this.died()
    this.syncer = new Syncer(api, this.data, me.id, (type, event) => {
      if (type === 'quick_reactions.changed') void this.loadQuickReactions()
      if (type === 'settings.changed') void this.loadSettings()
      if (type === 'server.updated') void this.loadServerInfo()
      if (type === 'public_groups.changed') this.publicGroupsDue = true
      if (type === 'ai_memory.changed' && event.conversation_id) this.aiMemoryChanged(event.conversation_id)
      if (type === 'bijou.changed') {
        const id = (event.payload as { bijou_id: Uuid }).bijou_id
        this.bijouRevision[id] = (this.bijouRevision[id] ?? 0) + 1
        void this.bijouChanged(id)
      }
      if (type === 'bijou_suggestion.changed') void this.reloadSuggestions()
      // A shared event always carries the reduced card of a private Bijou: the Bijou itself says what I see.
      for (const id of reducedCardBijoux(event)) void this.bijouChanged(id)
    }, () => {
      this.publicGroupsDue = true
      // A snapshot skips `server.updated` and says nothing of my `server_admin`.
      void this.loadServerInfo()
      void this.loadMe()
    })
    this.outboxQueue = new Outbox(api, (message) => this.deliver(message), (items) => {
      this.outbox = items
      if (!this.closed) void this.cache?.saveOutbox(this.me.id, items)
    }, (item, error) => {
      // A usage error (400), or a « /traduire » the AI could not make (503, 504).
      if (item.kind === 'text' && ([400, 503, 504].includes(error.status) || isAiNotAllowed(error)) && item.body.startsWith('/')) this.refusedCommand = { item, message: error.message, status: error.status }
      if (sendRefusedByBlock(error)) this.writeRefused[item.conversation_id] = true
    }, (clientId, percent) => {
      if (percent === null) delete this.uploadProgress[clientId]
      else this.uploadProgress[clientId] = percent
    })
    this.live = new LiveSocket({
      url: liveUrl(location),
      create: options.createSocket,
      onConnected: () => {
        this.connected = true
        void this.syncNow()
        // The snapshot holds no Bijou: the upcoming ones (the badge) and my suggestions, at every connection.
        void this.loadBijoux('upcoming').catch(() => {})
        void this.reloadSuggestions()
      },
      onDisconnected: () => {
        this.connected = false
        // A refused reconnection says nothing about why: a sync does (a 401 means the session died).
        void this.syncNow()
      },
      onFrame: (frame) => this.frame(frame),
      // Back online or in the foreground (#310): what came meanwhile, even when the connection held.
      onWake: () => void this.syncNow(),
    })
  }

  start(): void {
    this.typingTimer ??= setInterval(() => this.expireTyping(), 1_000)
    this.restored ??= this.restore()
    void this.restored.then(() => {
      if (this.closed || !this.typingTimer) return
      this.live.start()
      this.publicGroupsDue = true
      void this.syncNow()
      void this.loadQuickReactions()
      void this.loadSettings()
      void this.loadCommands()
      void this.loadServerInfo()
    })
  }

  stop(): void {
    this.live.stop()
    this.connected = false
    if (this.typingTimer) clearInterval(this.typingTimer)
    this.typingTimer = null
    // Another tab may take over: it reads what this one had.
    if (this.saveTimer) this.saveNow()
  }

  /**
   * Sends survive a reload when the browser keeps them (its store opened and the last write went through);
   * otherwise leaving the page asks first.
   */
  get keepsSends(): boolean {
    return this.cache?.keeps ?? false
  }

  async signOut(): Promise<void> {
    this.stop()
    // This browser must not keep getting the account's notifications (#70).
    await unsubscribeFromPush()
    await this.forget()
    await this.api.logout().catch(() => {})
  }

  /**
   * Deletes my account for good (#86), then stops like a sign-out. A wrong password throws an
   * ApiError 401 `invalid_credentials` and leaves the session running.
   */
  async deleteAccount(password: string): Promise<void> {
    await this.api.deleteAccount(password)
    this.stop()
    await unsubscribeFromPush()
    await this.forget()
  }

  /** A page of « Médias, liens et fichiers », asked each time: the tabs read the whole history, not the kept part. */
  shared(conversationId: Uuid, tab: SharedTab, before?: number): Promise<SharedPage> {
    return this.api.shared(conversationId, tab, before)
  }

  /**
   * A page of message search (#31), asked each time: the server searches the whole history, not the kept part.
   * `includeBijoux`: a conversation's search covers the discussions of the Bijoux born there too (spec 2026-11-20).
   */
  async searchMessages(query: string, options: { conversationId?: Uuid; includeBijoux?: boolean; before: Uuid | null; signal?: AbortSignal }): Promise<SearchPage> {
    try {
      return await this.api.searchMessages(query, { ...options, limit: SEARCH_PAGE_SIZE })
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) this.askSupport.search = false
      throw e
    }
  }

  /** « Demander à l'IA »: on all my conversations, or one; nothing is posted or read. */
  askAi(question: string, conversationId: Uuid | null, signal?: AbortSignal): Promise<AskAnswer> {
    return this.api.askAi(question, conversationId, signal)
  }

  /** My unread messages summed up by the AI, for me only (nothing is read, nothing is posted). */
  summarize(conversationId: Uuid): Promise<SummaryResp> {
    return this.api.summary(conversationId)
  }

  /** A group's leaderboard, asked each time the panel opens; null from a server without it (404). */
  async leaderboard(conversationId: Uuid): Promise<Leaderboard | null> {
    try {
      return await this.api.leaderboard(conversationId)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) return null
      throw e
    }
  }

  /** « Mes stats » for a period; null from a server without them (404). */
  async myStats(period: StatsPeriod): Promise<MyStats | null> {
    try {
      return await this.api.myStats(period)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) return null
      throw e
    }
  }

  /**
   * The copy the browser kept, if it is mine and nothing was synced yet: shown at once, the sync resumes from its
   * cursor, and the sends that waited go with the first flush. Someone else's copy is erased.
   */
  private async restore(): Promise<void> {
    if (!this.cache) return
    const kept = await this.cache.loadSession().catch(() => null)
    if (kept && kept.me.id !== this.me.id) {
      await this.cache.clear()
      return
    }
    const items = await this.cache.loadOutbox(this.me.id).catch(() => [])
    if (this.closed) return
    if (kept && this.data.cursor === 0) {
      Object.assign(this.data, kept.data)
      this.ready = true
    }
    if (items.length) this.outboxQueue.restore(items)
  }

  /** Keeps the data a moment after a change: a burst of events is saved once. */
  private scheduleSave(): void {
    if (!this.cache || this.closed || this.saveTimer) return
    this.saveTimer = setTimeout(() => this.saveNow(), SAVE_DELAY_MS)
  }

  /** Writes the copy at once (the page is going away). Nothing before the data is known: an empty copy would hide the kept one. */
  saveNow(): void {
    if (this.saveTimer) clearTimeout(this.saveTimer)
    this.saveTimer = null
    if (!this.cache || this.closed || !this.ready) return
    void this.cache.saveSession({ me: $state.snapshot(this.me), deviceId: this.deviceId, data: $state.snapshot(this.data) as Data })
  }

  /** Signed out, account deleted, session dead: the browser forgets this account. */
  private async forget(): Promise<void> {
    this.closed = true
    if (this.saveTimer) clearTimeout(this.saveTimer)
    this.saveTimer = null
    this.savedMedia.clear()
    clearCalendarRecords(this.me.id)
    await mirrorCalendarAdded([])
    await this.cache?.clear().catch(() => {})
  }

  async syncNow(): Promise<void> {
    try {
      const incoming = await this.syncer.sync()
      this.ready = true
      this.scheduleSave()
      this.syncError = null
      const fresh = incoming.filter((m) => !this.notified.has(m.id))
      for (const m of fresh) this.notified.add(m.id)
      if (fresh.length) this.onIncoming(fresh)
      if (this.publicGroupsDue) {
        this.publicGroupsDue = false
        void this.refreshPublicGroups()
      }
    } catch (error) {
      if (error instanceof ApiError && error.status === 401) return
      this.syncError = error instanceof ApiError && error.status === 0 ? 'Hors ligne' : 'Synchronisation impossible'
    } finally {
      this.settled = true
    }
    void this.outboxQueue.flush()
  }

  sendText(conversationId: Uuid, text: string, replyTo: Uuid | null): void {
    void this.outboxQueue.sendText(conversationId, text, replyTo)
  }

  sendPhoto(conversationId: Uuid, jpeg: Blob, caption: string, replyTo: Uuid | null): void {
    void this.outboxQueue.sendPhoto(conversationId, jpeg, caption, replyTo)
  }

  sendAnimated(conversationId: Uuid, bytes: Blob, info: { mime: string; width: number; height: number }, caption: string, replyTo: Uuid | null): void {
    void this.outboxQueue.sendAnimated(conversationId, bytes, info, caption, replyTo)
  }

  sendGif(conversationId: Uuid, gif: GifItem, replyTo: Uuid | null): void {
    void this.outboxQueue.sendGif(conversationId, gif, replyTo)
  }

  /** The GIF panel's pages: the trends without text (#13). */
  gifs(query: string, page: number, signal: AbortSignal): Promise<GifPage> {
    return query === '' ? this.api.gifsTrending(page, signal) : this.api.gifsSearch(query, page, signal)
  }

  sendVoice(conversationId: Uuid, audio: Blob, durationMs: number, replyTo: Uuid | null): void {
    void this.outboxQueue.sendVoice(conversationId, audio, durationMs, replyTo)
  }

  sendFile(conversationId: Uuid, file: File, caption: string, replyTo: Uuid | null): void {
    void this.outboxQueue.sendFile(conversationId, file, caption, replyTo)
  }

  sendVideo(conversationId: Uuid, video: Blob, poster: Blob | null, info: { duration_ms: number | null; width: number; height: number }, caption: string, replyTo: Uuid | null): void {
    void this.outboxQueue.sendVideo(conversationId, video, poster, info, caption, replyTo)
  }

  retry(clientId: string): void {
    void this.outboxQueue.retry(clientId)
  }

  discard(clientId: string): void {
    this.outboxQueue.discard(clientId)
  }

  /** Adds my reaction, or removes it if it is mine already; the event brings the result. */
  async toggleReaction(messageId: Uuid, emoji: string): Promise<void> {
    const mine = (this.data.reactions[messageId] ?? []).some((r) => r.user_id === this.me.id && r.emoji === emoji)
    try {
      if (mine) await this.api.unsetReaction(messageId, emoji)
      else await this.api.setReaction(messageId, emoji)
    } catch (e) {
      // Refused `blocked` (#3): the notice above the composer, as for a send (« Tu as bloqué … » if it was my block).
      const conversationId = sendRefusedByBlock(e) ? this.conversationOf(messageId) : undefined
      if (conversationId) this.writeRefused[conversationId] = true
      else this.syncError = 'Réaction impossible'
    }
  }

  private conversationOf(messageId: Uuid): Uuid | undefined {
    for (const [id, messages] of Object.entries(this.data.messages)) if (messages.some((m) => m.id === messageId)) return id
    return undefined
  }

  /** The server's answer is what is shown (no optimism): the event brings the same message. */
  async editMessage(message: Message, body: string): Promise<void> {
    this.applyUpdated(await this.api.editMessage(message.id, body))
  }

  // Private translation (« Traduction privée »): online only; nothing is posted, the answer stays in this browser.

  /** What « Traduire en… » offers; kept by the API after the first answer. */
  async translationLanguages(): Promise<TranslationLanguage[]> {
    this.translationLanguagesKnown = await this.api.translationLanguages()
    return this.translationLanguagesKnown
  }

  /** Translates the message for me alone (`lang` null: the browser's language) and keeps it; throws the server's
   * refusal or the network error, the bubble then stays as it was. An answer for a message edited meanwhile is dropped. */
  async translate(message: Message, lang: string | null = null): Promise<void> {
    if (this.translating[message.id]) return
    this.translating[message.id] = true
    try {
      const { message_id: _, ...translation } = await this.api.translateMessage(message.id, { lang })
      const current = messagesOf(this.data, message.conversation_id).find((m) => m.id === message.id)
      if (!current || !keepsTranslation(message, current)) return
      this.data.privateTranslations[message.id] = translation
      this.scheduleSave()
    } finally {
      delete this.translating[message.id]
    }
  }

  /** « Masquer la traduction »: the bubble shows the message as written again. */
  hideTranslation(messageId: Uuid): void {
    if (!(messageId in this.data.privateTranslations)) return
    delete this.data.privateTranslations[messageId]
    this.scheduleSave()
  }

  // Reminders (#285): online only, like polls.

  /** « /rappel … » or « /rappelperso … » as typed: no message; throws the server's refusal or the network error. */
  scheduleReminder(conversationId: Uuid, text: string, replyToId: Uuid | null): Promise<Reminder> {
    return this.api.scheduleReminder(conversationId, crypto.randomUUID().toLowerCase(), text, replyToId)
  }

  myReminders(): Promise<Reminder[]> {
    return this.api.myReminders()
  }

  cancelReminder(id: Uuid): Promise<void> {
    return this.api.cancelReminder(id)
  }

  /** The title and start a « /bijou » text stands for (#319); null without network or from an older server. */
  async bijouDraft(text: string): Promise<BijouDraft | null> {
    try {
      return await this.api.bijouDraft(text)
    } catch {
      return null
    }
  }

  /** Sends a poll (not through the outbox: online only); the answer is shown at once. */
  async sendPoll(conversationId: Uuid, poll: NewPoll): Promise<void> {
    this.deliver(await this.api.sendPoll(conversationId, crypto.randomUUID().toLowerCase(), poll))
  }

  /** My answers to a poll; the answer (with my votes) is shown at once. Online only. */
  async votePoll(message: Message, optionIds: Uuid[]): Promise<void> {
    await this.pollCall(() => this.api.votePoll(message.id, optionIds))
  }

  async addPollOption(message: Message, text: string): Promise<void> {
    await this.pollCall(() => this.api.addPollOption(message.id, text))
  }

  /** « Terminer le sondage »: the author or a group admin. */
  async closePoll(message: Message): Promise<void> {
    await this.pollCall(() => this.api.closePoll(message.id))
  }

  private async pollCall(call: () => Promise<Message>): Promise<void> {
    try {
      this.applyUpdated(await call())
    } catch (error) {
      if (error instanceof ApiError && error.code === 'poll_closed') {
        this.syncError = 'Ce sondage est terminé'
        void this.syncNow()
      } else {
        this.syncError = error instanceof ApiError && error.status === 0 ? 'Hors ligne' : 'Sondage impossible'
      }
    }
  }

  // Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md). Online only, like polls: an error is shown.

  /** Bijoux I am invited to and have not answered (the tab's badge). */
  get bijouBadge(): number {
    return badgeCount(Object.values(this.data.bijoux))
  }

  /**
   * The first page of a list (it replaces what was kept of that list) or the next one. Returns whether more pages
   * follow. A server older than the Bijoux throws `BijouxUnsupported`.
   */
  async loadBijoux(when: BijouList, more = false): Promise<boolean> {
    const before = more ? this.bijouCursors[when] : null
    if (more && !before) return false
    let page
    try {
      page = await this.api.bijoux(when, before ?? undefined)
    } catch (error) {
      throw error instanceof ApiError && error.status === 404 ? new BijouxUnsupported() : error
    }
    if (this.closed) return false
    const now = new Date()
    if (more) for (const bijou of page.bijoux) applyBijou(this.data, bijou)
    else replaceBijoux(this.data, page.bijoux, (b) => isOver(b, now) === (when === 'past'))
    for (const bijou of page.bijoux) this.bijouUnavailable.delete(bijou.id)
    this.bijouCursors[when] = page.next
    this.bijouHasMore[when] = page.next !== null
    this.scheduleSave()
    return page.next !== null
  }

  /**
   * The Bijoux born in a conversation that I see, in the server's order (spec 2026-11-20), asked each time: the browser
   * does not keep every Bijou. Throws on any failure, a 404 from an older server included: the infos hide the section.
   */
  async conversationBijoux(conversationId: Uuid): Promise<Bijou[]> {
    return (await this.api.conversationBijoux(conversationId)).bijoux
  }

  /** One Bijou from the server; null on a 404: it is gone for me, its cards go back to « Sur invitation ». */
  async refreshBijou(id: Uuid): Promise<Bijou | null> {
    try {
      const bijou = await this.api.bijou(id)
      if (this.closed) return null
      this.keepBijou(bijou)
      return bijou
    } catch (error) {
      if (!(error instanceof ApiError && error.status === 404)) throw error
      this.forgetBijou(id)
      return null
    }
  }

  /**
   * A card shown whose Bijou is not loaded (an older card, a past Bijou): asked for once per page. A request that
   * failed (offline) is forgotten, so the next call asks again; a 404 is final (the cards are reduced).
   */
  async ensureBijou(id: Uuid): Promise<void> {
    if (this.data.bijoux[id] || this.bijouAsked.has(id)) return
    this.bijouAsked.add(id)
    await this.bijouChanged(id)
    if (!this.data.bijoux[id] && !this.bijouUnavailable.has(id)) this.bijouAsked.delete(id)
  }

  /** `bijou.changed` and reduced cards: one request at a time per Bijou, once more if it changed meanwhile. */
  private async bijouChanged(id: Uuid): Promise<void> {
    if (this.bijouRefreshing.has(id)) {
      this.bijouRefreshAgain.add(id)
      return
    }
    this.bijouRefreshing.add(id)
    try {
      do {
        this.bijouRefreshAgain.delete(id)
        await this.refreshBijou(id).catch(() => {})
      } while (this.bijouRefreshAgain.has(id) && !this.closed)
    } finally {
      this.bijouRefreshing.delete(id)
    }
  }

  private keepBijou(bijou: Bijou): void {
    applyBijou(this.data, bijou)
    this.bijouUnavailable.delete(bijou.id)
    this.scheduleSave()
  }

  private forgetBijou(id: Uuid): void {
    dropBijou(this.data, id)
    this.bijouUnavailable.add(id)
    this.scheduleSave()
  }

  /**
   * A route of one Bijou: a 404 forgets it; a 409 `bijou_closed` reloads it (the page then shows it over or
   * cancelled); then the error goes on.
   */
  private async bijouRoute<T>(id: Uuid, call: () => Promise<T>, notFoundIsBijou = true): Promise<T> {
    try {
      return await call()
    } catch (error) {
      if (error instanceof ApiError && error.status === 404 && notFoundIsBijou) this.forgetBijou(id)
      if (error instanceof ApiError && error.status === 409 && error.code === 'bijou_closed') void this.bijouChanged(id)
      throw error
    }
  }

  /**
   * The banner goes up first (`purpose=banner`), then the Bijou. A form keeps its `client_id` while it is open:
   * sending it twice (double click, retry) makes one Bijou and uploads the banner once. Past 200 guests (the
   * server's limit per call), the others are invited right after.
   */
  async createBijou(form: NewBijou, banner?: Blob | null): Promise<Bijou> {
    const sent: NewBijou = { ...form, invite_user_ids: form.invite_user_ids.slice(0, INVITE_CHUNK) }
    const later = form.invite_user_ids.slice(INVITE_CHUNK)
    if (banner) {
      const done = this.bannerUploads.get(form.client_id)
      if (done && done.blob === banner) sent.banner_media_id = done.mediaId
      else {
        const upload = await this.api.upload(banner, 'banner')
        this.bannerUploads.set(form.client_id, { blob: banner, mediaId: upload.id })
        sent.banner_media_id = upload.id
      }
    }
    let bijou = await this.api.createBijou(sent)
    this.bannerUploads.delete(form.client_id)
    this.keepBijou(bijou)
    if (later.length) bijou = (await this.inviteToBijou(bijou.id, later)) ?? bijou
    if (form.suggestion_id) this.data.bijouSuggestions = this.data.bijouSuggestions.filter((s) => s.id !== form.suggestion_id)
    // The discussion, and the card in the conversation it came from.
    void this.syncNow()
    return bijou
  }

  /** `banner`: kept, removed, or a new photo (uploaded first). */
  async updateBijou(id: Uuid, form: BijouEdit, banner: 'keep' | 'remove' | Blob = 'keep'): Promise<Bijou> {
    const sent: BijouEdit = { ...form }
    if (banner === 'remove') sent.banner_media_id = null
    else if (banner instanceof Blob) sent.banner_media_id = (await this.api.upload(banner, 'banner')).id
    const bijou = await this.bijouRoute(id, () => this.api.updateBijou(id, sent))
    this.keepBijou(bijou)
    return bijou
  }

  /**
   * My answer, recorded everywhere (the Bijou, its cards, the badge). No Agenda Bije offer follows (#253): the Bijou
   * only offers to add itself to the calendar, the subscription lives in the Réglages.
   */
  async respondBijou(bijou: Bijou, status: Answer): Promise<void> {
    const answered = await this.bijouRoute(bijou.id, () => this.api.respondBijou(bijou.id, status))
    this.keepBijou(answered)
    setMyBijouStatus(this.data, bijou.id, status)
    // Joining or leaving the discussion.
    void this.syncNow()
  }

  /** At most 200 people per call, as many calls as needed. */
  async inviteToBijou(id: Uuid, userIds: Uuid[]): Promise<Bijou | null> {
    let last: Bijou | null = null
    for (let i = 0; i < userIds.length; i += INVITE_CHUNK) {
      const chunk = userIds.slice(i, i + INVITE_CHUNK)
      last = await this.bijouRoute(id, () => this.api.inviteToBijou(id, chunk))
      this.keepBijou(last)
    }
    return last
  }

  /**
   * An organizer uninvites someone (#271). A 404 is them, not the Bijou (already uninvited): the Bijou is read again
   * and the list follows.
   */
  async uninviteFromBijou(id: Uuid, userId: Uuid): Promise<Bijou | null> {
    try {
      const bijou = await this.bijouRoute(id, () => this.api.uninviteFromBijou(id, userId), false)
      this.keepBijou(bijou)
      return bijou
    } catch (error) {
      if (error instanceof ApiError && error.status === 404) return this.refreshBijou(id)
      throw error
    }
  }

  /**
   * Posts the card in a conversation, shown at once. `clientId` makes a repeated call the same share. A 404 may be
   * the conversation as well as the Bijou: nothing is forgotten.
   */
  async shareBijou(id: Uuid, conversationId: Uuid, inviteMembers: boolean, clientId: string = crypto.randomUUID().toLowerCase()): Promise<Message> {
    const message = await this.bijouRoute(id, () => this.api.shareBijou(id, conversationId, clientId, inviteMembers), false)
    this.deliver(message)
    return message
  }

  async cancelBijou(id: Uuid): Promise<Bijou> {
    const bijou = await this.bijouRoute(id, () => this.api.cancelBijou(id))
    this.keepBijou(bijou)
    return bijou
  }

  /** My « Qui est chaud ? » suggestions; a failure (an older server, offline) keeps what is shown. */
  async reloadSuggestions(): Promise<void> {
    try {
      const { suggestions } = await this.api.bijouSuggestions()
      if (!this.closed) this.data.bijouSuggestions = suggestions
    } catch {
      // Kept.
    }
  }

  /** Gone at once; back if the server could not be reached. */
  async dismissSuggestion(suggestion: BijouSuggestion): Promise<void> {
    const index = this.data.bijouSuggestions.findIndex((s) => s.id === suggestion.id)
    if (index < 0) return
    this.data.bijouSuggestions.splice(index, 1)
    try {
      await this.api.dismissBijouSuggestion(suggestion.id)
    } catch (error) {
      if (error instanceof ApiError && error.status === 404) return
      this.data.bijouSuggestions.splice(Math.min(index, this.data.bijouSuggestions.length), 0, suggestion)
      throw error
    }
  }

  async loadCalendarFeed(): Promise<CalendarFeed> {
    this.calendarFeed = await this.api.calendarFeed()
    return this.calendarFeed
  }

  /** A new address; the old one stops working. */
  async resetCalendarFeed(): Promise<CalendarFeed> {
    this.calendarFeed = await this.api.resetCalendarFeed()
    return this.calendarFeed
  }

  /** Deleted for everyone; the bubble then says « Message supprimé ». */
  async deleteMessage(message: Message): Promise<void> {
    this.applyUpdated(await this.api.deleteMessage(message.id))
  }

  /**
   * My general quick reactions (null: back to the built-in emojis), shown at once. One request at a
   * time: a change made while one runs is sent after it, and the last one wins.
   */
  saveQuickReactions(emojis: string[] | null): Promise<void> {
    this.quick = { global: emojis, conversations: this.quick?.conversations ?? [] }
    this.pendingQuick = { emojis }
    this.quickSaving ??= this.flushQuickReactions().finally(() => (this.quickSaving = null))
    return this.quickSaving
  }

  /** « Afficher les styles des autres » (#32), my general choice: off, other people's bubbles get the default style. */
  get showOthersStyles(): boolean {
    return (this.settings ?? DEFAULT_SETTINGS).show_others_styles
  }

  /** Whether other people's bubbles keep their style in this conversation: my choice there, else the general one. */
  showOthersStylesIn(conversationId: Uuid): boolean {
    return resolvedShowOthersStyles(this.settings, conversationId)
  }

  /**
   * Changes some of my general settings, shown at once. A refused change goes back to the server's settings
   * and throws. When changes overlap, the last one's answer is what stays.
   */
  saveSettings(changes: SettingsChanges): Promise<void> {
    return this.storeSettings({ ...(this.settings ?? DEFAULT_SETTINGS), ...changes }, () => this.api.updateSettings(changes))
  }

  /** My « Styles des autres » for one conversation (null: removed, the general choice applies), like `saveSettings`. */
  saveShowOthersStylesIn(conversationId: Uuid, show: boolean | null): Promise<void> {
    const shown = withConversationShowOthersStyles(this.settings ?? DEFAULT_SETTINGS, conversationId, show)
    return this.storeSettings(shown, () => this.api.updateConversationSettings(conversationId, show))
  }

  /** Shows `shown` at once, then the server's answer (every setting); a refusal goes back to the server's and throws. */
  private async storeSettings(shown: Settings, call: () => Promise<SettingsResp>): Promise<void> {
    this.settings = shown
    const save = ++this.settingsSaves
    try {
      const settings = this.fromServer(await call())
      this.serverSettings = settings
      if (save === this.settingsSaves) this.settings = settings
    } catch (error) {
      if (save === this.settingsSaves) this.settings = this.serverSettings
      throw error
    }
  }

  private fromServer(server: SettingsResp): Settings {
    this.perConversationSettings = server.conversations !== undefined
    return normalizedSettings(server)
  }

  /** My bubble style (null: the default bubbles), seen by those who show other people's styles. */
  async saveMessageStyle(style: MessageStyle | null): Promise<void> {
    this.becomeMe(await this.api.setMessageStyle(style && { bubble_color: style.bubble, text_color: style.text, font: style.font }))
  }

  private becomeMe(user: Me): void {
    this.data.users[user.id] = user
    this.me = user
  }

  /**
   * A group's description and AI instructions (admins); blank clears. Only the fields that changed since
   * the editor opened (`was`) are sent. Throws when the server is too old.
   */
  async saveGroupAbout(
    conversationId: Uuid,
    description: string,
    aiInstructions: string,
    was: { description?: string | null; ai_instructions?: string | null },
  ): Promise<void> {
    const body = aboutChanges(description, aiInstructions, was)
    if (!('description' in body) && !('ai_instructions' in body)) return
    const conversation = await this.api.updateConversation(conversationId, body)
    if (
      ('description' in body && (conversation.description ?? null) !== body.description) ||
      ('ai_instructions' in body && (conversation.ai_instructions ?? null) !== body.ai_instructions)
    ) {
      throw new Error(OLD_SERVER)
    }
    this.data.conversations[conversation.id] = conversation
  }

  aiMemoryChanged(conversationId: Uuid): void {
    this.aiMemoryRevision[conversationId] = (this.aiMemoryRevision[conversationId] ?? 0) + 1
  }

  /** Switches a group's AI memory (admins); `backfill` reads the last 2,000 messages first. Throws when the server is too old. */
  async setAiMemory(conversationId: Uuid, enabled: boolean, backfill: boolean): Promise<void> {
    const body = enabled && backfill ? { ai_memory_enabled: true, ai_memory_backfill: true } : { ai_memory_enabled: enabled }
    const conversation = await this.api.updateConversation(conversationId, body)
    if (conversation.ai_memory_enabled !== enabled) throw new Error(OLD_SERVER)
    this.data.conversations[conversation.id] = conversation
  }

  /** Hides a conversation from external AI agents, or shows it again: the group's flag (admins), my own refusal in a
   *  direct conversation. Throws when the server is too old. */
  async setAgentsBlocked(conversationId: Uuid, blocked: boolean): Promise<void> {
    const conversation = await this.api.updateConversation(conversationId, { agents_blocked: blocked })
    if (conversation.agents_blocked === undefined) throw new Error(OLD_SERVER)
    this.data.conversations[conversation.id] = conversation
    const mine = this.data.members[conversationId]?.[this.me.id]
    if (mine && conversation.kind === 'direct') mine.agents_blocked = blocked
  }

  /** Lets the outside AI service `serviceId` read a group, or no longer (null); admins. Throws when the server is too old. */
  async setCloudAi(conversationId: Uuid, serviceId: string | null): Promise<void> {
    const conversation = await this.api.updateConversation(conversationId, { ai_cloud_provider: serviceId })
    if (conversation.ai_cloud_provider === undefined) throw new Error(OLD_SERVER)
    this.data.conversations[conversation.id] = conversation
  }

  /** What the AI remembers of a group; null from a server without the route (404). */
  async aiMemory(conversationId: Uuid): Promise<AiMemory | null> {
    try {
      return await this.api.aiMemory(conversationId)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) return null
      throw e
    }
  }

  /** A group's visibility (#15, the owner). Throws when the server is too old (it ignores the field). */
  async setVisibility(conversationId: Uuid, visibility: Visibility): Promise<void> {
    const conversation = await this.api.updateConversation(conversationId, { visibility })
    if (conversation.visibility !== visibility) throw new Error(OLD_SERVER)
    this.data.conversations[conversation.id] = conversation
  }

  /** The server's public groups (#15) and when it read them, asked each time the list opens: they are not kept. */
  async publicGroups(): Promise<PublicConversations> {
    return await this.api.publicConversations()
  }

  /**
   * Reads the dot again from the list. A failure keeps it as it is; offline, the next successful sync reads it
   * again. An older server never shows it.
   */
  async refreshPublicGroups(): Promise<void> {
    const visits = this.publicGroupsVisits
    let groups: PublicConversations
    try {
      groups = await this.publicGroups()
    } catch (error) {
      if (error instanceof ApiError && error.status === 0) this.publicGroupsDue = true
      return
    }
    if (visits === this.publicGroupsVisits) this.hasNewPublicGroups = groups.conversations.some((g) => g.is_new === true)
  }

  /**
   * The public groups' list loaded: the visit is recorded on the server (my other devices hear of it through
   * `public_groups.changed`) and the dot goes at once. `listedAt` is the loaded list's `listed_at`: a group made
   * public after it stays new for the next visit. A failed record (an older server: 404 or 405) says nothing.
   */
  publicGroupsSeen(listedAt?: string): void {
    this.publicGroupsVisits++
    this.hasNewPublicGroups = false
    void this.api.markPublicGroupsSeen(listedAt).catch(() => {})
  }

  /**
   * Joins a public group (#15). The answer is saved like a `conversation.updated`, then a sync brings
   * the last messages. Returns the conversation's id, to open it.
   */
  async joinPublicGroup(conversationId: Uuid): Promise<Uuid> {
    const { conversation, members } = await this.api.joinConversation(conversationId)
    applyEvent(this.data, { id: 0, conversation_id: conversation.id, type: 'conversation.updated', payload: { conversation, members } }, this.me.id)
    await this.syncNow()
    return conversation.id
  }

  /** `GET /users` into the users (a registration emits no event): the people the list's search offers (#46). */
  async refreshDirectory(): Promise<void> {
    const { users } = await this.api.users()
    for (const user of users) this.data.users[user.id] = user
  }

  /** My direct conversation with someone, found or created, saved like a creation, then synced. Returns its id. */
  async startDirect(userId: Uuid): Promise<Uuid> {
    const { conversation, members } = await this.api.createDirect(userId)
    applyEvent(this.data, { id: 0, conversation_id: conversation.id, type: 'conversation.updated', payload: { conversation, members } }, this.me.id)
    await this.syncNow()
    return conversation.id
  }

  /** My name, already checked (`displayNameError`); everyone gets it through `user.updated`. */
  async updateDisplayName(name: string): Promise<void> {
    this.becomeMe(await this.api.updateProfile({ display_name: name.trim() }))
  }

  /** My photo, a JPEG made by the page; the server crops its square thumbnail (`purpose=avatar`). */
  async setAvatar(jpeg: Blob): Promise<void> {
    const upload = await this.api.upload(jpeg, 'avatar')
    this.becomeMe(await this.api.updateProfile({ avatar_media_id: upload.id }))
  }

  async removeAvatar(): Promise<void> {
    this.becomeMe(await this.api.updateProfile({ avatar_media_id: null }))
  }

  /** `GET /server/info`; an older server (404) gets its host as name. Another failure keeps what was known. */
  /** `GET /users/me`: what only I see of myself (`server_admin`). An older server (405) or a failure keeps me as I was. */
  async loadMe(): Promise<void> {
    try {
      const me = await this.api.me()
      if (!this.closed) this.becomeMe(me)
    } catch {
      // Kept as it was.
    }
  }

  async loadServerInfo(): Promise<void> {
    this.serverInfo = (await readServerInfo(() => this.api.serverInfo(), location.origin)) ?? this.serverInfo
  }

  /** « Mon serveur » (the administrator): only the changed fields. Everyone else gets `server.updated`. */
  async updateServerInfo(changes: { name?: string; short_name?: string; color?: string | null }): Promise<void> {
    this.serverInfo = await this.api.updateServerInfo(changes)
  }

  /** The server's icon, a square JPEG, uploaded like a profile photo. */
  async setServerIcon(jpeg: Blob): Promise<void> {
    const upload = await this.api.upload(jpeg, 'avatar')
    this.serverInfo = await this.api.setServerIcon(upload.id)
  }

  async removeServerIcon(): Promise<void> {
    this.serverInfo = await this.api.removeServerIcon()
  }

  /** « L'IA du serveur » (the administrator); null from a server without it (404). */
  async serverAi(): Promise<AiSettings | null> {
    try {
      return await this.api.serverAi()
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) return null
      throw e
    }
  }

  /** Saved, or back to the server's variables (null). The groups' switch follows `ai_service` at once. */
  async setServerAi(settings: AiSettingsRequest | null): Promise<AiSettings> {
    const saved = settings ? await this.api.setServerAi(settings) : await this.api.resetServerAi()
    if (this.serverInfo) this.serverInfo = { ...this.serverInfo, ai_service: saved.service }
    return saved
  }

  testServerAi(settings: AiSettingsRequest): Promise<AiTest> {
    return this.api.testServerAi(settings)
  }

  devices(): Promise<Device[]> {
    return this.api.devices().then((answer) => answer.devices)
  }

  /** « Inviter quelqu'un » (spec 2026-12-27): my running invitations, the most recent first. */
  invites(): Promise<Invite[]> {
    return this.api.invites().then((answer) => answer.invites)
  }

  createInvite(uses: number): Promise<Invite> {
    return this.api.createInvite(uses)
  }

  revokeInvite(code: string): Promise<void> {
    return this.api.revokeInvite(code)
  }

  /** Signs a device out; this browser's own revocation ends the session here too. */
  async revokeDevice(device: Device): Promise<void> {
    await this.api.revokeDevice(device.id)
    if (device.current) this.died()
  }

  /** A new group (title already checked), saved like a creation, then synced. Returns its id, to open it. */
  async createGroup(title: string, memberIds: Uuid[], isPublic: boolean): Promise<Uuid> {
    const { conversation, members } = await this.api.createGroup(title.trim(), memberIds, isPublic ? 'public' : 'private')
    applyEvent(this.data, { id: 0, conversation_id: conversation.id, type: 'conversation.updated', payload: { conversation, members } }, this.me.id)
    await this.syncNow()
    return conversation.id
  }

  /** Group admins: the person (or an AI) joins; the sync brings the member and the « a rejoint » line. */
  async addMember(conversationId: Uuid, userId: Uuid): Promise<void> {
    await this.api.addMember(conversationId, userId)
    await this.syncNow()
  }

  async renameGroup(conversationId: Uuid, title: string): Promise<void> {
    this.data.conversations[conversationId] = await this.api.updateConversation(conversationId, { title: title.trim() })
  }

  /** A JPEG made by the page, uploaded as an avatar (square thumbnail), then set (admins). */
  async setGroupPhoto(conversationId: Uuid, jpeg: Blob): Promise<void> {
    const upload = await this.api.upload(jpeg, 'avatar')
    this.data.conversations[conversationId] = await this.api.updateConversation(conversationId, { avatar_media_id: upload.id })
  }

  /** An emoji in place of a photo (admins), picked with the reaction picker: the server removes the photo. */
  async setGroupEmoji(conversationId: Uuid, emoji: string): Promise<void> {
    const conversation = await this.api.updateConversation(conversationId, { avatar_emoji: emoji })
    this.data.conversations[conversationId] = conversation
    // A server older than the group emoji ignores the field and answers without it.
    if (conversation.avatar_emoji == null) throw new Error(OLD_SERVER)
  }

  /** Back to the group symbol: removes the photo or the emoji, whichever is set (an older server clears the photo). */
  async removeGroupPicture(conversationId: Uuid): Promise<void> {
    this.data.conversations[conversationId] = await this.api.updateConversation(conversationId, { avatar_media_id: null, avatar_emoji: null })
  }

  /** My « Sourdine » (null: off), shown at once; a refusal puts the previous one back and throws. */
  async mute(conversationId: Uuid, mutedUntil: string | null): Promise<void> {
    const member = this.data.members[conversationId]?.[this.me.id]
    const before = member?.muted_until ?? null
    if (member) member.muted_until = mutedUntil
    try {
      await this.api.mute(conversationId, mutedUntil)
    } catch (error) {
      const now = this.data.members[conversationId]?.[this.me.id]
      if (now) now.muted_until = before
      throw error
    }
  }

  /**
   * A list of quick reactions (null: removed, the next level applies). My general list goes through
   * `saveQuickReactions`; mine for one conversation is shown at once and goes back to the server's when
   * refused; the group's (admins) is the conversation the server answers.
   */
  async saveQuickReactionsFor(scope: QuickScope, conversationId: Uuid, emojis: string[] | null): Promise<void> {
    const list = emojis === null ? null : sanitizedQuickReactions(emojis)
    if (list !== null && list.length === 0) return
    if (scope === 'mine') return this.saveQuickReactions(list)
    if (scope === 'group') {
      const conversation = this.data.conversations[conversationId]
      const before = conversation?.quick_reactions ?? null
      if (conversation) conversation.quick_reactions = list
      try {
        this.data.conversations[conversationId] = await this.api.updateConversation(conversationId, { quick_reactions: list })
      } catch (error) {
        const now = this.data.conversations[conversationId]
        if (now) now.quick_reactions = before
        throw error
      }
      return
    }
    const others = (this.quick?.conversations ?? []).filter((c) => c.conversation_id !== conversationId)
    this.quick = { global: this.quick?.global ?? null, conversations: list ? [...others, { conversation_id: conversationId, emojis: list }] : others }
    try {
      await this.api.setConversationQuickReactions(conversationId, list)
    } catch (error) {
      await this.loadQuickReactions()
      throw error
    }
  }

  /** Gives or takes the admin role (admins; mine included). Everyone gets it through `member.updated`. */
  async setMemberRole(conversationId: Uuid, userId: Uuid, role: Role): Promise<void> {
    await this.groupRoles(conversationId, () => this.api.setMemberRole(conversationId, userId, role))
    await this.syncNow()
  }

  /** My nickname and title in a group (#261), shown at once; the server's `member.updated` follows. Throws when refused. */
  async setNickname(conversationId: Uuid, nickname: string | null, title: string | null): Promise<void> {
    const fields = cleanNickname(this.me.display_name, nickname, title)
    await this.api.setNickname(conversationId, fields.nickname, fields.title)
    const mine = this.data.members[conversationId]?.[this.me.id]
    if (mine) Object.assign(mine, fields)
  }

  /** The owner hands the group to another human member; I stay admin. */
  async transferOwner(conversationId: Uuid, userId: Uuid): Promise<void> {
    await this.groupRoles(conversationId, () => this.api.transferOwner(conversationId, userId))
    await this.syncNow()
  }

  /** Role of the people added from now on (admins). */
  async setNewMemberRole(conversationId: Uuid, role: Role): Promise<void> {
    const conversation = await this.api.updateConversation(conversationId, { new_member_role: role })
    // A server that ignores the field answers without it.
    if (conversation.new_member_role !== role) throw new Error(UNAVAILABLE)
    this.data.conversations[conversation.id] = conversation
  }

  async removeMember(conversationId: Uuid, userId: Uuid): Promise<void> {
    await this.api.removeMember(conversationId, userId)
    await this.syncNow()
  }

  /** The owner names `newOwner` first while other people stay (the server refuses otherwise). */
  async leaveGroup(conversationId: Uuid, newOwner: Uuid | null = null): Promise<void> {
    if (newOwner) await this.transferOwner(conversationId, newOwner)
    await this.removeMember(conversationId, this.me.id)
  }

  private async groupRoles(conversationId: Uuid, call: () => Promise<void>): Promise<void> {
    try {
      await call()
    } catch (e) {
      const ownerKnown = (this.data.conversations[conversationId]?.owner_user_id ?? null) !== null
      throw isOldServer(e, ownerKnown) ? new Error(UNAVAILABLE) : e
    }
  }

  /**
   * Reads up to the conversation's last message (the screen shows it, the tab is visible). `markedAtOpen`:
   * the conversation was marked « non lu » when the screen opened, so the read is sent even with nothing new,
   * to clear the mark. Shown read at once; a failure is dropped.
   */
  async markRead(conversationId: Uuid, markedAtOpen = false, upTo: number | null = null): Promise<void> {
    const conversation = this.data.conversations[conversationId]
    const member = this.data.members[conversationId]?.[this.me.id]
    if (!conversation) return
    // `upTo`: the newest message shown, when the screen is left (F3): what came after was not seen.
    const seq = upTo === null ? conversation.last_seq : Math.min(upTo, conversation.last_seq)
    if (!member || !readDue(seq, member.last_read_seq, member.marked_unread === true, markedAtOpen)) return
    if (seq > member.last_read_seq) member.last_read_seq = seq
    await this.sendRead(conversationId, seq).catch(() => {})
  }

  /** « Marquer comme lu » (menu of the list): up to the last message, and my mark goes. Throws when refused. */
  async markConversationRead(conversationId: Uuid): Promise<void> {
    const conversation = this.data.conversations[conversationId]
    if (conversation) await this.sendRead(conversationId, conversation.last_seq)
  }

  /** « Marquer comme non lu » (menu of the list): my read position stays, the row shows a dot. Throws when refused. */
  async markUnread(conversationId: Uuid): Promise<void> {
    await this.api.markUnread(conversationId)
    const member = this.data.members[conversationId]?.[this.me.id]
    if (member) member.marked_unread = true
  }

  /** `PUT …/read`: the answer is my stored position, and every read clears my mark on the server. */
  private async sendRead(conversationId: Uuid, seq: number): Promise<void> {
    const answer = await this.api.markRead(conversationId, seq)
    // Read again after the wait: a snapshot may have replaced the member meanwhile.
    const member = this.data.members[conversationId]?.[this.me.id]
    if (!member) return
    if (answer.seq > member.last_read_seq) member.last_read_seq = answer.seq
    member.marked_unread = false
  }

  /** Loads the page before the oldest loaded message (50 messages, 100 to reach an old one); false when there is nothing older. */
  async loadOlder(conversationId: Uuid, limit?: number): Promise<boolean> {
    const oldest = messagesOf(this.data, conversationId)[0]
    if (!oldest || oldest.seq <= 1) return false
    const page = await this.api.history(conversationId, oldest.seq, limit)
    addHistory(this.data, page)
    this.scheduleSave()
    return page.messages.length > 0 && page.messages[0].seq > 1
  }

  /** At most one typing frame every 3 s while the composer changes. */
  typingIn(conversationId: Uuid): void {
    const now = Date.now()
    if (now - this.lastTypingSent < 3_000) return
    this.lastTypingSent = now
    this.live.typing(conversationId)
  }

  /** Offline keeps the last list; a 404 (an older server) empties it, so « / » opens no menu. */
  async loadCommands(): Promise<void> {
    try {
      this.commands = await this.api.commands()
    } catch (e) {
      if (!(e instanceof ApiError && e.status === 404)) return
      this.commands = []
    }
    storeCommands(this.commands)
  }

  async loadQuickReactions(): Promise<void> {
    this.quick = await this.api.quickReactions().catch(() => this.quick)
  }

  // Terms of use, reports and blocks (#3, docs/superpowers/specs/2026-12-26-report-block-design.md).

  /** Accepts the terms of use; shown at once, the server's `settings.changed` follows. Throws the server's refusal. */
  async acceptTerms(): Promise<void> {
    await this.api.acceptTerms()
    this.patchSettings({ terms_accepted: true })
  }

  /** Reports a message to the server's operator; `reason` trimmed, null for none. Throws the server's refusal. */
  reportMessage(messageId: Uuid, reason: string | null): Promise<void> {
    return this.api.reportMessage(messageId, reason)
  }

  /** Blocks or unblocks a person; shown at once once the server agreed. Throws the server's refusal. */
  async setBlocked(userId: Uuid, block: boolean): Promise<void> {
    if (block) await this.api.blockUser(userId)
    else await this.api.unblockUser(userId)
    const others = (this.settings?.blocked_user_ids ?? []).filter((id) => id !== userId)
    this.patchSettings({ blocked_user_ids: block ? [...others, userId] : others })
    this.writeRefused = {}
  }

  /** A change the server already made, shown before its `settings.changed` arrives. */
  private patchSettings(changes: Partial<Settings>): void {
    if (this.settings) this.settings = { ...this.settings, ...changes }
    if (this.serverSettings) this.serverSettings = { ...this.serverSettings, ...changes }
  }

  /** A failure (404 from an older server, offline) keeps what is there. */
  async loadSettings(): Promise<void> {
    let settings: Settings
    try {
      settings = this.fromServer(await this.api.settings())
    } catch {
      return
    }
    this.serverSettings = settings
    this.settings = settings
    // My settings changed (`settings.changed`, maybe from another device): « Tu ne peux pas écrire… » is forgotten,
    // the app cannot know when the other unblocks (#3).
    this.writeRefused = {}
    // The choice this browser kept on its own before #32 is forgotten, never sent: since the server's
    // reset of 2026-10-20, whatever it holds was chosen on some device and must win.
    forgetLegacy()
  }

  private async flushQuickReactions(): Promise<void> {
    while (this.pendingQuick) {
      const { emojis } = this.pendingQuick
      this.pendingQuick = null
      try {
        await this.api.setQuickReactions(emojis)
      } catch {
        this.syncError = 'Réactions rapides non enregistrées'
        await this.loadQuickReactions()
      }
    }
  }

  private applyUpdated(message: Message): void {
    applyEvent(this.data, { id: 0, conversation_id: message.conversation_id, type: 'message.updated', payload: { message } }, this.me.id)
    this.scheduleSave()
  }

  private deliver(message: Message): void {
    // A send went through (a retry once the block was lifted): the composer comes back.
    if (this.writeRefused[message.conversation_id]) delete this.writeRefused[message.conversation_id]
    try {
      applyEvent(this.data, { id: 0, conversation_id: message.conversation_id, type: 'message.new', payload: { message } }, this.me.id)
      this.scheduleSave()
    } catch {
      void this.syncNow()
    }
  }

  private frame(frame: ServerFrame): void {
    switch (frame.type) {
      case 'poke':
        void this.syncNow()
        break
      case 'presence':
        if (frame.online) this.online[frame.user_id] = true
        else delete this.online[frame.user_id]
        break
      case 'typing':
        if (frame.user_id === this.me.id) break
        if (!this.typing[frame.conversation_id]) this.typing[frame.conversation_id] = {}
        this.typing[frame.conversation_id][frame.user_id] = Date.now() + TYPING_TTL_MS
        break
    }
  }

  private expireTyping(): void {
    const now = Date.now()
    for (const [conversationId, users] of Object.entries(this.typing)) {
      for (const [userId, until] of Object.entries(users)) if (until <= now) delete users[userId]
      if (!Object.keys(users).length) delete this.typing[conversationId]
    }
  }

  private died(): void {
    this.stop()
    // The session ended on the server: whoever signs in next on this browser must not get my pushes (#70).
    void unsubscribeFromPush()
    void this.forget()
    this.onSignedOut()
  }
}

function forgetLegacy(): void {
  try {
    localStorage.removeItem(LEGACY_SHOW_OTHERS_KEY)
  } catch {
    // Storage blocked: nothing was kept there either.
  }
}

const COMMANDS_KEY = 'bije.commands'

/** The « / » list kept by this browser: the menu opens before the first answer. Storage can be refused. */
function storedCommands(): SlashCommand[] {
  try {
    const kept = JSON.parse(localStorage.getItem(COMMANDS_KEY) ?? '[]')
    return Array.isArray(kept) ? kept : []
  } catch {
    return []
  }
}

function storeCommands(commands: SlashCommand[]): void {
  try {
    localStorage.setItem(COMMANDS_KEY, JSON.stringify(commands))
  } catch {
    // Not kept: the next page load asks again.
  }
}
