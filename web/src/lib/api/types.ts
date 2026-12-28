// The server's JSON, as written in docs/superpowers/research/2026-09-30-server-api.md and
// contract/fixtures/. Unknown keys are ignored; fields added later are optional here.

export type Uuid = string
export type Timestamp = string

export interface User {
  id: Uuid
  display_name: string
  avatar_media_id: Uuid | null
  /** `system`: the server's own account « bije_app » (#213), never offered, never a member. */
  kind: 'human' | 'bot' | 'system'
  bubble_color?: string | null
  text_color?: string | null
  font?: string | null
  /** The account was deleted (#86): kept as the author of past messages, never offered. Absent = false. */
  deleted?: boolean
}

/** Me, as only I see myself (`MeDto`): the `user` of `GET /users/me`, of the session, of `PATCH /users/me`. */
export interface Me extends User {
  /** I am the server's administrator (« Mon serveur »). Absent from an older server: false. */
  server_admin?: boolean
}

/** `GET /server/info` (public, multi-server spec 2026-12-27): the server's name, short name, colour and icon. */
export interface ServerInfo {
  /** 1 to 60 characters. */
  name: string
  /** 1 to 12 characters. */
  short_name: string
  /** One of the palette's 8 colours; null: none, derived from the address. */
  color: string | null
  /** `<PUBLIC_URL>/server/icon?v=…`; null: the short name's first letter on the colour. */
  icon_url: string | null
  updated_at: Timestamp
  /** The outside AI service; null: the AI runs at home, or there is none. Absent from an older server: null. */
  ai_service?: AiService | null
}

/** The company the AI's requests go to. */
export interface AiService {
  /** What `Conversation.ai_cloud_provider` equals once allowed. */
  id: string
  name: string
}

export type AiFailureKind = 'quota' | 'auth' | 'rate_limited' | 'overloaded' | 'unreachable' | 'model' | 'too_long' | 'refused' | 'rejected' | 'malformed'
  | 'cancelled' | 'timeout' | 'no_runtime' | 'crashed'

export interface AiProviderInfo {
  id: string
  name: string
  needs_key: boolean
  needs_url: boolean
  /** `search`: the whole internet; `pages`: only the pages linked in the conversation. */
  web: string
  code: boolean
  /** The default first; any other id may be typed. */
  models: string[]
}

export interface AiUsage {
  today: number
  daily_limit: number | null
  month: number
  month_input_tokens: number
  month_output_tokens: number
}

/** `GET /server/ai` (the administrator): never the key. */
export interface AiSettings {
  /** Chosen in « Mon serveur »; false: from the server's variables. */
  saved: boolean
  /** An id of `providers`, or `none`. */
  provider: string
  model: string
  base_url: string | null
  has_key: boolean
  key_lost: boolean
  web: boolean
  code: boolean
  service: AiService | null
  last_failure: { kind: AiFailureKind; status: number | null; at: Timestamp } | null
  usage: AiUsage
  providers: AiProviderInfo[]
}

export interface AiSettingsRequest {
  provider: string
  model?: string
  base_url?: string | null
  /** Absent: the saved key, for the same provider and address; null: none. */
  api_key?: string | null
  web: boolean
  code: boolean
}

export interface AiTest {
  ok: boolean
  kind: AiFailureKind | null
  status: number | null
  detail: string | null
  duration_ms: number
  web: boolean
  code: boolean
}

