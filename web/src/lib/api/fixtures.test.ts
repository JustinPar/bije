import { describe, expect, it } from 'vitest'
import { readdirSync, readFileSync } from 'node:fs'
import type {
  AiMemory, AiSettings, AiTest, AskAnswer, AuthSetup, ServerInfo, Bijou, BijouDraft, BijouPage, BijouSuggestion, CalendarFeed, Conversation, ConversationWithMembers, Device, GifPage, Invite, InviteList, Leaderboard, Member, Message, MyStats, PrivateTranslationResp, PublicConversation, PublicConversations, QuickReactions, Reminder, SearchPage, ServerFrame, Settings, SharedPage, SummaryResp, SyncResponse, TranslationLanguage, Upload, User, WebPushKey, WebSession,
} from './types'
import { BIJE_APP_USER_ID, isSystem } from '../logic/people'
import { showOthersStylesIn } from '../logic/settings'

// Every client reads contract/fixtures (docs/superpowers/specs/2026-10-03-client-parity-design.md §5.2).
// The sync answers are applied by sync/data.test.ts; here, every file parses, and the formats the web
// reads have the fields it uses.
const dir = new URL('../../../../contract/fixtures/', import.meta.url)
const read = <T>(name: string): T => JSON.parse(readFileSync(new URL(`${name}.json`, dir), 'utf8'))

