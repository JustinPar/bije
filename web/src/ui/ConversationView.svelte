<script lang="ts">
  import { onMount, tick, untrack } from 'svelte'
  import type { BijouSuggestion, GifItem, Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { typingLine, messagePreview } from '../lib/logic/text'
  import { unreadCount, unreadDivider } from '../lib/logic/reads'
  import { coversReadPosition, decideLanding, MAX_UNREAD_LANDING } from '../lib/logic/landing'
  import { resolveQuickReactions } from '../lib/logic/quick'
  import { mentionBotNames, mentionCandidates, mentionNamesOf } from '../lib/logic/mentions'
  import { memberNameIn } from '../lib/logic/memberName'
  import { refusedCommand, refusedReplyTarget, type Shortcut } from '../lib/logic/slashCommands'
  import { scheduledLabel } from '../lib/logic/dates'
  import { ApiError } from '../lib/api/client'
  import Avatar from './Avatar.svelte'
  import Bubble from './Bubble.svelte'
  import Composer from './Composer.svelte'
  import PhotoViewer from './PhotoViewer.svelte'
  import GifPanel from './GifPanel.svelte'
  import PollComposer from './PollComposer.svelte'
  import BijouComposer from './BijouComposer.svelte'
  import BijouSuggestionBar from './BijouSuggestionBar.svelte'
  import KindIcon from './KindIcon.svelte'
  import { router } from './router.svelte'
  import { animatedProblem, sniffAnimated } from '../lib/logic/animated'
  import ConversationInfo from './ConversationInfo.svelte'
  import { saveMessageFile, saveMessagePhoto } from './download'
  import MessageMenu from './MessageMenu.svelte'
  import EmojiPicker from './EmojiPicker.svelte'
  import ReadBy from './ReadBy.svelte'
  import LanguagePicker from './LanguagePicker.svelte'
  import { translationError } from '../lib/logic/privateTranslation'
  import ReactionsList from './ReactionsList.svelte'
  import { canSaveEdit, menuActions } from '../lib/logic/menu'
  import { avatarOf, isSelf, otherMembers, titleOf } from './rows'
  import { timeline } from './timeline'
  import { messageFocus } from './focus.svelte'
  import { voicePlayback } from './voicePlayback.svelte'
  import { isImageFile, toJpeg, UnreadableImage } from './image'
  import type { VideoInfo } from './video'
  import { sendableVideo, VIDEO_TEXT } from '../lib/logic/video'
  import { JumpToLatest, jumpLabel } from '../lib/logic/jumpToLatest'
  import { badgeText } from '../lib/logic/reads'
  import { SUMMARY_TEXT, SummaryGate, type SummaryRelease } from '../lib/logic/summary'
  import SummaryPanel from './SummaryPanel.svelte'
  import Sparkles from './Sparkles.svelte'
  import { lineOf, type SuggestionLine } from '../lib/logic/replySuggestion'
  import { replySuggestions, replySuggestionSetting } from '../lib/replySuggestion/setting.svelte'
  import { listTimestamp } from '../lib/logic/dates'
  import {
    canGoNewer, canGoOlder, elsewhereAuthor, failed, isElsewhere, JUMP_PAGE_SIZE, lineParts, MessageSearch, newerHere, olderHereLoading, pageBackUntil, positionHere, positionLabel,
    resultAuthor, resultLine, SEARCH_TEXT, type MessageSearchState, type ResultLine,
  } from '../lib/logic/messageSearch'
  import { AskAi, askShown, sourceLine, type AskState } from '../lib/logic/askAi'
  import AskAiCard from './AskAiCard.svelte'
  import { nearEnd } from './nearEnd'
  import ReportSheet from './ReportSheet.svelte'
  import BlockConfirm from './BlockConfirm.svelte'
  import { SvelteSet } from 'svelte/reactivity'
  import { BLOCK_TEXT, blockError, blockLabel, canBlock, composerBlock, hidesMessage, unblockLabel, visibleReactions, withoutBlocked } from '../lib/logic/blocking'

  let { session, conversationId }: { session: Session; conversationId: string } = $props()

  const data = $derived(session.data)
  const me = $derived(session.me)
  const conversation = $derived(data.conversations[conversationId])
  const isGroup = $derived(conversation?.kind === 'group')
  const title = $derived(conversation ? titleOf(data, conversation, me.id) : '')
  const avatar = $derived(conversation ? avatarOf(data, conversation, me.id) : { kind: 'person' as const, mediaId: null, emoji: null })
  const others = $derived(otherMembers(data, conversationId, me.id))
  /** « Toi », the conversation with oneself: no presence, no typing line. */
  const selfChat = $derived(!!conversation && isSelf(data, conversation, me.id))
  const subtitle = $derived(
    selfChat ? '' : isGroup ? others.map((u) => nameOf(u.id).text).sort((a, b) => a.localeCompare(b, 'fr')).join(', ')
      : others[0] && session.online[others[0].id] ? 'en ligne' : '',
  )
  /** The people I blocked (#3): their group messages behind a grey line, out of the mentions. */
  const blocked = $derived(session.blocked)
  /** Hidden messages shown once by a click: until the conversation is left. */
  const revealed = new SvelteSet<string>()
  $effect(() => {
    void conversationId
    return () => revealed.clear()
  })
  /** In a direct conversation with someone I blocked, the composer gives way to « Tu as bloqué … »; after a send or a
   * reaction refused `blocked`, « Tu ne peux pas écrire… » above the composer (#3). */
  const writing = $derived(conversation ? composerBlock(conversation.kind, selfChat ? undefined : others[0], blocked, !!session.writeRefused[conversationId]) : { kind: 'open' as const })
  /** No reaction is offered where I blocked the other: the server would refuse it. */
  const canReact = $derived(writing.kind !== 'iBlocked')
  /** The others I may mention: not the people I blocked. */
  const mentionable = $derived(withoutBlocked(others, blocked))
  /** A member's name in this conversation (#261): `Le Baron @Rob` for a current member of a group with a nickname. */
  const nameOf = (userId: string) => memberNameIn(data, conversationId, userId)
  /** Every member, me included: mentions of me are highlighted too; nicknames after the real names (#261). */
  const mentionNames = $derived(mentionNamesOf([me, ...others].map((u) => ({
    user_id: u.id, display_name: u.display_name, nickname: isGroup ? data.members[conversationId]?.[u.id]?.nickname : null,
  }))))
  /** Real name → nickname, for the « @ » list (#261). */
  const nicknames = $derived(Object.fromEntries(isGroup ? others.flatMap((u) => {
    const nickname = data.members[conversationId]?.[u.id]?.nickname
    return nickname ? [[u.display_name, nickname]] : []
  }) : []))
  const quick = $derived(
    resolveQuickReactions({
      mineInConversation: session.quick?.conversations.find((c) => c.conversation_id === conversationId)?.emojis ?? null,
      group: conversation?.quick_reactions ?? null,
      mine: session.quick?.global ?? null,
    }),
  )

  // The unread bar and the landing use the read position and last seq of when the conversation
  // opened, frozen once both are known after the page's first sync (the kept copy's may be old; offline,
  // the failed sync lets the copy's count). So is my mark
  // « non lu »: the first read clears it, a mark set during the visit stays until the next opening.
  function readPosition(): { lastRead: number; lastSeq: number; marked: boolean } | null {
    if (!session.settled) return null
    const lastSeq = data.conversations[conversationId]?.last_seq
    const mine = data.members[conversationId]?.[me.id]
    return lastSeq === undefined || mine === undefined ? null : { lastRead: mine.last_read_seq, lastSeq, marked: mine.marked_unread === true }
  }
  let atOpen = $state(untrack(readPosition))
  $effect.pre(() => {
    if (!atOpen) atOpen = readPosition()
  })

  let now = $state(new Date())
  const rows = $derived(timeline(data, session.outbox, conversationId, me.id, now))
  const divider = $derived(
    unreadDivider(
      [...rows].reverse().map((r) => ({ id: r.key, seq: r.type === 'message' ? r.message.seq : null, isMine: r.mine })),
      atOpen?.lastRead ?? null,
      atOpen?.lastSeq ?? null,
    ),
  )

  const typing = $derived.by(() => {
    if (selfChat) return ''
    const ids = Object.keys(session.typing[conversationId] ?? {})
    const typers = ids.map((id) => data.users[id]).filter((u) => !!u)
    const typer = (u: (typeof typers)[number]) => nameOf(u.id).text
    return typingLine(typers.filter((u) => u.kind !== 'bot').map(typer), typers.filter((u) => u.kind === 'bot').map(typer))
  })

  let scroller: HTMLElement
  let list: HTMLElement
  let composer: Composer
  let reply = $state<Message | null>(null)
  let gifOpen = $state(false)
  let pollOpen = $state(false)
  /** « /sondage <question> » (#267): the question the poll form opens with. */
  let pollQuestion = $state('')
  /** « Bijou » of the « + » menu, « Créer » of a suggestion, or « /bijou <titre> »: the form, made from this conversation. */
  let bijouForm = $state<{ suggestion: BijouSuggestion | null; title?: string; startsAt?: string | null } | null>(null)
  /** The confirmation of a reminder (#285), until dismissed. */
  let notice = $state<string | null>(null)
  /** A Bijou's discussion: its title opens the Bijou. */
  const bijouId = $derived(conversation?.bijou_id ?? null)
  /** I may end anyone's poll here (an admin of the group). */
  const groupAdmin = $derived(isGroup && data.members[conversationId]?.[me.id]?.role === 'admin')
  let editing = $state<Message | null>(null)
  let menu = $state<{ message: Message; x: number; y: number } | null>(null)
  /** The message whose « Signaler » is open (#3). */
  let reporting = $state<Message | null>(null)
  /** « Bloquer <nom> ? », asked before blocking from the menu (#3). */
  let confirmingBlock = $state<{ id: string; name: string } | null>(null)
  /** The message the emoji picker reacts to. */
  let picking = $state<Message | null>(null)
  /** « 🌐 Traduire en… »: the message whose language is being chosen. */
  let translatingTo = $state<Message | null>(null)
  let viewing = $state<Message | null>(null)
  /** The message whose « Qui a lu » is open, by id: the panel follows it, and closes once it is deleted or gone. */
  let readById = $state<string | null>(null)
  const readByMessage = $derived(readById ? (data.messages[conversationId] ?? []).find((m) => m.id === readById && !m.deleted_at) ?? null : null)
  /** The message whose « Réactions » is open, by id (deleted ones too: their reactions stay). */
  let reactionsId = $state<string | null>(null)
  const reactionsMessage = $derived(reactionsId ? (data.messages[conversationId] ?? []).find((m) => m.id === reactionsId) ?? null : null)
  let infoOpen = $state(false)
  let error = $state<string | null>(null)
  let dragging = $state(false)
  let loadingOlder = false
  let hasOlder = $state(true)
  /** Set once the list is positioned for the first time; until then it neither scrolls nor marks read. */
  let landed = $state(false)
  /** The unread row the list landed on and its distance from the top, held until the user scrolls. */
  let anchor: { rowId: string; top: number } | null = null
  /** The newest message was in view at the last scroll: size changes keep it there. */
  let stick = true

  function nearBottom(): boolean {
    return !scroller || scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 120
  }

  function toBottom() {
    anchor = null
    if (scroller) scroller.scrollTop = scroller.scrollHeight
  }

  function offsetOf(element: Element): number {
    return element.getBoundingClientRect().top - scroller.getBoundingClientRect().top
  }

  function holdAnchor() {
    const row = anchor && scroller.querySelector(`[data-row="${anchor.rowId}"]`)
    if (!row || !anchor) anchor = null
    else scroller.scrollTop += offsetOf(row) - anchor.top
  }

  /** The first read of the visit went out: the mark « non lu » of the opening is dealt with. */
  let markHandled = false

  // « Résumer ce que j'ai raté »: from 10 unread at the opening, nothing is read until the summary closes,
  // I send a message or I dismiss the pill (SummaryGate, as in the apps).
  const gate = new SummaryGate()
  /** Bumped when the gate changes: the gate is a plain object. */
  let gateVersion = $state(0)
  const pill = $derived((void gateVersion, gate.pillUnreadCount))
  /** The unread count the open summary panel says it sums up. */
  let summaryFor = $state<number | null>(null)

  $effect.pre(() => {
    if (!session.settled) return
    const lastSeq = data.conversations[conversationId]?.last_seq
    const mine = data.members[conversationId]?.[me.id]
    if (lastSeq === undefined || mine === undefined) return
    const unread = unreadCount(lastSeq, mine.last_read_seq)
    untrack(() => {
      const before = [gate.pillUnreadCount, gate.allowsMarkingSeen]
      gate.observed(unread)
      if (before[0] !== gate.pillUnreadCount || before[1] !== gate.allowsMarkingSeen) {
        gateVersion++
        tick().then(readIfSeen)
      }
    })
  })

  function release(event: SummaryRelease) {
    if (gate.allowsMarkingSeen) return
    gate.release(event)
    gateVersion++
    readIfSeen()
  }

  /** Read only once the newest message has been seen: landing on the unread bar does not read. */
  function readIfSeen() {
    if (!landed || document.visibilityState !== 'visible' || !document.hasFocus() || !nearBottom()) return
    if (!gate.allowsMarkingSeen) {
      // Held: leaving reads up to this message, not past it (F3).
      const lastSeq = data.conversations[conversationId]?.last_seq
      if (lastSeq !== undefined) gate.newestShown(lastSeq)
      return
    }
    const markedAtOpen = !markHandled && !!atOpen?.marked
    markHandled = true
    void session.markRead(conversationId, markedAtOpen)
  }

  // Opening: once the read position is known, older pages are loaded until the bar can be placed,
  // then the list is positioned exactly once, with the bar near the top (or on the newest message).
  $effect(() => {
    const at = atOpen
    if (at) untrack(() => void land(at))
  })

  async function land(at: { lastRead: number; lastSeq: number }) {
    // Opened from a notification (#50) or a search result (#31): on its message rather than on the bar, when it is found.
    const focused = messageFocus.takeRequest(conversationId)
    if (focused) {
      await tick()
      if (scroller && (await reveal(focused.messageId, 'instant', focused.seq))) {
        landed = true
        stick = nearBottom()
        followJump()
        readIfSeen()
        return
      }
      if (scroller) error = SEARCH_TEXT.tooOld
    }
    const unread = unreadCount(at.lastSeq, at.lastRead)
    const covered = () => coversReadPosition(data.messages[conversationId]?.[0]?.seq ?? null, at.lastRead, hasOlder)
    if (unread > 0 && unread <= MAX_UNREAD_LANDING) {
      loadingOlder = true
      try {
        while (!covered()) hasOlder = await session.loadOlder(conversationId)
      } catch {
        error = 'Impossible de charger les messages plus anciens.'
      } finally {
        loadingOlder = false
      }
    }
    await tick()
    if (!scroller) return
    const decision = decideLanding(divider, at.lastRead, unread, covered())
    const row = decision.kind === 'land' ? scroller.querySelector(`[data-row="${decision.rowId}"]`) : null
    const bar = scroller.querySelector('.unread-bar')
    if (decision.kind === 'land' && row && bar) {
      scroller.scrollTop += offsetOf(bar) - 8
      anchor = { rowId: decision.rowId, top: offsetOf(row) }
    } else toBottom()
    landed = true
    stick = nearBottom()
    if (stick) anchor = null
    followJump()
    readIfSeen()
  }

  /** A wheel, a touch, a click or a key in the list: the user takes over from the landing. */
  function userScrolls() {
    anchor = null
  }

  onMount(() => {
    composer.focus()
    const timer = setInterval(() => (now = new Date()), 60_000)
    const onVisible = () => readIfSeen()
    document.addEventListener('visibilitychange', onVisible)
    window.addEventListener('focus', onVisible)
    // Images loading, banners coming and going: the landed bar stays put until the user scrolls,
    // and the newest message stays in view when it was.
    const resized = typeof ResizeObserver === 'undefined' ? null : new ResizeObserver(() => {
      if (!landed) return
      if (anchor) holdAnchor()
      else if (stick) toBottom()
    })
    resized?.observe(scroller)
    resized?.observe(list)
    const intents = ['wheel', 'touchstart', 'pointerdown', 'keydown'] as const
    for (const type of intents) scroller.addEventListener(type, userScrolls, { passive: true })
    return () => {
      // Leaving: the newest message shown during the visit is read, not one that came after (F3, as in the apps).
      if (!gate.allowsMarkingSeen) {
        gate.release('screenLeft')
        const seq = gate.seqToMarkOnLeave
        if (seq !== null) void session.markRead(conversationId, !markHandled && !!atOpen?.marked, seq)
      }
      clearInterval(timer)
      resized?.disconnect()
      for (const type of intents) scroller.removeEventListener(type, userScrolls)
      document.removeEventListener('visibilitychange', onVisible)
      window.removeEventListener('focus', onVisible)
    }
  })

  // New rows: follow them if the bottom was in view.
  let lastCount = untrack(() => rows.length)
  $effect.pre(() => {
    const count = rows.length
    if (count === lastCount) return
    lastCount = count
    if (!untrack(() => landed)) return
    const follow = nearBottom()
    tick().then(() => {
      if (follow) toBottom()
      readIfSeen()
    })
  })

  /** One older page, the scroll position kept; false when none was asked (one under way, or nothing older). Throws on failure. */
  async function olderPage(limit?: number): Promise<boolean> {
    if (loadingOlder || !hasOlder) return false
    loadingOlder = true
    const before = scroller.scrollHeight
    try {
      hasOlder = await session.loadOlder(conversationId, limit)
      await tick()
      scroller.scrollTop += scroller.scrollHeight - before
    } finally {
      loadingOlder = false
    }
    return true
  }

  async function loadOlder() {
    try {
      await olderPage()
    } catch {
      error = 'Impossible de charger les messages plus anciens.'
    }
  }

  // « ↓ » (#3): shown once the newest message left the screen, with the messages of others since.
  const jumper = new JumpToLatest()
  let jumpShown = $state(false)
  const jumpRows = $derived(rows.map((r) => (r.type === 'message' ? { seq: r.message.seq, mine: r.mine, kind: r.message.kind } : { seq: null, mine: true, kind: 'text' })))
  // `jumpShown` is read so that the count follows the baseline set when the button appears.
  const jumpCount = $derived(jumpShown ? jumper.newCount(jumpRows) : 0)

  function followJump() {
    if (!landed) return
    const away = !nearBottom()
    if (away && !jumper.visible) {
      const seqs = jumpRows.flatMap((r) => (r.seq === null ? [] : [r.seq]))
      jumper.newestLeftScreen(seqs.length ? Math.max(...seqs) : null)
    } else if (!away && jumper.visible) jumper.newestCameOnScreen()
    jumpShown = jumper.visible
  }

  function jumpToLatest() {
    anchor = null
    scroller.scrollTo({ top: scroller.scrollHeight, behavior: 'smooth' })
    composer.focus()
  }

  function scrolled() {
    if (!landed) return
    followJump()
    stick = nearBottom()
    if (scroller.scrollTop < 200) void loadOlder()
    readIfSeen()
  }

  /** « Chargement du message… » while older pages come to reach a message (#31). */
  let jumping = $state(false)
  /** Bumped by each jump: an older one still loading gives way. */
  let jumpToken = 0

  /**
   * The message centred and flashed, loading older pages (100 at a time, 30 at most, down to `seq` when known) until
   * it is there. false: out of reach. `instant` for the opening, which has no position to scroll from.
   */
  async function reveal(messageId: string, behavior: ScrollBehavior = 'smooth', seq: number | null = null): Promise<boolean> {
    const mine = ++jumpToken
    jumping = false
    const find = () => scroller.querySelector<HTMLElement>(`[data-row="${messageId}"]`)
    if (!find()) {
      jumping = true
      try {
        await pageBackUntil(() => mine !== jumpToken || !!find(), olderForJump, { oldestSeq: () => data.messages[conversationId]?.[0]?.seq ?? null, targetSeq: seq })
      } catch {
        // A page that failed: out of reach, like a message too old.
      } finally {
        if (mine === jumpToken) jumping = false
      }
      if (mine !== jumpToken) return true
    }
    const target = find()
    if (!target) return false
    anchor = null
    target.scrollIntoView({ block: 'center', behavior })
    target.classList.add('flash')
    setTimeout(() => target.classList.remove('flash'), 1200)
    return true
  }

  /** A page of 100 for a jump, after the one the scroll may be loading; whether anything older is left. */
  async function olderForJump(): Promise<boolean> {
    while (loadingOlder) await new Promise((resolve) => setTimeout(resolve, 50))
    await olderPage(JUMP_PAGE_SIZE)
    return hasOlder
  }

  /**
   * A quote, a notification or a search result: the message shown, else why not. A search result (its seq known) is
   * shown at once: a smooth scroll from near the top would be cut short by the older page its first steps ask for.
   */
  async function goTo(messageId: string, seq: number | null = null) {
    if (!(await reveal(messageId, seq === null ? 'smooth' : 'instant', seq))) error = SEARCH_TEXT.tooOld
  }

  /** A click on a quote: back to the original. */
  function jump(messageId: string) {
    void goTo(messageId)
  }

  // A notification of this conversation clicked while it is open (#50), or a search result of the list (#31): the
  // same jump. Before the landing, the landing takes the request itself.
  $effect(() => {
    if (!landed || messageFocus.request?.conversationId !== conversationId) return
    const request = untrack(() => messageFocus.takeRequest(conversationId))
    if (request) untrack(() => void goTo(request.messageId, request.seq))
  })

  // Search inside the conversation (#31): a field in place of the header, the results over the messages, then a bar
  // in place of the composer to go from one result to the next (results newest first: index 0 is the newest).
  // It covers the discussions of the Bijoux born here too (spec 2026-11-20): their results are listed (« 💎 <discussion>
  // · <author> »; one of a discussion the browser does not know is left out) and open that discussion, but ↑/↓ and
  // « 3 sur 12 » count this conversation's only.
  let searching = $state(false)
  let searchText = $state('')
  let searchField = $state<HTMLInputElement>()
  let found = $state<MessageSearchState>({ query: '', messages: [], phase: 'idle', next: null })
  const inConversation = new MessageSearch((q, before, signal) => session.searchMessages(q, { conversationId, includeBijoux: true, before, signal }), (state) => (found = state))
  /** The results listed, with their index in `found.messages` (the one `current` holds). */
  const listed = $derived(found.messages.flatMap((message, index) =>
    !isElsewhere(message, conversationId) || data.conversations[message.conversation_id] ? [{ message, index }] : []))
  /** The list covers the messages until a result is chosen; editing the query or « Résultats » opens it again. */
  let resultsOpen = $state(true)
  /** The result shown in the conversation. */
  let current = $state<number | null>(null)
  const moreResults = $derived(found.next !== null)
  /** The result shown among this conversation's: « 3 sur 12 ». */
  const position = $derived(current === null ? null : positionHere(found.messages, conversationId, current))
  // « Demander à l'IA » (spec 2026-11-06): the first row of the results, a question on this conversation.
  let ask = $state<AskState>({ question: '', card: { kind: 'row' } })
  const asker = new AskAi((question, signal) => session.askAi(question, conversationId, signal), (state) => (ask = state), () => (session.askSupport.ask = false))

  function openSearch() {
    searching = true
    tick().then(() => searchField?.focus())
  }

  /** « Fermer » or Escape: the header and the composer come back, the conversation stays where it is. */
  function closeSearch(focusComposer = true) {
    inConversation.search('')
    asker.edit('')
    searching = false
    searchText = ''
    resultsOpen = true
    current = null
    if (focusComposer) tick().then(() => composer.focus())
  }

  /** Above a result: « Toi » or the author's name there; from a Bijou's discussion, « 💎 Pique-nique · Léa ». */
  function authorLine(message: Message): string {
    const author = resultAuthor(message.author_id === me.id, memberNameIn(data, message.conversation_id, message.author_id).text)
    const discussion = isElsewhere(message, conversationId) ? data.conversations[message.conversation_id] : undefined
    return discussion ? elsewhereAuthor(titleOf(data, discussion, me.id), author) : author
  }

  /** A result of a Bijou's discussion: that discussion opens on it, as from the list's search; this search closes. */
  function openElsewhere(message: Message) {
    closeSearch(false)
    messageFocus.set(message.conversation_id, message.id, message.seq)
    router.go(`/c/${message.conversation_id}`)
  }

  function searchEdited() {
    resultsOpen = true
    current = null
    inConversation.search(searchText)
    asker.edit(searchText)
  }

  /** A source of the AI's answer: the search closes, the conversation goes to it. */
  function showSource(message: Message) {
    closeSearch()
    void goTo(message.id, message.seq)
  }

  async function showResult(index: number) {
    const message = found.messages[index]
    if (!message) return
    resultsOpen = false
    current = index
    await goTo(message.id, message.seq)
  }

  /**
   * ↑: the next result of this conversation, the next pages loaded when needed (a Bijou's results are skipped); a
   * page that fails shows the list and its error.
   */
  async function olderResult() {
    const at = current
    if (at === null) return
    const older = await olderHereLoading(() => found.messages, conversationId, at, () => inConversation.loadMore())
    if (older === null) {
      if (failed(found.phase)) resultsOpen = true
      return
    }
    if (current === at) await showResult(older)
  }

  /** ↓: the previous result of this conversation. */
  function newerResult() {
    const newer = current === null ? null : newerHere(found.messages, conversationId, current)
    if (newer !== null) void showResult(newer)
  }

  /** Escape anywhere but in a menu or a panel of its own closes the search. */
  function searchKey(event: KeyboardEvent) {
    if (!searching || event.key !== 'Escape' || event.defaultPrevented) return
    if (menu || picking || viewing || infoOpen || readById || summaryFor !== null || bijouForm || pollOpen || reporting || confirmingBlock) return
    if (event.target instanceof Element && event.target.closest('[role="dialog"], [role="menu"]')) return
    event.preventDefault()
    closeSearch()
  }

  onMount(() => () => {
    inConversation.stop()
    asker.stop()
  })

  function send(text: string) {
    if (editing) {
      void saveEdit(editing, text)
      return
    }
    session.sendText(conversationId, text, reply?.id ?? null)
    reply = null
    release('messageSent')
    tick().then(toBottom)
  }

  /**
   * « /sondage … » or « /bijou … » anywhere in the text (#267, #319): its form, filled with the rest of the text; nothing
   * is sent. A Bijou asks the server for its title and start (« samedi 21h »); without network, the text as title.
   */
  async function openShortcut(name: Shortcut, arg: string, text: string) {
    if (name === 'sondage') {
      pollQuestion = arg
      pollOpen = true
      return
    }
    const draft = await session.bijouDraft(text)
    bijouForm = { suggestion: null, title: draft?.title ?? arg, startsAt: draft?.starts_at ?? null }
  }

  /** « /rappel … » or « /rappelperso … » (#285): no message; confirmed, or the text back in the field with the reason. */
  async function scheduleReminder(text: string) {
    const replyTo = reply?.id ?? null
    try {
      const reminder = await session.scheduleReminder(conversationId, text, replyTo)
      reply = null
      error = null
      notice = scheduledLabel(new Date(reminder.due_at), new Date())
    } catch (failure) {
      composer.restore(text)
      error = failure instanceof ApiError && failure.status !== 0
        ? refusedCommand(text, session.commands, failure.message) ?? 'Rappel impossible.'
        : 'Rappel impossible hors ligne.'
    }
  }

  // A « / » command of this conversation the server refused (#267), or a translation the AI could not make: back in an
  // empty field with the message it answered, the reason shown. A field that holds a draft keeps it, and the command stays a failed message.
  $effect(() => {
    const refusal = session.refusedCommand
    if (!refusal || refusal.item.conversation_id !== conversationId) return
    untrack(() => {
      session.refusedCommand = null
      const { item } = refusal
      const message = refusedCommand(item.body, session.commands, refusal.message, refusal.status)
      if (!message || !composer.restore(item.body)) return
      session.discard(item.client_id)
      reply = refusedReplyTarget(item.reply_to_id, data.messages[conversationId] ?? []) ?? reply
      error = message
    })
  })

  async function saveEdit(message: Message, text: string) {
    if (!canSaveEdit(message.kind, text)) return
    error = null
    try {
      if (text !== message.body) await session.editMessage(message, text)
      if (editing?.id === message.id) editing = null
    } catch {
      error = 'Modification impossible.'
    }
  }

  /** « 🌐 Traduire » (`lang` null: the browser's language) or a language of « Traduire en… »: for me alone. */
  async function translate(message: Message, lang: string | null = null) {
    error = null
    try {
      await session.translate(message, lang)
    } catch (e) {
      // « Ce message est déjà en … » names the language from the server's list.
      const languages = session.translationLanguagesKnown
        ?? (e instanceof ApiError && e.status === 400 ? await session.translationLanguages().catch(() => null) : null)
      error = translationError(e, languages)
    }
  }

  async function remove(message: Message) {
    error = null
    if (editing?.id === message.id) editing = null
    if (reply?.id === message.id) reply = null
    try {
      await session.deleteMessage(message)
    } catch {
      error = 'Suppression impossible.'
    }
  }

  async function copy(message: Message) {
    try {
      await navigator.clipboard.writeText(message.body)
    } catch {
      error = 'Copie impossible.'
    }
  }

  function startReply(message: Message) {
    editing = null
    reply = message
    composer.focus()
  }

  function startEdit(message: Message) {
    reply = null
    gifOpen = false
    editing = message
  }

  const menuActionsNow = $derived.by(() => {
    const actions = menu ? menuActions(menu.message, me.id, voicePlayback.take !== 'idle', groupAdmin, session.savedMedia.has(menu.message.media_id), selfChat, !!data.privateTranslations[menu.message.id]) : null
    return actions && !canReact ? { ...actions, react: false } : actions
  })
  /** « Bloquer Max » or « Débloquer Max » in the menu: its author is a person I may block. */
  const menuBlock = $derived.by(() => {
    const author = menu ? data.users[menu.message.author_id] : undefined
    if (!author || !canBlock(author, me.id)) return null
    return blocked.has(author.id) ? unblockLabel(author.display_name) : blockLabel(author.display_name)
  })

  /** From the menu: blocking is confirmed first, unblocking is not. */
  function blockFromMenu(message: Message) {
    const author = data.users[message.author_id]
    if (!author) return
    if (blocked.has(author.id)) void setBlocked(author.id, false)
    else confirmingBlock = { id: author.id, name: author.display_name }
  }

  /** Back to the message once its « Signaler » closes: its « ⋯ » button, else the composer. */
  function focusMessage(id: string) {
    tick().then(() => {
      const row = [...(list?.querySelectorAll<HTMLElement>('[data-message-id]') ?? [])].find((e) => e.dataset.messageId === id)
      const more = row?.querySelector<HTMLElement>('.more')
      if (more) more.focus()
      else composer?.focus()
    })
  }

  async function setBlocked(userId: string, block: boolean) {
    error = null
    try {
      await session.setBlocked(userId, block)
    } catch (e) {
      error = blockError(e, block)
    }
  }

  const myReactions = $derived(
    new Set((menu ? data.reactions[menu.message.id] ?? [] : []).filter((r) => r.user_id === me.id).map((r) => r.emoji)),
  )

  // A message deleted or edited elsewhere while the composer edits it: the edit stops or follows.
  $effect(() => {
    if (!editing) return
    const current = (data.messages[conversationId] ?? []).find((m) => m.id === editing!.id)
    if (current?.deleted_at) untrack(() => (editing = null))
  })

  // The message of « Qui a lu » deleted elsewhere (or gone): the panel closes for good.
  $effect(() => {
    if (readById && !readByMessage) untrack(() => (readById = null))
  })

  // The message of « Réactions » gone: the panel closes for good (it closes itself once no reaction is left).
  $effect(() => {
    if (reactionsId && !reactionsMessage) untrack(() => (reactionsId = null))
  })

  /** A menu action on the menu's message, read when the action runs (the menu closes around it). */
  function onTarget<A extends unknown[]>(action: (message: Message, ...args: A) => void) {
    const target = menu?.message
    return (...args: A) => {
      if (target) action(target, ...args)
    }
  }

  /** The picker only adds: an emoji I already put stays. */
  function react(emoji: string) {
    const target = picking
    picking = null
    if (target && !(data.reactions[target.id] ?? []).some((r) => r.user_id === me.id && r.emoji === emoji)) void session.toggleReaction(target.id, emoji)
  }

  function openMenu(message: Message, x: number, y: number) {
    if (menuActions(message, me.id)) menu = { message, x, y }
  }

  /** The quoted message is the one shown when the photo was chosen, whatever happens during the conversion.
   * An animated GIF or WebP leaves as is after the size checks (#13); anything else becomes a JPEG. */
  async function sendPhoto(file: File, caption: string): Promise<boolean> {
    error = null
    const replyTo = reply?.id ?? null
    try {
      const buffer = await file.arrayBuffer()
      const animated = sniffAnimated(new Uint8Array(buffer))
      if (animated) {
        const problem = animatedProblem(file.size, animated)
        if (problem) {
          error = problem
          return false
        }
        session.sendAnimated(conversationId, new Blob([buffer], { type: animated.mime }), animated, caption, replyTo)
      } else {
        const jpeg = await toJpeg(file)
        session.sendPhoto(conversationId, jpeg, caption, replyTo)
      }
      if (reply?.id === replyTo) reply = null
      release('messageSent')
      tick().then(toBottom)
      return true
    } catch (e) {
      error = e instanceof UnreadableImage ? 'Ce format d’image n’est pas pris en charge par ton navigateur.' : 'Photo impossible à préparer.'
      return false
    }
  }

  /** A GIF touched in the panel leaves at once with the reply under way; the draft stays (#13). */
  function sendGif(gif: GifItem) {
    session.sendGif(conversationId, gif, reply?.id ?? null)
    reply = null
    gifOpen = false
    composer.focus()
    release('messageSent')
    tick().then(toBottom)
  }

  /**
   * A file, sent as it is, quoting the message shown when « Envoyer » was clicked. It is read into memory first:
   * the outbox then holds bytes it can always upload, even if the file changes or goes away on the disk.
   */
  async function sendFile(file: File, caption: string): Promise<boolean> {
    error = null
    const replyTo = reply?.id ?? null
    try {
      const copy = new File([await file.arrayBuffer()], file.name, { type: file.type })
      session.sendFile(conversationId, copy, caption, replyTo)
      if (reply?.id === replyTo) reply = null
      release('messageSent')
      tick().then(toBottom)
      return true
    } catch {
      error = 'Impossible de lire ce fichier.'
      return false
    }
  }

  /**
   * A video (docs/superpowers/specs/2026-11-12-video-messages-design.md), sent as it is with the poster the browser
   * made, quoting the message shown when « Envoyer » was clicked. Read into memory first, like a file.
   */
  async function sendVideo(file: File, video: VideoInfo, caption: string): Promise<boolean> {
    error = null
    const replyTo = reply?.id ?? null
    try {
      const copy = new Blob([await file.arrayBuffer()], { type: file.type || 'video/mp4' })
      session.sendVideo(conversationId, copy, video.poster, { duration_ms: video.durationMs, width: video.width, height: video.height }, caption, replyTo)
      if (reply?.id === replyTo) reply = null
      release('messageSent')
      tick().then(toBottom)
      return true
    } catch {
      error = VIDEO_TEXT.unreadable
      return false
    }
  }

  /** A voice take (#14), quoting the message shown when « Envoyer » was clicked. */
  function sendVoice(audio: Blob, durationMs: number) {
    error = null
    session.sendVoice(conversationId, audio, durationMs, reply?.id ?? null)
    reply = null
    release('messageSent')
    tick().then(toBottom)
  }

  // Another conversation, or leaving it: an unsent take is dropped (and the player stops).
  $effect(() => {
    void conversationId
    return () => { composer?.discardVoice(); voicePlayback.stop() }
  })

  function drop(event: DragEvent) {
    event.preventDefault()
    dragging = false
    const dropped = [...(event.dataTransfer?.files ?? [])]
    // Any other file waits above the field, like a chosen one (one at a time: the first): an MP4 or a MOV as a video.
    const other = dropped.find((file) => !isImageFile(file))
    if (other && sendableVideo(other) === 'video') void composer.stageVideo(other)
    else if (other) composer.stageFile(other)
    // Photos are sent one after the other, so that they arrive in the order they were dropped.
    void (async () => {
      for (const file of dropped.filter(isImageFile)) await sendPhoto(file, '')
    })()
  }

  // The local reply suggestion (#217), asked again on each change of the messages, the draft's emptiness, the
  // quoted message, the edit, the title and the setting. The lines go oldest first, my sends still waiting included.
  let draftEmpty = $state(true)
  $effect(() => {
    // Each author by their name in this conversation (#261): `Le Baron @Rob` in a group.
    const line = (m: Message): SuggestionLine => {
      const author = data.users[m.author_id]
      return { ...lineOf(m, author, me.id), authorName: author ? nameOf(m.author_id).text : '' }
    }
    const lines = rows.map((row): SuggestionLine => row.type === 'message'
      ? line(row.message)
      : { id: row.key, authorName: nameOf(me.id).text, authorKind: me.kind, isMine: true, kind: row.item.kind, body: row.item.body, isDeleted: false })
    const quoted = reply ? line(reply) : null
    const args = [conversationId, title, lines, quoted, draftEmpty && !editing, replySuggestionSetting.enabled] as const
    untrack(() => replySuggestions.update(...args))
  })
  const suggestion = $derived(editing ? null : replySuggestions.text(conversationId))
  // Leaving the conversation (another one, or the view goes) drops its request under way.
  $effect(() => {
    const left = conversationId
    return () => replySuggestions.leave(left)
  })

  const editPreview = $derived(
    editing
      ? { text: editing.body, preview: messagePreview(editing), allowsEmpty: canSaveEdit(editing.kind, '') }
      : null,
  )

  const replyPreview = $derived(
    reply ? { author: reply.author_id === me.id ? 'toi' : data.users[reply.author_id] ? nameOf(reply.author_id).text : 'quelqu’un', text: messagePreview(reply) } : null,
  )
</script>

<svelte:window onkeydown={searchKey} />

{#snippet searchResult(message: Message, line: ResultLine, onclick: () => void, testId: string)}
  <button type="button" class="result" {onclick} data-testid={testId}>
    <span class="result-top">
      <span class="result-author">{authorLine(message)}</span>
      <span class="result-date">{listTimestamp(new Date(message.created_at), now)}</span>
    </span>
    <span class="result-line">{#if line.sign}{line.sign}&nbsp;{/if}{#each lineParts(line) as part, i (i)}{#if part.bold}<strong>{part.text}</strong>{:else}{part.text}{/if}{/each}</span>
  </button>
{/snippet}

{#snippet askSource(message: Message)}{@render searchResult(message, sourceLine(message), () => showSource(message), 'ask-source')}{/snippet}

<div class="conversation" role="region" aria-label={title}
  ondragover={(e) => { e.preventDefault(); dragging = true }} ondragleave={() => (dragging = false)} ondrop={drop}>
  <header>
    {#snippet headerContent()}
      <Avatar name={title} mediaId={avatar.mediaId} emoji={avatar.emoji} kind={avatar.kind} size={34} />
      <div class="heading">
        <h2>{#if bijouId}<KindIcon kind="bijou" />{/if}{title}</h2>
        {#if subtitle}<p class="subtitle">{subtitle}</p>{/if}
      </div>
    {/snippet}
    {#if searching}
      <input bind:this={searchField} class="field search-field" type="search" placeholder={SEARCH_TEXT.open} aria-label={SEARCH_TEXT.open}
        bind:value={searchText} oninput={searchEdited} enterkeyhint="search" data-testid="conversation-search-field" />
      <button type="button" class="button-plain" onclick={() => closeSearch()} data-testid="conversation-search-close">{SEARCH_TEXT.close}</button>
    {:else}
      <button type="button" class="header-button" onclick={() => (bijouId ? router.go(`/b/${bijouId}`) : (infoOpen = true))}
        title={bijouId ? 'Voir le Bijou' : isGroup ? 'Infos du groupe' : 'Infos'} data-testid="conversation-header">{@render headerContent()}</button>
      <button type="button" class="search-button" onclick={openSearch} aria-label={SEARCH_TEXT.open} title={SEARCH_TEXT.open} data-testid="conversation-search">
        <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><circle cx="10.5" cy="10.5" r="6" fill="none" stroke="currentColor" stroke-width="2" /><path d="m15 15 5 5" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" /></svg>
      </button>
    {/if}
  </header>

  <div class="messages-area">
  <div class="messages" class:landing={!landed} bind:this={scroller} onscroll={scrolled} data-testid="messages">
    <div bind:this={list}>
      {#if !hasOlder}<p class="start">Début de la conversation</p>{/if}
      {#each rows as row (row.key)}
        {#if row.position.daySeparator}<p class="day">{row.position.daySeparator}</p>{/if}
        {#if divider?.aboveId === row.key}<p class="unread-bar">{divider.label}</p>{/if}
        <div data-row={row.key} class="row-wrap">
          {#if row.type === 'message' && hidesMessage(row.message, blocked, isGroup, revealed)}
            {@const hiddenId = row.message.id}
            <button type="button" class="hidden-message" onclick={() => revealed.add(hiddenId)} data-testid="blocked-message">{BLOCK_TEXT.hiddenMessage}</button>
          {:else}
            <Bubble {row} {session} {isGroup} names={mentionNames} quick={canReact ? quick : []} onReply={startReply} onShowPhoto={(m) => (viewing = m)} onJump={jump} onMenu={openMenu} onReactions={(m) => (reactionsId = m.id)} onVoiceError={(m) => (error = m)} />
          {/if}
        </div>
      {/each}
    </div>
  </div>
  {#if jumpShown}
    <button type="button" class="jump" onclick={jumpToLatest} aria-label={jumpLabel(jumpCount)} title="Aller aux derniers messages" data-testid="jump-to-latest">
      <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="m6 9.5 6 6 6-6" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" /></svg>
      {#if jumpCount > 0}<span class="jump-badge" data-testid="jump-count">{badgeText(jumpCount)}</span>{/if}
    </button>
  {/if}
  {#if searching && resultsOpen && found.phase !== 'idle'}
    <div class="search-results" data-testid="search-results">
      <ul aria-label={SEARCH_TEXT.results}>
        {#if askShown(ask, session.askSupport, found.phase)}
          <li class="ask"><AskAiCard {ask} onAsk={() => asker.ask()} source={askSource} iconSize={36} /></li>
        {/if}
        {#each listed as { message, index } (message.id)}
          <li>{@render searchResult(message, resultLine(found.query, message),
            () => (isElsewhere(message, conversationId) ? openElsewhere(message) : void showResult(index)), 'search-result')}</li>
        {/each}
      </ul>
      {#if found.phase === 'loading' && listed.length === 0}
        <p class="search-status" role="status">{SEARCH_TEXT.searching}</p>
      {:else if found.phase === 'ready' && listed.length === 0 && !moreResults}
        <p class="search-status">{SEARCH_TEXT.noneHere}</p>
      {:else if found.phase === 'unavailable'}
        <p class="search-status">{SEARCH_TEXT.unavailableHere}</p>
      {:else if found.phase === 'error' || found.phase === 'rateLimited'}
        <p class="search-status" role="alert">
          {found.phase === 'error' ? SEARCH_TEXT.error : SEARCH_TEXT.rateLimited}
          <button type="button" class="button-plain" onclick={() => inConversation.retry()}>{SEARCH_TEXT.retry}</button>
        </p>
      {:else if found.phase === 'ready' && moreResults}
        <div class="search-end" use:nearEnd={{ count: found.messages.length, onVisible: () => void inConversation.loadMore() }}></div>
      {/if}
    </div>
  {/if}
  </div>

  {#if jumping}<p class="banner" role="status" data-testid="jumping">{SEARCH_TEXT.jumping}</p>{/if}
  {#if typing}<p class="typing">{typing}</p>{/if}
  {#if error}<p class="error-text banner" role="alert">{error} <button class="button-plain" onclick={() => (error = null)}>OK</button></p>{/if}
  {#if notice}<p class="banner" role="status" data-testid="reminder-notice">{notice} <button class="button-plain" onclick={() => (notice = null)}>OK</button></p>{/if}

  {#if searching && !resultsOpen && position !== null}
    <div class="search-bar" role="toolbar" aria-label={SEARCH_TEXT.results} data-testid="search-bar">
      <span class="search-position" aria-live="polite" data-testid="search-position">{positionLabel(position.index, position.count, moreResults)}</span>
      <button type="button" class="search-step" onclick={() => void olderResult()} disabled={!canGoOlder(position.index, position.count, moreResults)}
        aria-label={SEARCH_TEXT.older} title={SEARCH_TEXT.older} data-testid="search-older">
        <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="m6 14.5 6-6 6 6" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" /></svg>
      </button>
      <button type="button" class="search-step" onclick={newerResult} disabled={!canGoNewer(position.index)}
        aria-label={SEARCH_TEXT.newer} title={SEARCH_TEXT.newer} data-testid="search-newer">
        <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="m6 9.5 6 6 6-6" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" /></svg>
      </button>
      <button type="button" class="button-plain search-list" onclick={() => (resultsOpen = true)} data-testid="search-results-button">{SEARCH_TEXT.results}</button>
    </div>
  {/if}

  <!-- Hidden, not removed, while searching: the draft and the take under way stay. -->
  <div class="composer-area" hidden={searching}>
  {#if pill !== null && summaryFor === null}
    <div class="summary-pill">
      <button type="button" class="pill" onclick={() => (summaryFor = pill)} data-testid="summary-pill"><Sparkles size={15} />{SUMMARY_TEXT.pill}</button>
      <button type="button" class="pill-dismiss" onclick={() => release('pillDismissed')} aria-label={SUMMARY_TEXT.dismiss} title={SUMMARY_TEXT.dismiss}>
        <svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true"><path fill="currentColor" d="M18.3 5.7a1 1 0 0 0-1.4 0L12 10.6 7.1 5.7a1 1 0 0 0-1.4 1.4l4.9 4.9-4.9 4.9a1 1 0 1 0 1.4 1.4l4.9-4.9 4.9 4.9a1 1 0 0 0 1.4-1.4L13.4 12l4.9-4.9a1 1 0 0 0 0-1.4z"/></svg>
      </button>
    </div>
  {/if}
  <BijouSuggestionBar {session} {conversationId} onCreate={(suggestion) => (bijouForm = { suggestion })} />
  {#if pollOpen}
    <PollComposer initialQuestion={pollQuestion} onSend={(poll) => session.sendPoll(conversationId, poll)} onClose={() => { pollOpen = false; composer.focus() }} />
  {/if}
  {#if gifOpen && !editing}
    <GifPanel load={(q, p, signal) => session.gifs(q, p, signal)} onPick={sendGif} onClose={() => { gifOpen = false; composer.focus() }} />
  {/if}
  {#if writing.kind === 'iBlocked'}
    {@const userId = writing.userId}
    <div class="blocked-bar" data-testid="composer-blocked">
      <span>{writing.text}</span>
      <button type="button" class="button-plain" onclick={() => setBlocked(userId, false)} data-testid="composer-unblock">{BLOCK_TEXT.unblock}</button>
    </div>
  {:else if writing.kind === 'cannotWrite'}
    <div class="blocked-bar refused" role="status" data-testid="composer-refused">{writing.text}</div>
  {/if}
  <div class="composer-wrap" hidden={writing.kind === 'iBlocked'}>
  <Composer bind:this={composer} names={mentionCandidates(mentionable)} botNames={mentionBotNames(mentionable)} {nicknames} reply={replyPreview} editing={editPreview}
    onSend={send} onPhoto={sendPhoto} onGif={() => (gifOpen = true)} onPoll={() => { pollQuestion = ''; pollOpen = true }} onBijou={() => (bijouForm = { suggestion: null })} onFile={sendFile} onVideo={sendVideo} onFileError={(m) => (error = m)} onVoice={sendVoice} onVoiceError={(m) => (error = m)} onTyping={() => { if (!selfChat) session.typingIn(conversationId) }} onCancelReply={() => (reply = null)}
    onCancelEdit={() => { editing = null; composer.focus() }}
    {suggestion} onDismissSuggestion={() => replySuggestions.dismiss(conversationId)} onDraftEmpty={(empty) => (draftEmpty = empty)}
    commands={session.commands} onShortcut={openShortcut} onReminder={scheduleReminder} />
  </div>
  </div>

  {#if menu && menuActionsNow}
    <MessageMenu x={menu.x} y={menu.y} actions={menuActionsNow} quick={canReact ? quick : []} mine={myReactions}
      onReact={onTarget((m, emoji: string) => session.toggleReaction(m.id, emoji))}
      onMore={onTarget((m) => (picking = m))}
      onReply={onTarget(startReply)}
      onCopy={onTarget(copy)}
      onReadBy={onTarget((m) => (readById = m.id))}
      hasReactions={visibleReactions(data.reactions[menu.message.id] ?? [], blocked).length > 0} onReactions={onTarget((m) => (reactionsId = m.id))}
      gif={!!menu.message.image?.animated} onSave={onTarget((m) => saveMessagePhoto(m, session.savedMedia))}
      onSaveFile={onTarget((m) => saveMessageFile(m, session.savedMedia))}
      onEdit={onTarget(startEdit)}
      onDelete={onTarget(remove)}
      onClosePoll={onTarget((m) => session.closePoll(m))}
      onTranslate={onTarget((m) => void translate(m))}
      onTranslateTo={onTarget((m) => (translatingTo = m))}
      onHideTranslation={onTarget((m) => session.hideTranslation(m.id))}
      onReport={onTarget((m) => (reporting = m))}
      block={menuBlock} onBlock={onTarget(blockFromMenu)}
      onClose={() => (menu = null)} />
  {/if}
  {#if reporting}
    {@const target = reporting}
    {@const author = data.users[target.author_id]}
    <ReportSheet {session} message={target} authorName={author?.display_name ?? 'cette personne'} blockable={canBlock(author, me.id) && !blocked.has(target.author_id)}
      onDone={(text) => { focusMessage(target.id); reporting = null; notice = text }} onClose={() => { focusMessage(target.id); reporting = null }} />
  {/if}
  {#if confirmingBlock}
    {@const person = confirmingBlock}
    <BlockConfirm name={person.name} onCancel={() => (confirmingBlock = null)} onConfirm={() => { void setBlocked(person.id, true); confirmingBlock = null }} />
  {/if}
  {#if translatingTo}
    {@const target = translatingTo}
    <LanguagePicker load={() => session.translationLanguages()} onPick={(code) => { translatingTo = null; void translate(target, code) }} onClose={() => (translatingTo = null)} />
  {/if}
  {#if picking}
    <EmojiPicker onClose={() => (picking = null)} onPick={react} />
  {/if}

  {#if dragging}<div class="drop" aria-hidden="true">Dépose une photo, une vidéo ou un fichier</div>{/if}
  {#if readByMessage}<ReadBy {session} message={readByMessage} onClose={() => (readById = null)} />{/if}
  {#if reactionsMessage}<ReactionsList {session} message={reactionsMessage} onClose={() => (reactionsId = null)} />{/if}
  {#if summaryFor !== null}
    <SummaryPanel {session} {conversationId} unread={summaryFor} names={mentionNames} onClose={() => { summaryFor = null; release('summaryClosed') }} />
  {/if}
  {#if bijouForm}
    <BijouComposer {session} mode={{ kind: 'create', origin: conversationId, suggestion: bijouForm.suggestion, title: bijouForm.title, startsAt: bijouForm.startsAt }}
      onDone={() => { bijouForm = null; tick().then(toBottom) }} onClose={() => { bijouForm = null; composer.focus() }} />
  {/if}
  {#if infoOpen}<ConversationInfo {session} {conversationId} onClose={() => (infoOpen = false)} />{/if}
  {#if viewing?.media_id}
    {@const mediaId = viewing.media_id}
    <PhotoViewer {mediaId} date={new Date(viewing.created_at)} mime={viewing.image?.mime ?? null} animated={!!viewing.image?.animated}
      video={viewing.kind === 'video' ? { poster: !!viewing.video?.poster } : null}
      onSave={() => session.savedMedia.mark(mediaId)} onClose={() => (viewing = null)} />
  {/if}
</div>

<style>
  .composer-area { position: relative; }
  .blocked-bar.refused { padding: 8px 16px; }
  .blocked-bar { display: flex; align-items: center; justify-content: center; flex-wrap: wrap; gap: 4px 12px; padding: 14px 16px; border-top: 1px solid var(--border); color: var(--meta); font-size: 0.93em; text-align: center; }
  .hidden-message { display: block; margin: 2px auto; padding: 5px 12px; border: 0; border-radius: 999px; background: var(--bubble-in); color: var(--meta); font: inherit; font-size: 0.85em; font-style: italic; }
  .hidden-message:hover { background: var(--hover); }
  .summary-pill { display: flex; justify-content: center; align-items: center; gap: 4px; padding: 6px 16px 2px; }
  .pill { display: inline-flex; align-items: center; gap: 7px; border: 0; border-radius: 999px; padding: 7px 14px 7px 12px; background: var(--brand); color: #fff; font-weight: 600; font-size: 0.9em; box-shadow: 0 2px 8px color-mix(in srgb, var(--brand) 35%, transparent); }
  .pill:hover { background: color-mix(in srgb, var(--brand) 88%, #000); }
  .pill-dismiss { display: grid; place-items: center; width: 28px; height: 28px; border: 0; border-radius: 50%; background: none; color: var(--meta); }
  .pill-dismiss:hover { background: var(--hover); color: var(--text); }
  .conversation { flex: 1; min-width: 0; display: flex; flex-direction: column; position: relative; }
  header { display: flex; align-items: center; gap: 10px; padding: 10px 16px; border-bottom: 1px solid var(--border); }
  .header-button:hover { background: var(--hover); }
  .header-button { display: flex; align-items: center; gap: 10px; min-width: 0; border: 0; background: transparent; padding: 0; color: inherit; font: inherit; text-align: left; cursor: pointer; }
  .heading { min-width: 0; }
  h2 { margin: 0; font-size: 1.05em; }
  .subtitle { margin: 0; font-size: 0.8em; color: var(--meta); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .messages-area { flex: 1; min-height: 0; display: flex; flex-direction: column; position: relative; }
  .messages { flex: 1; min-height: 0; overflow-y: auto; padding: 8px 0 12px; }
  .jump { position: absolute; right: 18px; bottom: 14px; width: 40px; height: 40px; border-radius: 50%; display: grid; place-items: center; padding: 0;
    border: 1px solid var(--border); background: var(--card-on-in); color: var(--accent); box-shadow: var(--shadow); animation: jump-in 0.16s ease-out; }
  .jump:hover { background: color-mix(in srgb, var(--card-on-in) 88%, var(--text)); }
  .jump:focus-visible { outline: 2px solid var(--brand); outline-offset: 2px; }
  .jump-badge { position: absolute; top: -11px; right: -6px; min-width: 20px; height: 20px; padding: 0 6px; border-radius: 10px; background: var(--brand); color: #fff;
    font-size: 0.75em; font-weight: 700; display: grid; place-items: center; border: 2px solid var(--bg); box-sizing: content-box; }
  @keyframes jump-in { from { opacity: 0; transform: scale(0.8); } }
  @media (prefers-reduced-motion: reduce) { .jump { animation: none; } }
  .messages.landing { visibility: hidden; }
  .day, .start { text-align: center; color: var(--meta); font-size: 0.8em; margin: 14px 0 6px; font-weight: 600; }
  .unread-bar { text-align: center; margin: 10px 0; padding: 4px; background: var(--bubble-in); color: var(--meta); font-size: 0.82em; }
  .typing { margin: 0; padding: 2px 18px 4px; color: var(--meta); font-size: 0.85em; }
  .banner { margin: 0; padding: 4px 16px; }
  .row-wrap { transition: background 0.4s; }
  :global(.row-wrap.flash) { background: color-mix(in srgb, var(--brand) 18%, transparent); }
  /* Search (#31). */
  .search-button { margin-left: auto; flex: none; width: 34px; height: 34px; display: grid; place-items: center; padding: 0; border: 0; border-radius: 8px; background: none; color: var(--accent); }
  .search-button:hover { background: var(--hover); }
  .search-field { flex: 1; min-width: 0; padding: 7px 10px; }
  .search-results { position: absolute; inset: 0; z-index: 2; overflow-y: auto; background: var(--bg); }
  .search-results ul { list-style: none; margin: 0; padding: 6px 8px; }
  .result { width: 100%; display: grid; gap: 3px; padding: 8px 10px; border: 0; border-radius: 10px; background: none; color: inherit; font: inherit; text-align: left; }
  .result:hover { background: var(--hover); }
  .result-top { display: flex; gap: 8px; align-items: baseline; justify-content: space-between; min-width: 0; }
  .result-author { min-width: 0; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .result-date { flex: none; color: var(--meta); font-size: 0.8em; }
  /* Two lines at most, the end cut by the display. */
  .result-line { min-width: 0; color: var(--meta); font-size: 0.93em; overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2;
    overflow-wrap: anywhere; }
  .result-line strong { color: var(--text); font-weight: 700; }
  .ask { padding-bottom: 2px; }
  .search-status { margin: 0; padding: 16px; color: var(--meta); text-align: center; font-size: 0.93em; }
  .search-end { height: 1px; }
  .search-bar { display: flex; align-items: center; gap: 6px; padding: 10px 16px; border-top: 1px solid var(--border); }
  .search-position { flex: 1; color: var(--meta); font-size: 0.9em; font-variant-numeric: tabular-nums; }
  .search-step { width: 34px; height: 34px; display: grid; place-items: center; padding: 0; border: 0; border-radius: 50%; background: none; color: var(--accent); }
  .search-step:hover:not(:disabled) { background: var(--hover); }
  .search-step:disabled { color: var(--meta); opacity: 0.45; }
  .search-list { margin-left: 6px; }
  .drop { position: absolute; inset: 0; display: grid; place-items: center; background: color-mix(in srgb, var(--brand) 18%, transparent); border: 3px dashed var(--brand); font-weight: 600; pointer-events: none; }
</style>