export interface Conversation {
  id: Uuid
  kind: 'direct' | 'group'
  title: string | null
  avatar_media_id: Uuid | null
  /** The group's emoji, drawn instead of a photo; null with a photo and in a direct conversation. Absent from older servers: none. */
  avatar_emoji?: string | null
  last_seq: number
  created_at: Timestamp
  quick_reactions?: string[] | null
  king_user_id?: Uuid | null
  description?: string | null
  ai_instructions?: string | null
  /** The group's owner, always an admin; null for a direct conversation, a group without humans, older servers. */
  owner_user_id?: Uuid | null
  /** Role of the humans added from now on; null for a direct conversation and older servers. */
  new_member_role?: 'admin' | 'member' | null
  /** Public groups (#15). Absent from older servers: private. A direct conversation is always private. */
  visibility?: Visibility
  /** The group's AI memory is on. Absent from older servers: the memory section stays hidden. */
  ai_memory_enabled?: boolean
  /** External AI agents (MCP) cannot see it: the group's flag, or either member's refusal in a direct conversation.
   *  Absent from older servers: the switch stays hidden. */
  agents_blocked?: boolean
  /** The outside AI service an admin allowed to read this group (`AiService.id`), null: none. Absent from older servers. */
  ai_cloud_provider?: string | null
  /** The Bijou whose discussion this is; null or absent (older servers) for any other conversation. */
  bijou_id?: Uuid | null
}

export type Visibility = 'private' | 'public'

/** A group of `GET /conversations/public` (#15): what anyone signed in sees before joining. */
export interface PublicConversation {
  id: Uuid
  /** A group always has one; the column allows null, and so does the server's description. */
  title: string | null
  avatar_media_id: Uuid | null
  /** The group's emoji, drawn instead of a photo. Absent from older servers: none. */
  avatar_emoji?: string | null
  description: string | null
  /** Human members only (the AI is not counted): 0 once every human left. */
  member_count: number
  is_member: boolean
  /** I am not in it and it became public since my last visit of the list. Absent from older servers: false. */
  is_new?: boolean
  /** The last visible message (no system line, nothing deleted), however old; null without any. */
  last_message_at?: Timestamp | null
  /** Messages a month over the last 8 weeks, rounded. Absent from older servers: no activity is shown. */
  messages_per_month?: number
  /** Messages of each of the last 8 weeks, the oldest first (the last one ends now). */
  activity?: number[]
}

/** `GET /conversations/public`. */
export interface PublicConversations {
  conversations: PublicConversation[]
  /** When the server read the list; sent back to `PUT /conversations/public/seen`. Absent from older servers. */
  listed_at?: Timestamp
}

/** The answer of `POST /conversations` and `POST /conversations/{id}/join`. */
export interface ConversationWithMembers {
  conversation: Conversation
  members: Member[]
  /** Creating a group: the people asked for but not added, because they blocked me (#3). Absent from older servers. */
  skipped_member_ids?: Uuid[]
}

export interface Member {
  conversation_id: Uuid
  user_id: Uuid
  role: 'admin' | 'member'
  joined_at: Timestamp
  last_read_seq: number
  muted_until: Timestamp | null
  /** « Marquer comme non lu »: set by `PUT …/unread`, cleared by any `PUT …/read`. Absent from older servers: false. */
  marked_unread?: boolean
  /** This member refuses external AI agents in this direct conversation; always false in a group. Absent from older servers: false. */
  agents_blocked?: boolean
  /** This member's name in this group (#261), set by `PUT …/nickname`; never in a direct conversation. Absent from older servers: null. */
  nickname?: string | null
  /** A short label shown after this member's name in this group (#261). Absent from older servers: null. */
  title?: string | null
}

/** A voice message's length and transcript (#14). */
export interface Voice {
  duration_ms: number
  status: 'pending' | 'done' | 'failed'
  /** null until done; '' when no speech was detected. */
  transcript: string | null
  /** Only past a minute, when the AI could make one. */
  summary: string | null
  /** The server deleted the audio (retention): « Audio expiré ». */
  audio_expired: boolean
}

/** The file of a file message: the name the sender gave, its size in bytes, its declared type. */
export interface MessageFile {
  name: string
  size: number
  mime: string
}

/** The picture of an image message (#13): stored type, size, and whether it moves (GIF or WebP kept as is). */
export interface MessageImage {
  mime: string
  width: number
  height: number
  animated: boolean
}

/** The video of a video message (docs/superpowers/specs/2026-11-12-video-messages-design.md): its length, its display
 * size (0 when unknown), its weight; `poster`: a still is served by `GET /media/{id}/thumb`. */
export interface MessageVideo {
  duration_ms: number
  width: number
  height: number
  size: number
  mime: string
  poster: boolean
}