describe('contract fixtures', () => {
  it('every file is valid JSON', () => {
    const names = readdirSync(dir).filter((f) => f.endsWith('.json'))
    expect(names.length).toBeGreaterThan(15)
    for (const name of names) expect(() => JSON.parse(readFileSync(new URL(name, dir), 'utf8')), name).not.toThrow()
  })

  it('a new server and the invitations (spec 2026-12-27)', () => {
    expect(read<AuthSetup>('auth_setup')).toEqual({ needs_first_account: true, setup_code: true })
    const invite = read<Invite>('invite')
    expect(invite.link).toBe(`https://bije.example.org/invite/${invite.code}`)
    expect(typeof invite.uses_left).toBe('number')
    expect(Number.isNaN(Date.parse(invite.expires_at))).toBe(false)
    expect(read<InviteList>('invite_list').invites.map((i) => i.uses_left)).toEqual([10, 1])
  })

  it('the server’s appearance (multi-server spec 2026-12-27)', () => {
    const info = read<ServerInfo>('server_info')
    expect(info).toMatchObject({ name: 'Asso du quartier', short_name: 'Asso', color: '#7c3aed' })
    expect(info.icon_url).toMatch(/^https:\/\/bije\.example\.org\/server\/icon\?v=/)
  })

  it('the server’s AI, for its administrator: never the key', () => {
    expect(read<ServerInfo>('server_info').ai_service).toEqual({ id: 'mistral', name: 'Mistral' })
    const ai = read<AiSettings>('server_ai')
    expect(ai).toMatchObject({ saved: true, provider: 'mistral', has_key: true, key_lost: false, service: { id: 'mistral' }, last_failure: { kind: 'quota', status: 402 } })
    expect(ai.providers.find((p) => p.id === ai.provider)?.models).toContain(ai.model)
    expect(JSON.stringify(ai)).not.toContain('api_key')
    expect(read<AiTest>('server_ai_test')).toMatchObject({ ok: false, kind: 'quota', detail: 'Insufficient credits' })
  })

  it('the formats the web reads have the fields it uses', () => {
    expect(read<WebPushKey>('web_push_key').public_key).toMatch(/^[A-Za-z0-9_-]{87}$/)
    const session = read<WebSession>('web_session')
    expect(typeof session.user.display_name).toBe('string')
    expect(typeof session.device_id).toBe('string')
    const message = read<Message>('message')
    expect(typeof message.seq).toBe('number')
    expect(['text', 'image', 'system', 'voice', 'file', 'poll', 'bijou', 'video']).toContain(message.kind)
    expect(message.file).toBeNull()
    expect(message.link_preview).toEqual({
      url: 'https://www.exemple.fr/article', site_name: 'Exemple', title: 'Titre de la page',
      description: 'Début de la description.', image_media_id: 'd0000000-0000-4000-8000-000000000007',
      image_width: 1200, image_height: 630,
    })
    // « /traduire »: the mark and the original; an older message has none (an older server: absent).
    expect(read<Message>('translated_message').translation).toEqual({
      kind: 'own', from: 'fr', to: 'en', label: '🌐 Traduit du français', original: 'On se voit samedi ?',
    })
    expect(message.translation ?? null).toBeNull()
    // « Traduction privée »: the answer for me alone, and the languages of « Traduire en… ».
    expect(read<PrivateTranslationResp>('private_translation')).toEqual({
      message_id: 'a0000000-0000-4000-8000-000000000005', to: 'fr', from: 'en', label: '🌐 Traduit de l\'anglais', text: 'On se voit samedi ?',
    })
    const languages = read<TranslationLanguage[]>('translation_languages')
    expect(languages[0]).toEqual({ code: 'fr', name: 'français' })
    for (const language of languages) expect([typeof language.code, typeof language.name]).toEqual(['string', 'string'])
    const conversation = read<Conversation>('conversation')
    expect(['direct', 'group']).toContain(conversation.kind)
    expect(conversation.description).toBe('Les nouvelles de la famille')
    expect(conversation.ai_instructions).toBe('Réponds avec un emoji à la fin.')
    const user = read<User>('user')
    expect(['human', 'bot', 'system']).toContain(user.kind)
    // The system account bije_app (#213) is listed with the others, recognised by its kind.
    const system = read<{ users: User[] }>('users').users.filter((u) => isSystem(u))
    expect(system.map((u) => [u.id, u.display_name])).toEqual([[BIJE_APP_USER_ID, 'bije_app']])
    expect(typeof read<Upload>('upload').id).toBe('string')
    // Voice fixtures (#14).
    const upload = read<Upload>('upload_voice')
    expect(upload.mime).toBe('audio/mp4')
    expect(typeof upload.duration_ms).toBe('number')
    const pending = read<Message>('voice_message_pending')
    expect(pending.kind).toBe('voice')
    expect(pending.voice?.status).toBe('pending')
    const done = read<Message>('voice_message')
    expect(done.kind).toBe('voice')
    expect(done.voice?.status).toBe('done')
    expect(typeof done.voice?.transcript).toBe('string')
    // Réglages, « Appareils ».
    const { devices } = read<{ devices: Device[] }>('devices')
    expect(devices.map((d) => [d.name, d.has_push, d.current])).toEqual([['iPhone de Léa', true, true], [null, false, false]])
    expect(typeof devices[0].last_seen_at).toBe('string')
    // File fixtures.
    const fileUpload = read<Upload>('upload_file')
    expect(fileUpload.file_name).toBe('Compte rendu été 2026.pdf')
    expect(fileUpload.duration_ms).toBeNull()
    expect(read<Upload>('upload').file_name).toBeNull()
    const file = read<Message>('file_message')
    expect(file.kind).toBe('file')
    expect(file.media_id).toBe(fileUpload.id)
    expect(file.file).toEqual({ name: 'Compte rendu été 2026.pdf', size: 1234567, mime: 'application/pdf' })
    // GIF fixtures (#13).
    const gif = read<Message>('gif_message')
    expect(gif.kind).toBe('image')
    expect(gif.image).toEqual({ mime: 'image/webp', width: 498, height: 280, animated: true })
    const gifUpload = read<Upload>('upload_gif')
    expect(gifUpload.id).toBe(gif.media_id)
    expect(gifUpload.mime).toBe('image/webp')
    const gifs = read<GifPage>('gif_search')
    expect(gifs.has_next).toBe(true)
    expect(gifs.items[0]).toEqual({ id: 'chat-qui-danse-7Hx2', title: 'Chat qui danse', width: 220, height: 124 })
    expect(read<Message>('message').image ?? null).toBeNull()
    // Videos (docs/superpowers/specs/2026-11-12-video-messages-design.md): every other message says `video: null`.
    const video = read<Message>('video_message')
    expect(video.kind).toBe('video')
    expect(video.body).toBe('Le premier pas de Jules')
    expect(video.video).toEqual({ duration_ms: 42000, width: 720, height: 1280, size: 8421337, mime: 'video/mp4', poster: true })
    for (const name of ['message', 'file_message', 'gif_message', 'voice_message', 'poll_message']) expect(read<Message>(name).video, name).toBeNull()
    // Polls: nominative with my vote, anonymous and closed.
    const poll = read<Message>('poll_message')
    expect(poll.kind).toBe('poll')
    expect(poll.poll?.options.map((o) => o.text)).toEqual(['Pizza', 'Sushis', 'Tacos'])
    expect(poll.poll?.my_votes).toEqual([poll.poll?.options[0].id])
    expect(poll.poll?.options[2].added_by).not.toBeNull()
    const secret = read<Message>('poll_message_anonymous')
    expect(secret.poll?.options.every((o) => o.voters === null)).toBe(true)
    expect(secret.poll?.closed_at).not.toBeNull()
    expect(read<Message>('message').poll ?? null).toBeNull()
    const quick = read<QuickReactions>('quick_reactions')
    expect(Array.isArray(quick.conversations)).toBe(true)
    // My settings (the server also sends `conversations_by_folder`, always false since #155, for older apps).
    const settings = read<Settings>('settings')
    expect(settings).toMatchObject({ show_others_styles: false })
    expect(settings.conversations).toEqual([{ conversation_id: expect.any(String), show_others_styles: true }])
    expect(showOthersStylesIn(settings, settings.conversations[0].conversation_id)).toBe(true)
    // « Enregistrer les photos reçues »: read, never shown on the web (the phones save on their own).
    expect(settings).toMatchObject({
      auto_save_photos: true, auto_save_photos_overrides: [{ conversation_id: 'c0000000-0000-4000-8000-00000000000a', auto_save_photos: false }],
    })
    expect(read<SyncResponse>('sync_events').events.find((e) => e.type === 'settings.changed')).toMatchObject({ conversation_id: null, payload: {} })
    const frames = read<ServerFrame[]>('ws_frames')
    expect(frames.map((f) => f.type).sort()).toEqual(['poke', 'pong', 'presence', 'typing'])
  })

  it('public groups (#15): every conversation says its visibility, the list and the join answer parse', () => {
    expect(read<Conversation>('conversation').visibility).toBe('private')
    const joined = read<ConversationWithMembers>('conversation_with_members')
    expect(joined.conversation.visibility).toBe('public')
    expect(joined.members.every((m) => m.conversation_id === joined.conversation.id)).toBe(true)
    const snapshot = read<SyncResponse>('sync_snapshot').snapshot!
    expect(snapshot.conversations.every((c) => c.visibility === 'private' || c.visibility === 'public')).toBe(true)
    const updated = read<SyncResponse>('sync_events').events.filter((e) => e.type === 'conversation.updated')
    expect(updated.length).toBeGreaterThan(0)
    for (const e of updated) expect(['private', 'public']).toContain((e.payload as { conversation: Conversation }).conversation.visibility)
    const list = read<{ conversations: PublicConversation[] }>('public_conversations').conversations
    expect(list).toEqual([{
      id: 'c0000000-0000-4000-8000-00000000000c', title: 'Voisins', avatar_media_id: '7b6a5f4e-3d2c-4b1a-9f0e-8d7c6b5a4f3e', avatar_emoji: null,
      description: "Entraide et apéros de l'immeuble", member_count: 2, is_member: false,
      is_new: true, last_message_at: '2026-10-19T18:42:07.512345Z', messages_per_month: 13, activity: [0, 3, 1, 0, 5, 2, 8, 4],
    }])
  })

  it('public groups discovery: the dot\'s event, the activity, and an older server\'s list without them', () => {
    const page = read<PublicConversations>('public_conversations')
    expect(page.listed_at).toBe('2026-10-20T09:15:02.123456Z')
    const group = page.conversations[0]
    expect(Number.isNaN(new Date(group.last_message_at!).getTime())).toBe(false)
    expect(group.activity).toHaveLength(8)
    expect(read<SyncResponse>('sync_events').events.find((e) => e.type === 'public_groups.changed')).toMatchObject({ conversation_id: null, payload: {} })
    const older: PublicConversation = JSON.parse('{"id":"p","title":"Voisins","avatar_media_id":null,"description":null,"member_count":2,"is_member":false}')
    expect(older.is_new ?? false).toBe(false)
    expect(older.messages_per_month).toBeUndefined()
  })

  it('group emoji: every conversation says its emoji, null with a photo or in a direct conversation', () => {
    const [family, direct] = read<SyncResponse>('sync_snapshot').snapshot!.conversations
    expect([family.kind, family.avatar_media_id, family.avatar_emoji]).toEqual(['group', null, '👨‍👩‍👧'])
    expect([direct.kind, direct.avatar_emoji]).toEqual(['direct', null])
    expect(read<ConversationWithMembers>('conversation_with_members').conversation.avatar_emoji).toBe('🏡')
    const updated = read<SyncResponse>('sync_events').events.filter((e) => e.type === 'conversation.updated')
    for (const e of updated) expect((e.payload as { conversation: Conversation }).conversation.avatar_emoji).toBe('🏡')
    const withPhoto = read<Conversation>('conversation')
    expect(withPhoto.avatar_media_id).not.toBeNull()
    expect(withPhoto.avatar_emoji).toBeNull()
    expect(read<PublicConversations>('public_conversations').conversations[0].avatar_emoji).toBeNull()
    // An older server omits it: no emoji.
    const older: PublicConversation = JSON.parse('{"id":"p","title":"Voisins","avatar_media_id":null,"description":null,"member_count":2,"is_member":false}')
    expect(older.avatar_emoji ?? null).toBeNull()
  })

  it('« Marquer comme non lu »: every member says its mark; member.updated carries it', () => {
    const snapshot = read<SyncResponse>('sync_snapshot').snapshot!
    expect(snapshot.members.every((m) => m.marked_unread === false)).toBe(true)
    expect(read<ConversationWithMembers>('conversation_with_members').members.every((m) => m.marked_unread === false)).toBe(true)
    const events = read<SyncResponse>('sync_events').events
    const updated = events.find((e) => e.type === 'member.updated')!.payload as { member: Member }
    expect(updated.member.marked_unread).toBe(true)
    const added = events.find((e) => e.type === 'member.added')!.payload as { member: Member }
    expect(added.member.marked_unread).toBe(false)
  })

  it('a page of « Médias, liens et fichiers » holds messages, newest first', () => {
    const page = read<SharedPage>('shared_page')
    expect(page.messages.map((m) => [m.kind, m.seq, m.media_id, m.image?.animated])).toEqual([['image', 11, 'd0000000-0000-4000-8000-00000000000c', false]])
    expect(page.messages[0].created_at).toBe('2026-09-30T16:20:00Z')
  })

  it('a page of message search (#31) has what the results read', () => {
    const page = read<SearchPage>('search_page')
    expect(page.messages.map((m) => [m.id, m.conversation_id, m.seq, m.kind, m.body])).toEqual([
      ['a0000000-0000-4000-8000-00000000000d', 'c0000000-0000-4000-8000-00000000000a', 12, 'text', 'On se retrouve au Café de la gare ?'],
    ])
    expect(page.messages[0].created_at).toBe('2026-09-30T16:25:00Z')
    // The next page starts after the last message of a full one.
    expect(page.next_before).toBe(page.messages.at(-1)?.id)
  })

  it('an answer of « Demander à l’IA » has what the card reads', () => {
    const ask = read<AskAnswer>('search_ask')
    expect(ask.answer).toBe('Le 12 novembre, chez Tom.')
    expect(ask.sources.map((m) => [m.id, m.conversation_id, m.seq, m.kind, m.body, m.created_at])).toEqual([
      ['a0000000-0000-4000-8000-00000000000e', 'c0000000-0000-4000-8000-00000000000a', 13, 'text', 'On fait ça le 12 chez Tom', '2026-09-30T16:27:00Z'],
    ])
    expect(ask.queries).toEqual(['anniv', 'anniversaire Léa'])
    expect(ask.partial).toBe(false)
    expect(typeof ask.model).toBe('string')
  })

  it('the AI memory example has what the panel reads', () => {
    const memory = read<AiMemory>('ai_memory')
    expect(memory.enabled).toBe(true)
    expect(memory.backfill).toEqual({ done: 1200, total: 2000 })
    expect(memory.people[0].items[0].text).toBe("Tom est végétarien et n'aime pas la coriandre.")
    expect(memory.topics).toHaveLength(1)
    expect(read<Conversation>('conversation').ai_memory_enabled).toBe(false)
    expect(read<Conversation>('conversation').agents_blocked).toBe(false)
    expect(read<Conversation>('conversation').ai_cloud_provider).toBe('mistral')
    expect(read<SyncResponse>('sync_events').events.find((e) => e.type === 'ai_memory.changed')).toMatchObject({ payload: { conversation_id: 'c0000000-0000-4000-8000-00000000000a' } })
  })

  it('the summary, leaderboard and stats examples have what the screens read', () => {
    const summary = read<SummaryResp>('summary')
    expect(summary.unread_count).toBe(18)
    expect(summary.summary).toContain('Sortie de samedi')
    const board = read<Leaderboard>('leaderboard')
    expect(board.entries[0]).toEqual({ user_id: board.king_user_id, score: 3 })
    const stats = read<MyStats>('my_stats')
    expect([stats.received, stats.received_previous, stats.given, stats.given_previous]).toEqual([3, 2, 1, 0])
    expect(stats.fans[0].count).toBe(3)
    expect(stats.star_message).toMatchObject({ kind: 'text', body: 'Je viens !', count: 2 })
    expect(stats.crowns).toEqual(['c0000000-0000-4000-8000-00000000000a'])
  })

  it('the Bijoux examples have what the screens read', () => {
    const bijou = read<Bijou>('bijou')
    expect(bijou.title).toBe('Les 30 ans de Rob')
    expect(bijou).toMatchObject({ visibility: 'public', my_status: 'going', cancelled_at: null, banner: { width: 1600, height: 900 } })
    expect(bijou.organizer_ids[0]).toBe(bijou.owner_id)
    expect(bijou.responses.map((r) => r.status)).toEqual(['going', 'invited'])
    const page = read<BijouPage>('bijoux_page')
    expect(page.bijoux[0].id).toBe(bijou.id)
    // The Bijoux born in a conversation (spec 2026-11-20): what a row of its infos reads.
    const born = read<{ bijoux: Bijou[] }>('conversation_bijoux')
    expect(born.bijoux).toHaveLength(1)
    expect(born.bijoux[0]).toMatchObject({ id: bijou.id, title: 'Les 30 ans de Rob', my_status: 'going', cancelled_at: null, counts: { going: 1 } })
    expect(born.bijoux[0].origin_conversation_id).toBe(read<Conversation>('conversation').id)
    expect(typeof born.bijoux[0].starts_at).toBe('string')
    expect(born.bijoux[0].banner?.id).toEqual(expect.any(String))
    expect(typeof page.next).toBe('string')
    const card = read<Message>('bijou_message')
    expect(card.kind).toBe('bijou')
    expect(card.bijou).toMatchObject({ title: 'Les 30 ans de Rob', visible: true, header: 'created', my_status: 'going', location: 'Le Perchoir' })
    expect(card.bijou?.going_preview).toEqual([bijou.owner_id])
    const hidden = read<Message>('bijou_message_hidden')
    expect(hidden.bijou).toMatchObject({ visible: false, visibility: 'private', location: null, counts: null, going_preview: [], my_status: null })
    expect(hidden.body).not.toContain('·')
    const [suggestion] = read<{ suggestions: BijouSuggestion[] }>('bijou_suggestion').suggestions
    expect(suggestion).toMatchObject({ title: 'Bière', location: 'Le Perchoir', yes_user_ids: ['9b2a8d3f-4c5e-4f6a-8b7c-8d9e0f1a2b3c'] })
    const feed = read<CalendarFeed>('calendar_feed')
    expect(feed.url).toMatch(/^webcal:\/\/bije\.pariente\.org\/agenda\/[0-9a-f]{64}\.ics$/)
    expect(feed.https_url).toBe(feed.url.replace('webcal://', 'https://'))
    expect(feed.offered).toBe(false)
    expect(read<Conversation>('conversation').bijou_id).toBeNull()
    const events = read<SyncResponse>('sync_events').events
    expect(events.find((e) => e.type === 'bijou.changed')).toMatchObject({ conversation_id: null, payload: { bijou_id: bijou.id } })
    expect(events.find((e) => e.type === 'bijou_suggestion.changed')).toMatchObject({ conversation_id: null, payload: { conversation_id: suggestion.conversation_id } })
  })

  it('the reminders (#285) and the Bijou draft (#319)', () => {
    const shared = read<Reminder>('reminder')
    expect(shared).toMatchObject({ kind: 'shared', message_id: null })
    expect(new Date(shared.due_at).getTime()).not.toBeNaN()
    const mine = read<Reminder[]>('reminders')
    expect(mine.map((r) => r.kind)).toEqual(['shared', 'personal', 'quoted'])
    expect(mine[2].message_id).toBeTruthy()
    expect(read<BijouDraft>('bijou_draft')).toMatchObject({ title: 'Soirée chez Max' })
  })
})