/** One result of `GET /gifs/trending` or `/gifs/search` (#13). */
export interface GifItem {
  id: string
  title: string
  width: number
  height: number
}

export interface GifPage {
  items: GifItem[]
  has_next: boolean
}

export interface Message {
  id: Uuid
  conversation_id: Uuid
  seq: number
  author_id: Uuid
  kind: 'text' | 'image' | 'system' | 'voice' | 'file' | 'poll' | 'bijou' | 'video'
  body: string
  media_id: Uuid | null
  reply_to_id: Uuid | null
  client_id: string | null
  created_at: Timestamp
  edited_at: Timestamp | null
  deleted_at: Timestamp | null
  /** Voice messages only (#14); absent from older servers. */
  voice?: Voice | null
  /** The card of the first link of the body, once the server has read the page (absent from older servers). */
  link_preview?: LinkPreview | null
  /** File messages only, null once deleted; absent from older servers. */
  file?: MessageFile | null
  /** Image messages only (#13), null once deleted; absent from older servers (a still photo then). */
  image?: MessageImage | null
  /** Video messages only, null once deleted; absent from older servers. */
  video?: MessageVideo | null
  /** Sent by the author's AI agent (MCP): « via l'IA de … » under the bubble. Absent from older servers. */
  via_agent?: boolean
  /** A « /rappel » still waiting (#267): when the message comes back; null once it came back. Absent from older servers. */
  remind_at?: Timestamp | null
  /** A « /traduire » (docs/superpowers/specs/2026-11-04-translate-command-design.md): its mark under the bubble; null
   * once edited. Absent from older servers. */
  translation?: Translation | null
  /** Poll messages only, null once deleted; absent from older servers. */
  poll?: Poll | null
  /** Bijou cards only; absent from older servers (the fallback body is shown). */
  bijou?: BijouCard | null
}

/** A translated message: `own` = the author's, `original` the text as written; `quoted` = a reader's translation of
 * the quoted message, `original` null. `label` (« 🌐 Traduit du français ») is shown as given. */
export interface Translation {
  kind: 'own' | 'quoted'
  /** null when the detected language is not in the server's list. */
  from: string | null
  to: string
  label: string
  original: string | null
}

/** `POST /messages/{id}/translation`: a message translated for me alone (« Traduction privée »). */
export interface PrivateTranslationResp {
  message_id: Uuid
  to: string
  /** null when the detected language is not in the server's list. */
  from: string | null
  /** « 🌐 Traduit de l'anglais », shown as given. */
  label: string
  text: string
}

/** What this browser keeps of a private translation, by message id. */
export type PrivateTranslation = Omit<PrivateTranslationResp, 'message_id'>

/** `GET /translation/languages`: what « Traduire en… » offers, French names. */
export interface TranslationLanguage {
  code: string
  name: string
}

/** A poll (docs/superpowers/specs/2026-10-17-polls-design.md). */
export interface Poll {
  question: string
  multiple: boolean
  anonymous: boolean
  allow_add: boolean
  closes_at: Timestamp | null
  closed_at: Timestamp | null
  /** People who voted, not votes. */
  voter_count: number
  options: PollOption[]
  /** My answers: only in answers made for me (send, history, snapshot, vote); absent from shared events. */
  my_votes?: Uuid[]
}

export interface PollOption {
  id: Uuid
  text: string
  votes: number
  /** Null in an anonymous poll. */
  voters: Uuid[] | null
  added_by: Uuid | null
}

/** Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md). An unknown value reads as no answer. */
export type BijouStatus = 'invited' | 'going' | 'maybe' | 'declined'

export interface BijouCounts {
  going: number
  maybe: number
  invited: number
}

/** A Bijou's photo: `GET /media/{id}`, its square thumbnail `GET /media/{id}/thumb`. */
export interface Banner {
  id: Uuid
  width: number | null
  height: number | null
}

export interface BijouResponse {
  user_id: Uuid
  status: BijouStatus
  invited_by: Uuid | null
}

/** `GET /bijoux/{id}` and every Bijou route: only for someone who sees it. Times in UTC. */
export interface Bijou {
  id: Uuid
  /** Its discussion. */
  conversation_id: Uuid
  origin_conversation_id: Uuid | null
  owner_id: Uuid
  /** The human admins of the discussion, the owner first. */
  organizer_ids: Uuid[]
  title: string
  description: string | null
  location: string | null
  starts_at: Timestamp
  ends_at: Timestamp | null
  banner: Banner | null
  visibility: Visibility
  guests_can_invite: boolean
  cancelled_at: Timestamp | null
  counts: BijouCounts
  /** By last change, then user id (« Non » included). */
  responses: BijouResponse[]
  /** null without an answer row (a public Bijou). */
  my_status: BijouStatus | null
  created_at: Timestamp
  updated_at: Timestamp
}

/**
 * `Message.bijou`. `visible: false` is the reduced card of a private Bijou (title, start, banner only):
 * « 🔒 Sur invitation ». `my_status` is only in answers made for me; absent from shared events.
 */
export interface BijouCard {
  id: Uuid
  title: string
  starts_at: Timestamp
  ends_at: Timestamp | null
  location: string | null
  banner: Banner | null
  visibility: Visibility
  cancelled: boolean
  counts: BijouCounts | null
  going_preview: Uuid[]
  header: 'created' | 'shared'
  visible: boolean
  my_status?: BijouStatus | null
}

/** `GET /bijoux/suggestions`: « Qui est chaud ? », for its proposer only. */
export interface BijouSuggestion {
  id: Uuid
  conversation_id: Uuid
  source_message_id: Uuid
  title: string
  starts_at: Timestamp | null
  location: string | null
  /** Who said yes, never the proposer. */
  yes_user_ids: Uuid[]
  created_at: Timestamp
}

/** `GET /me/calendar-feed`: my secret Agenda Bije address. */
export interface CalendarFeed {
  url: string
  https_url: string
  /** The « subscribe » sheet was shown once already. */
  offered: boolean
}

export interface BijouPage {
  bijoux: Bijou[]
  /** The cursor of the next page, for `before`; null on the last one. */
  next: string | null
}

/** `POST /bijoux`. */
export interface NewBijou {
  client_id: string
  title: string
  description?: string | null
  location?: string | null
  starts_at: Timestamp
  ends_at?: Timestamp | null
  banner_media_id?: Uuid | null
  visibility?: Visibility
  guests_can_invite?: boolean
  origin_conversation_id?: Uuid | null
  invite_user_ids: Uuid[]
  invite_origin_members: boolean
  suggestion_id?: Uuid | null
}

/** `PATCH /bijoux/{id}`: absent fields are left alone, null clears `description`, `location`, `ends_at`, `banner_media_id`. */
export interface BijouEdit {
  title?: string
  description?: string | null
  location?: string | null
  starts_at?: Timestamp
  ends_at?: Timestamp | null
  banner_media_id?: Uuid | null
  visibility?: Visibility
  guests_can_invite?: boolean
}

/** The `poll` of a send. */
export interface NewPoll {
  question: string
  options: string[]
  multiple: boolean
  anonymous: boolean
  allow_add: boolean
  closes_at: Timestamp | null
}

/** Every key is present; `null` when the page does not say. `image_*` are all null without an image. */
export interface LinkPreview {
  url: string
  site_name: string | null
  title: string | null
  description: string | null
  image_media_id: Uuid | null
  image_width: number | null
  image_height: number | null
}

export interface Reaction {
  message_id: Uuid
  user_id: Uuid
  emoji: string
  created_at: Timestamp
}

export interface Snapshot {
  users: User[]
  conversations: Conversation[]
  members: Member[]
  messages: Message[]
  reactions: Reaction[]
}

export type SyncEvent =
  | { id: number; conversation_id: Uuid | null; type: 'message.new' | 'message.updated'; payload: { message: Message } }
  | { id: number; conversation_id: Uuid | null; type: 'reaction.set' | 'reaction.unset'; payload: { conversation_id: Uuid; message_id: Uuid; user_id: Uuid; emoji: string }; created_at?: Timestamp }
  | { id: number; conversation_id: Uuid | null; type: 'read.updated'; payload: { conversation_id: Uuid; user_id: Uuid; seq: number } }
  | { id: number; conversation_id: Uuid | null; type: 'conversation.updated'; payload: { conversation: Conversation; members?: Member[]; users?: User[]; messages?: Message[]; reactions?: Reaction[] } }
  | { id: number; conversation_id: Uuid | null; type: 'member.added'; payload: { conversation_id: Uuid; member: Member; user?: User } }
  | { id: number; conversation_id: Uuid | null; type: 'member.updated'; payload: { conversation_id: Uuid; member: Member } }
  | { id: number; conversation_id: Uuid | null; type: 'member.removed'; payload: { conversation_id: Uuid; user_id: Uuid } }
  | { id: number; conversation_id: Uuid | null; type: 'user.updated'; payload: { user: User } }
  | { id: number; conversation_id: Uuid | null; type: 'bijou.changed'; payload: { bijou_id: Uuid } }
  | { id: number; conversation_id: Uuid | null; type: 'bijou_suggestion.changed'; payload: { conversation_id: Uuid } }
  | { id: number; conversation_id: Uuid | null; type: string; payload: unknown }

export interface SyncResponse {
  events: SyncEvent[]
  snapshot: Snapshot | null
  cursor: number
  has_more: boolean
}

/** `GET /devices`: a device signed in to my account (this browser is one of them, `current`). */
export interface Device {
  id: Uuid
  name: string | null
  /** An APNs or an FCM token: the device gets pushes. */
  has_push: boolean
  created_at: Timestamp
  last_seen_at: Timestamp
  current: boolean
}

export interface WebSession {
  user: Me
  device_id: Uuid
}

/** GET /devices/web-push-key (#70): the VAPID public key, uncompressed P-256, base64url. */
export interface WebPushKey {
  public_key: string
}

export interface MessagesPage {
  messages: Message[]
  reactions: Reaction[]
}

export interface Upload {
  id: Uuid
  width: number
  height: number
  size: number
  mime: string
  /** Voice uploads only (#14): null for the others. */
  duration_ms?: number | null
  /** File uploads only: the name the server kept. */
  file_name?: string | null
}

export interface QuickReactions {
  global: string[] | null
  conversations: { conversation_id: Uuid; emojis: string[] }[]
}

/** My settings, the same on every device of my account (`GET /settings`). */
export interface Settings {
  /** « Afficher les styles des autres » (#32), my general choice. */
  show_others_styles: boolean
  /** My own choice for some conversations, which wins over the general one there. */
  conversations: ConversationSettings[]
  /** « Enregistrer les photos reçues » (phones only, the web does not save on its own); absent from older servers. */
  auto_save_photos?: boolean
  /** My own choice for some conversations, over `auto_save_photos`; absent from older servers. */
  auto_save_photos_overrides?: { conversation_id: Uuid; auto_save_photos: boolean }[]
  /** The terms of use are accepted (#3); false: the blocking « Conditions d'utilisation » first. Absent from older servers. */
  terms_accepted?: boolean
  /** The people I blocked (#3), oldest first; private. Absent from older servers: none. */
  blocked_user_ids?: Uuid[]
}

export interface ConversationSettings {
  conversation_id: Uuid
  show_others_styles: boolean
}

/** A tab of « Médias, liens et fichiers » (`GET /conversations/{id}/shared`). */
export type SharedTab = 'media' | 'links' | 'files'

/** A page of a tab, newest first. `next_before`: the `before` of the next page, null when nothing is older (a
 * page of « Liens » may be short and still have one). */
export interface SharedPage {
  messages: Message[]
  next_before?: number | null
}

/** A page of `GET /search/messages` (#31), newest first. `next_before`: the id to pass as `before` for the next page,
 * null at the end. */
export interface SearchPage {
  messages: Message[]
  next_before: Uuid | null
}

/** `POST /search/ask`: « Demander à l'IA », an answer for me alone from my own messages. */
export interface AskAnswer {
  /** Plain text, 1 to 3 sentences. */
  answer: string
  /** The messages it rests on, 3 at most, in its order. */
  sources: Message[]
  /** The searches made, as worded. */
  queries: string[]
  model: string
  /** Some of my conversations were left out: an outside AI service may not read them. Absent from older servers: false. */
  partial?: boolean
}

/** `Settings` as the server sends them: one older than 2026-10-20 leaves `conversations` out. */
export type SettingsResp = Omit<Settings, 'conversations'> & { conversations?: ConversationSettings[] }

/** What `PATCH /settings` changes: the general settings only. */
export type SettingsChanges = Partial<Omit<Settings, 'conversations' | 'auto_save_photos_overrides' | 'terms_accepted' | 'blocked_user_ids'>>

export type ServerFrame =
  | { type: 'poke' }
  | { type: 'pong' }
  | { type: 'typing'; conversation_id: Uuid; user_id: Uuid }
  | { type: 'presence'; user_id: Uuid; online: boolean }

/** `GET /conversations/{id}/ai/memory`: what the AI remembers of a group, read-only. */
export interface AiMemory {
  enabled: boolean
  updated_at: Timestamp | null
  /** null outside a history backfill. */
  backfill: { done: number; total: number } | null
  /** One entry per member with memories, in the order members joined. */
  people: { user_id: Uuid; items: AiMemoryItem[] }[]
  topics: AiMemoryItem[]
  dynamics: AiMemoryItem[]
}

export interface AiMemoryItem {
  id: Uuid
  text: string
  updated_at: Timestamp
}

/** `POST /conversations/{id}/ai/summary`: my unread messages summed up, for me only. */
export interface SummaryResp {
  summary: string
  from_seq: number
  to_seq: number
  model: string
  unread_count: number
}

/** `GET /conversations/{id}/leaderboard`: reactions received since the group began, highest first. */
export interface Leaderboard {
  since: Timestamp
  entries: { user_id: Uuid; score: number }[]
  king_user_id: Uuid | null
}

export type StatsPeriod = 'week' | 'month' | 'all'

/** `GET /users/me/stats`. `received_previous` and `given_previous` are absent for `all`. */
export interface MyStats {
  period: StatsPeriod
  received: number
  given: number
  received_previous?: number
  given_previous?: number
  fans: { user_id: Uuid; count: number }[]
  favorites: { user_id: Uuid; count: number }[]
  top_received_emoji: string | null
  top_given_emoji: string | null
  star_message: { message_id: Uuid; conversation_id: Uuid; count: number; body: string; kind: string } | null
  crowns: Uuid[]
}

/** A « / » command (#267): `server` runs on the server from the text sent, `app` opens a screen of the app. */
export interface SlashCommand {
  name: string
  usage: string
  description: string
  kind: 'server' | 'app'
  /** Other names typed for it, never offered in the menu (`rappel`: `remind`). Absent from older servers. */
  aliases?: string[]
}

/** A pending reminder (#285): `shared` = `/rappel`, `personal` = `/rappelperso`, `quoted` = `/rappelatous`. */
export interface Reminder {
  id: Uuid
  conversation_id: Uuid
  kind: 'shared' | 'personal' | 'quoted'
  /** The text to remind; for `quoted`, the message's. */
  text: string
  due_at: Timestamp
  reply_to_id: Uuid | null
  message_id: Uuid | null
  created_at: Timestamp
}

/** `POST /commands/bijou-draft` (#319): the title and the start a « /bijou » text stands for. */
export interface BijouDraft {
  title: string
  starts_at: Timestamp | null
}

/** `GET /auth/setup`: the server still waits for its first account; a setup code (`SETUP_CODE`) is set. */
export interface AuthSetup {
  needs_first_account: boolean
  setup_code: boolean
}

/** One of my invitations (`POST /invites`, `GET /invites`). */
export interface Invite {
  code: string
  /** `<PUBLIC_URL>/invite/<code>`: the link to send. */
  link: string
  uses_left: number
  expires_at: Timestamp
  created_at: Timestamp
}

export interface InviteList {
  invites: Invite[]
}
