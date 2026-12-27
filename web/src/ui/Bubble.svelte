<script lang="ts">
  import type { Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { formatTime, remindLabel } from '../lib/logic/dates'
  import { authorColor, isSystem } from '../lib/logic/people'
  import { messagePreview, viaAgentLabel } from '../lib/logic/text'
  import { readBy, readByMembers, readReceipt, receiptLabel } from '../lib/logic/reads'
  import { chipTapRemoves, reactionChips } from '../lib/logic/reactions'
  import { displayedStyle, fontCss, messageStyleOf } from '../lib/logic/style'
  import type { TimelineRow } from './timeline'
  import Avatar from './Avatar.svelte'
  import Crowned from './Crowned.svelte'
  import { isKing } from '../lib/logic/reactionStats'
  import MarkdownView from './MarkdownView.svelte'
  import VoiceMessage from './VoiceMessage.svelte'
  import FileCard from './FileCard.svelte'
  import PollCard from './PollCard.svelte'
  import BijouCard from './BijouCard.svelte'
  import LinkPreviewCard from './LinkPreviewCard.svelte'
  import { shownLinkPreview } from '../lib/logic/linkPreview'
  import { animatedOrder, bubbleImageSize, GIF_TEXT } from '../lib/logic/animated'
  import { playback, watchAnimated } from './animatedPlayback.svelte'
  import StillImage from './StillImage.svelte'
  import SavedBadge from './SavedBadge.svelte'
  import { SHARED_TEXT } from '../lib/logic/sharedMedia'
  import { memberNameIn } from '../lib/logic/memberName'
  import { translatedText, TRANSLATION_TEXT } from '../lib/logic/privateTranslation'
  import { formatVideoDuration, uploadPercentLabel, VIDEO_TEXT } from '../lib/logic/video'
  import { visibleReactions } from '../lib/logic/blocking'

  let {
    row, session, isGroup, names, quick, onReply, onShowPhoto, onJump, onMenu, onReactions, onVoiceError,
  }: {
    row: TimelineRow
    session: Session
    isGroup: boolean
    names: string[]
    quick: string[]
    onReply: (message: Message) => void
    onShowPhoto: (message: Message) => void
    onJump: (messageId: string) => void
    /** Opens the message's menu at this point of the window. */
    onMenu: (message: Message, x: number, y: number) => void
    /** Opens « Réactions » (who reacted with what) for the message. */
    onReactions: (message: Message) => void
    /** A voice message could not be played: the text to show. */
    onVoiceError: (message: string) => void
  } = $props()

  const data = $derived(session.data)
  const message = $derived(row.type === 'message' ? row.message : null)
  const item = $derived(row.type === 'pending' ? row.item : null)
  const author = $derived(message ? data.users[message.author_id] : data.users[session.me.id] ?? session.me)
  /** A member's name in this conversation (#261): nickname, `@real name`, title. */
  const nameOf = (userId: string) => memberNameIn(data, conversationId, userId)
  const authorName = $derived(author ? nameOf(author.id) : null)
  const isBot = $derived(author?.kind === 'bot')
  const isSystemAuthor = $derived(isSystem(author))
  const body = $derived(message ? message.body : item!.body)
  const deleted = $derived(!!message?.deleted_at)
  const linkPreview = $derived(shownLinkPreview(message?.link_preview, deleted))
  const kind = $derived(message ? message.kind : item!.kind)
  // An animated image (#13): its own size, playing in one of the 3 places, else its JPEG thumbnail.
  const picture = $derived(message ? message.image ?? null : item?.image ?? null)
  const animated = $derived(kind === 'image' && !!picture?.animated)
  const gifSize = $derived(picture ? bubbleImageSize(picture.width, picture.height) ?? { width: 200, height: 150 } : null)
  const order = $derived(animatedOrder(message ? message.seq : null, message ? message.created_at : item!.created_at))
  const playing = $derived(animated && playback.playing.has(row.key))
  /** The photo (or GIF) was saved in this browser: « Déjà enregistrée » in its corner. */
  const saved = $derived(kind === 'image' && session.savedMedia.has(message?.media_id))
  /** A video message (docs/superpowers/specs/2026-11-12-video-messages-design.md): its length (null when unknown), its
   *  size (16:9 when unknown), its poster (the server's, or the one the browser made for a send under way). */
  const videoMs = $derived(message ? message.video?.duration_ms ?? null : item?.duration_ms ?? null)
  const videoSize = $derived.by(() => {
    const size = message ? message.video : item?.video
    return bubbleImageSize(size?.width ?? 0, size?.height ?? 0) ?? bubbleImageSize(1600, 900)!
  })
  /** How much of a video under way has left (#355): a ring and « 42 % » until all is sent, then the spinner again
   *  until the server's message. null before the first byte (a reload, a retry), and once all is sent. */
  const videoPercent = $derived.by(() => {
    if (!item || item.kind !== 'video' || item.status !== 'pending') return null
    const percent = session.uploadProgress[item.client_id]
    return percent === undefined || percent >= 100 ? null : percent
  })
  const videoLabel = $derived(videoMs !== null ? `${VIDEO_TEXT.open}, ${formatVideoDuration(videoMs)}` : VIDEO_TEXT.open)
  /** A file message's file: the server's, or the one still in the outbox. */
  const file = $derived(message ? message.file : item!.file)
  const replyToId = $derived(message ? message.reply_to_id : item!.reply_to_id)
  const created = $derived(new Date(message ? message.created_at : item!.created_at))
  // A Bijou's card names its author in its own header.
  const showName = $derived(isGroup && !row.mine && row.position.startsRun && !(kind === 'bijou' && message?.bijou))
  const color = $derived(message ? authorColor(message.author_id) : null)
  const conversationId = $derived(message ? message.conversation_id : item!.conversation_id)
  const style = $derived(displayedStyle(messageStyleOf(author), row.mine, session.showOthersStylesIn(conversationId)))
  const hasMenu = $derived(!!message && message.kind !== 'system' && !deleted)
  /** A Bijou's card takes the whole bubble (an older server sends none: its fallback text is shown). */
  const bijouCard = $derived(kind === 'bijou' && !deleted ? message?.bijou ?? null : null)
  /** A « /traduire » (its mark under the text; the original, when kept, unfolds on a click). */
  const translation = $derived(!deleted ? message?.translation ?? null : null)
  let originalShown = $state(false)
  /** My private translation (« Traduire » in the menu): shown in place of the text, the caption or the transcript;
   * « Voir l'original » brings the message back as written. */
  const privateTranslation = $derived(message && !deleted ? data.privateTranslations?.[message.id] ?? null : null)
  let privateOriginalShown = $state(false)
  $effect(() => {
    if (!privateTranslation) privateOriginalShown = false
  })
  const privateText = $derived(translatedText(privateTranslation, privateOriginalShown))
  const translatingNow = $derived(!!message && !!session.translating?.[message.id])

  function contextMenu(event: MouseEvent) {
    if (!message || !hasMenu) return
    event.preventDefault()
    onMenu(message, event.clientX, event.clientY)
  }

  // A long press (500 ms without moving) opens the menu too; the click that ends it does nothing.
  let pressTimer: ReturnType<typeof setTimeout> | null = null
  let pressStart = { x: 0, y: 0 }
  let pressed = false
  function pressDown(event: PointerEvent) {
    if (!message || !hasMenu || event.button !== 0) return
    pressed = false
    pressStart = { x: event.clientX, y: event.clientY }
    const target = message
    pressTimer = setTimeout(() => {
      pressTimer = null
      pressed = true
      onMenu(target, pressStart.x, pressStart.y)
    }, 500)
  }
  function pressMove(event: PointerEvent) {
    if (pressTimer && Math.hypot(event.clientX - pressStart.x, event.clientY - pressStart.y) > 8) pressEnd()
  }
  function pressEnd() {
    if (pressTimer) clearTimeout(pressTimer)
    pressTimer = null
  }
  function swallowClick(event: MouseEvent) {
    if (!pressed) return
    pressed = false
    event.preventDefault()
    event.stopPropagation()
  }

  function moreButton(event: MouseEvent) {
    if (!message) return
    const rect = (event.currentTarget as HTMLElement).getBoundingClientRect()
    onMenu(message, rect.left, rect.bottom + 4)
  }

  const original = $derived(replyToId ? (data.messages[message?.conversation_id ?? item!.conversation_id] ?? []).find((m) => m.id === replyToId) : null)
  const originalAuthor = $derived(original ? (original.author_id === session.me.id ? 'Toi' : (data.users[original.author_id] ? nameOf(original.author_id).text : 'Quelqu’un')) : null)

  // The audience of « Qui a lu »: the « Lu par n » here and its list always agree.
  const receipt = $derived.by(() => {
    if (!message || !row.mine || message.kind === 'system') return null
    const members = readByMembers(data.members[message.conversation_id] ?? {}, data.users)
    return receiptLabel(readReceipt(readBy(message, members, session.me.id)))
  })

  /** Without the reactions of the people I blocked (#3). */
  const chips = $derived(message ? reactionChips(visibleReactions(data.reactions[message.id] ?? [], session.blocked), session.me.id) : [])
  function who(userIds: string[]): string {
    return userIds.map((id) => (id === session.me.id ? 'Toi' : data.users[id] ? nameOf(id).text : '?')).join(', ')
  }

  // A click on a chip reacts like it (Telegram style: mine comes off), or opens « Réactions » where the message
  // takes no reaction; a long press (500 ms without moving) or a right click opens « Réactions ».
  function chipClick(chip: { emoji: string; includesMe: boolean }) {
    if (!message) return
    if (chipTapRemoves(message, chip) === null) onReactions(message)
    else session.toggleReaction(message.id, chip.emoji)
  }
  function chipsContextMenu(event: MouseEvent) {
    if (!message) return
    event.preventDefault()
    onReactions(message)
  }
  let chipTimer: ReturnType<typeof setTimeout> | null = null
  let chipStart = { x: 0, y: 0 }
  let chipPressed = false
  function chipDown(event: PointerEvent) {
    if (!message || event.button !== 0) return
    chipPressed = false
    chipStart = { x: event.clientX, y: event.clientY }
    const target = message
    chipTimer = setTimeout(() => {
      chipTimer = null
      chipPressed = true
      onReactions(target)
    }, 500)
  }
  function chipMove(event: PointerEvent) {
    if (chipTimer && Math.hypot(event.clientX - chipStart.x, event.clientY - chipStart.y) > 8) chipEnd()
  }
  function chipEnd() {
    if (chipTimer) clearTimeout(chipTimer)
    chipTimer = null
  }
  /** The click that ends a long press does not react. */
  function swallowChipClick(event: MouseEvent) {
    if (!chipPressed) return
    chipPressed = false
    event.preventDefault()
    event.stopPropagation()
  }

  // A photo not sent yet shows from the browser's memory.
  let localUrl: string | null = $state(null)
  $effect(() => {
    if (!item?.jpeg) return
    const url = URL.createObjectURL(item.jpeg)
    localUrl = url
    return () => URL.revokeObjectURL(url)
  })
  // So does the poster of a video not sent yet.
  let localPoster: string | null = $state(null)
  $effect(() => {
    const poster = item?.poster
    if (!poster) {
      localPoster = null
      return
    }
    const url = URL.createObjectURL(poster)
    localPoster = url
    return () => URL.revokeObjectURL(url)
  })
</script>

{#if message?.kind === 'system'}
  <p class="system">{message.body}</p>
{:else}
  <div class="row" class:mine={row.mine} class:run-start={row.position.startsRun} data-message-id={message?.id}>
    {#if isGroup && !row.mine}
      <div class="avatar-slot">
        {#if row.position.endsRun && author}
          <Crowned king={isKing(data.conversations[message?.conversation_id ?? ''], author.id)} size={28}>
            <Avatar name={author.display_name} mediaId={author.avatar_media_id} kind={isBot ? 'bot' : 'person'} size={28} />
          </Crowned>
        {/if}
      </div>
    {/if}
    <div class="column">
      {#if showName && author && authorName}
        <span class="author" style:--light={color?.light} style:--dark={color?.dark}>{authorName.primary}{#if authorName.real}<span class="real-name">{authorName.real}</span>{/if}{#if authorName.title}<span class="bot-tag title-tag">{authorName.title}</span>{/if}{#if isBot}<span class="bot-tag" aria-label="intelligence artificielle">IA</span>{:else if isSystemAuthor}<span class="bot-tag" aria-label="message de l’application Bije">Bije</span>{/if}</span>
      {/if}
      <!-- svelte-ignore a11y_no_static_element_interactions (the menu is also reachable with the « ⋯ » button) -->
      <div class="bubble-line" oncontextmenu={contextMenu} onpointerdown={pressDown} onpointermove={pressMove}
        onpointerup={pressEnd} onpointercancel={pressEnd} onpointerleave={pressEnd} onclickcapture={swallowClick}>
        <div class="bubble" class:failed={item?.status === 'failed'} class:styled={!!style && !bijouCard} class:with-card={!!linkPreview} class:bijou={!!bijouCard}
          style:--styled-bg={style?.bubble} style:--styled-fg={style?.text} style:font-family={style ? fontCss(style.font) : null}
          style:--mention-color={row.mine || style ? 'currentColor' : null} style:--mention-decoration={row.mine || style ? 'underline' : null}>
          {#if replyToId}
            <button class="quote" onclick={() => replyToId && onJump(replyToId)} aria-label="Message cité">
              {#if original}
                <span class="quote-author">{originalAuthor}</span>
                <span class="quote-text">{messagePreview(original)}</span>
              {:else}
                <span class="quote-text">Message plus ancien</span>
              {/if}
            </button>
          {/if}
          {#if kind === 'image' && !deleted && animated && gifSize}
            <div class="gif" style:width="{gifSize.width}px" style:height="{gifSize.height}px" use:watchAnimated={{ id: row.key, order }}>
              {#if message?.media_id}
                <button class="photo" onclick={() => message?.media_id && onShowPhoto(message)} aria-label={GIF_TEXT.bubble}>
                  <img src={playing ? `/media/${message.media_id}` : `/media/${message.media_id}/thumb`} alt="" />
                </button>
              {:else if item?.gif_id}
                {#if playing}<img src="/gifs/preview/{encodeURIComponent(item.gif_id)}" alt="" />{:else}<StillImage src="/gifs/preview/{encodeURIComponent(item.gif_id)}" />{/if}
              {:else if localUrl}
                <div class="gif-pending" role="img" aria-label={GIF_TEXT.badge}>
                  {#if playing}<img src={localUrl} alt="" />{:else}<StillImage blob={item?.jpeg} />{/if}
                </div>
              {/if}
              <span class="gif-badge" aria-hidden="true">{GIF_TEXT.badge}</span>
              {#if saved}<SavedBadge label={SHARED_TEXT.savedPhoto} />{/if}
            </div>
          {:else if kind === 'image' && !deleted}
            {#if message?.media_id}
              <button class="photo" onclick={() => message?.media_id && onShowPhoto(message)} aria-label={saved ? 'Ouvrir la photo, déjà enregistrée' : 'Ouvrir la photo'}>
                <img src="/media/{message.media_id}/thumb" alt="" loading="lazy" />
                {#if saved}<SavedBadge label={SHARED_TEXT.savedPhoto} />{/if}
              </button>
            {:else if localUrl}
              <img class="photo-local" src={localUrl} alt="" />
            {/if}
          {/if}
          {#if kind === 'video' && !deleted}
            {#snippet videoFace(src: string | null, sending: boolean)}
              {#if src}<img src={src} alt="" loading="lazy" />{/if}
              {#if sending && videoPercent !== null}
                <svg class="video-progress" viewBox="0 0 36 36" aria-hidden="true" data-testid="video-progress" data-percent={videoPercent}>
                  <circle cx="18" cy="18" r="15" pathLength="100" class="track" />
                  <circle cx="18" cy="18" r="15" pathLength="100" class="done" stroke-dasharray="{videoPercent} 100" />
                </svg>
              {:else if sending}
                <span class="video-spinner" aria-hidden="true"></span>
              {:else}
                <span class="video-play" aria-hidden="true"><svg viewBox="0 0 24 24" width="22" height="22"><path fill="currentColor" d="M8 5v14l11-7z"/></svg></span>
              {/if}
              {#if sending && videoPercent !== null}
                <span class="video-duration" aria-hidden="true">{uploadPercentLabel(videoPercent)}</span>
              {:else if videoMs !== null}
                <span class="video-duration" aria-hidden="true">{formatVideoDuration(videoMs)}</span>
              {/if}
            {/snippet}
            {#if message?.media_id}
              <button class="photo video" style:width="{videoSize.width}px" style:height="{videoSize.height}px"
                onclick={() => message?.media_id && onShowPhoto(message)} aria-label={videoLabel} data-testid="video-bubble">
                {@render videoFace(message.video?.poster ? `/media/${message.media_id}/thumb` : null, false)}
              </button>
            {:else if item}
              <div class="photo video" style:width="{videoSize.width}px" style:height="{videoSize.height}px" role="img"
                aria-label={videoPercent !== null ? `${VIDEO_TEXT.word}, ${VIDEO_TEXT.uploading} ${uploadPercentLabel(videoPercent)}` : videoMs !== null ? `${VIDEO_TEXT.word}, ${formatVideoDuration(videoMs)}` : VIDEO_TEXT.word} data-testid="video-bubble">
                {@render videoFace(localPoster, item.status === 'pending')}
              </div>
            {/if}
          {/if}
          {#if kind === 'voice' && !deleted}
            <VoiceMessage mediaId={message?.media_id ?? null} voice={message?.voice ?? null}
              durationMs={message?.voice?.duration_ms ?? item?.duration_ms ?? 0} translatedTranscript={privateText} onError={onVoiceError} />
          {/if}
          {#if kind === 'file' && !deleted && file}
            <FileCard mediaId={message?.media_id ?? null} {file} onDownload={() => message?.media_id && session.savedMedia.mark(message.media_id)} />
          {/if}
          {#if kind === 'poll' && !deleted && message?.poll}
            <PollCard {message} poll={message.poll} {session} mine={row.mine} />
          {/if}
          {#if bijouCard && message}
            <BijouCard {message} card={bijouCard} {session} mine={row.mine} />
          {/if}
          {#if deleted}
            <p class="deleted">Message supprimé</p>
          {:else if body && !(kind === 'poll' && message?.poll) && !bijouCard}
            <MarkdownView text={kind !== 'voice' && privateText !== null ? privateText : body} {names} />
          {/if}
          {#if linkPreview}
            <LinkPreviewCard preview={linkPreview} />
          {/if}
          {#if privateTranslation}
            <div class="translation" data-testid="private-translation">
              {privateTranslation.label} · <button class="original-toggle" onclick={() => (privateOriginalShown = !privateOriginalShown)}>{privateOriginalShown ? TRANSLATION_TEXT.showTranslation : TRANSLATION_TEXT.showOriginal}</button>
            </div>
          {:else if translation}
            <div class="translation">
              {translation.label}{#if translation.original !== null} · <button class="original-toggle" onclick={() => (originalShown = !originalShown)} aria-expanded={originalShown}>{originalShown ? 'Masquer l’original' : 'Voir l’original'}</button>{/if}
            </div>
            {#if originalShown && translation.original !== null}
              <p class="original">{translation.original}</p>
            {/if}
          {/if}
          {#if translatingNow}
            <div class="translation" role="status">{TRANSLATION_TEXT.pending}</div>
          {/if}
          <span class="meta">
            {#if message?.via_agent && author && !deleted}✨ {viaAgentLabel(authorName?.text ?? author.display_name, row.mine)} · {/if}{#if message?.remind_at && !deleted}{remindLabel(new Date(message.remind_at), new Date())} · {/if}{#if message?.edited_at && !deleted}modifié · {/if}{formatTime(created)}
            {#if item?.status === 'pending'}<span aria-label="En cours d’envoi"> 🕓</span>{/if}
            {#if receipt}<span class="receipt"> {receipt}</span>{/if}
          </span>
        </div>
        {#if message && !deleted}
          <div class="actions" role="toolbar" aria-label="Actions sur le message">
            {#each quick as emoji (emoji)}
              <button onclick={() => session.toggleReaction(message.id, emoji)} title="Réagir {emoji}">{emoji}</button>
            {/each}
            <button class="reply" onclick={() => onReply(message)} title="Répondre">↩︎</button>
            <button class="more" onclick={moreButton} title="Plus d’actions" aria-label="Plus d’actions" aria-haspopup="menu">⋯</button>
          </div>
        {/if}
      </div>
      {#if item?.status === 'failed'}
        <span class="failure">Échec de l’envoi · <button onclick={() => session.retry(item.client_id)}>Réessayer</button> · <button onclick={() => session.discard(item.client_id)}>Supprimer</button></span>
      {/if}
      {#if chips.length}
        <!-- svelte-ignore a11y_no_static_element_interactions (« Réactions » is also in the message's menu) -->
        <div class="chips" oncontextmenu={chipsContextMenu} onpointerdown={chipDown} onpointermove={chipMove}
          onpointerup={chipEnd} onpointercancel={chipEnd} onpointerleave={chipEnd} onclickcapture={swallowChipClick}>
          {#each chips as chip (chip.emoji)}
            <button class="chip" class:me={chip.includesMe} aria-pressed={chip.includesMe}
              title="{who(chip.userIds)} · appui long ou clic droit : qui a réagi" onclick={() => chipClick(chip)}>
              {chip.emoji}{#if chip.count > 1}<span class="count">{chip.count}</span>{/if}
            </button>
          {/each}
        </div>
      {/if}
    </div>
  </div>
{/if}

<style>
  .system { text-align: center; color: var(--meta); font-size: 0.85em; margin: 8px 40px; }
  .row { display: flex; gap: 6px; align-items: flex-end; padding: 1px 16px; }
  .row.run-start { margin-top: 8px; }
  .row.mine { justify-content: flex-end; }
  .avatar-slot { width: 28px; flex: none; margin-bottom: 2px; }
  .column { display: flex; flex-direction: column; max-width: min(75%, 640px); min-width: 0; }
  .mine .column { align-items: flex-end; }
  /* Nickname, `@real name` and title (#261) wrap: a name is never cut. */
  .author { font-size: 0.82em; font-weight: 600; margin: 0 12px 2px; color: var(--light); overflow-wrap: anywhere; }
  .real-name { margin-left: 5px; font-weight: 400; color: var(--meta); }
  @media (prefers-color-scheme: dark) { .author { color: var(--dark); } }
  .bot-tag { margin-left: 6px; padding: 0 6px; border-radius: 8px; font-size: 0.85em; color: var(--brand-secondary); background: color-mix(in srgb, var(--brand-secondary) 18%, transparent); }
  /* The toolbar floats over the bubble's top edge, so showing it never changes the layout. */
  .bubble-line { position: relative; display: flex; }
  .bubble { position: relative; padding: 7px 12px 5px; border-radius: var(--radius-bubble); background: var(--bubble-in); min-width: 0; display: grid; gap: 4px; }
  /* With a link card, the bubble is as wide as the card (360px + its -4px margins): the text wraps to it. */
  .bubble.with-card { max-width: 376px; }
  .mine .bubble { background: var(--bubble-out); color: #fff; }
  /* The surface of a link or file card, as on the iPhone: raised on others' bubbles, darker on mine. */
  .bubble { --card-surface: var(--card-on-in); }
  .mine .bubble { --card-surface: rgb(0 0 0 / 0.16); }
  .bubble.failed { opacity: 0.6; }
  /* A Bijou's card is its own raised surface, mine as others'. */
  .bubble.bijou, .mine .bubble.bijou { padding: 0 0 5px; overflow: hidden; background: var(--card-on-in); color: var(--text); border: 1px solid var(--border); --card-surface: var(--card-on-in); }
  .bubble.bijou .meta { padding: 0 12px; }
  .mine .bubble.bijou .meta { color: var(--meta); }
  /* The author's own style (#11): absolute colours, the same in light and dark mode. */
  .bubble.styled, .mine .bubble.styled { background: var(--styled-bg); color: var(--styled-fg); --card-surface: color-mix(in srgb, var(--styled-fg) 12%, transparent); }
  .bubble.styled .meta, .bubble.styled .deleted { color: color-mix(in srgb, var(--styled-fg) 75%, transparent); }
  .bubble-line { -webkit-touch-callout: none; }
  .meta { justify-self: end; font-size: 0.72em; color: var(--meta); white-space: nowrap; }
  .mine .meta { color: rgb(255 255 255 / 0.8); }
  .translation { font-size: 0.72em; color: var(--meta); overflow-wrap: anywhere; }
  .mine .translation { color: rgb(255 255 255 / 0.8); }
  .bubble.styled .translation, .bubble.styled .original { color: color-mix(in srgb, var(--styled-fg) 75%, transparent); }
  .original-toggle { border: 0; padding: 0; background: none; color: inherit; font: inherit; text-decoration: underline; cursor: pointer; }
  .original { margin: 0; font-size: 0.9em; color: var(--meta); white-space: pre-wrap; overflow-wrap: anywhere; }
  .mine .original { color: rgb(255 255 255 / 0.75); }
  .deleted { margin: 0; font-style: italic; color: var(--meta); }
  .mine .deleted { color: rgb(255 255 255 / 0.85); }
  .quote { text-align: left; border: 0; border-left: 3px solid var(--brand-secondary); background: rgb(127 127 127 / 0.15); border-radius: 8px; padding: 4px 8px; display: grid; color: inherit; max-width: 100%; }
  .quote-author { font-weight: 600; font-size: 0.85em; }
  .quote-text { font-size: 0.85em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .photo { position: relative; border: 0; padding: 0; background: none; border-radius: 12px; overflow: hidden; display: block; }
  .photo img, .photo-local { display: block; max-width: 240px; max-height: 320px; border-radius: 12px; object-fit: cover; }
  /* A video: its poster at its proportions (16:9 when unknown), on dark grey without one; ▶︎ in the middle, the length
     bottom left. */
  .photo.video { background: #2b2b2b; cursor: pointer; }
  div.photo.video { cursor: default; }
  .photo.video img { width: 100%; height: 100%; max-width: none; max-height: none; object-fit: cover; border-radius: 0; }
  .video-play { position: absolute; inset: 0; margin: auto; width: 48px; height: 48px; border-radius: 50%; background: rgb(0 0 0 / 0.5); color: #fff; display: grid; place-items: center; }
  .video-play svg { margin-left: 3px; }
  .video-duration { position: absolute; left: 6px; bottom: 6px; padding: 1px 6px; border-radius: 8px; background: rgb(0 0 0 / 0.6); color: #fff; font-size: 12px; font-variant-numeric: tabular-nums; pointer-events: none; }
  .video-spinner { position: absolute; inset: 0; margin: auto; width: 28px; height: 28px; border-radius: 50%; border: 3px solid rgb(255 255 255 / 0.35); border-top-color: #fff; animation: video-spin 0.9s linear infinite; }
  @keyframes video-spin { to { transform: rotate(360deg); } }
  /* The upload under way (#355): a ring filling clockwise from the top. */
  .video-progress { position: absolute; inset: 0; margin: auto; width: 36px; height: 36px; transform: rotate(-90deg); pointer-events: none; }
  .video-progress circle { fill: none; stroke-width: 3.5; }
  .video-progress .track { stroke: rgb(255 255 255 / 0.35); }
  .video-progress .done { stroke: #fff; stroke-linecap: round; transition: stroke-dasharray 0.2s linear; }
  .gif { position: relative; border-radius: 12px; overflow: hidden; background: var(--hover); }
  .gif .photo, .gif .photo img, .gif > img, .gif :global(canvas) { display: block; width: 100%; height: 100%; border-radius: 0; object-fit: cover; max-width: none; max-height: none; }
  .gif-pending { width: 100%; height: 100%; }
  .gif-pending img { display: block; width: 100%; height: 100%; object-fit: cover; }
  .gif-badge { position: absolute; left: 6px; bottom: 6px; padding: 1px 5px; border-radius: 4px; background: rgb(0 0 0 / 0.55); color: #fff; font-size: 11px; font-weight: 700; pointer-events: none; }
  .actions { display: none; position: absolute; top: -20px; left: 8px; z-index: 2; gap: 2px; padding: 2px; border-radius: 16px; background: var(--bg); border: 1px solid var(--border); box-shadow: var(--shadow); }
  .mine .actions { left: auto; right: 8px; }
  .row:hover .actions, .row:focus-within .actions { display: flex; }
  .actions button { border: 0; background: none; border-radius: 12px; padding: 2px 4px; font-size: 1.05em; }
  .actions button:hover { background: var(--hover); }
  .actions .more { font-weight: 700; color: var(--meta); }
  .failure { font-size: 0.8em; color: var(--failure); margin-top: 2px; }
  .failure button { border: 0; background: none; padding: 0; color: var(--accent); text-decoration: underline; font-size: 1em; }
  .chips { display: flex; flex-wrap: wrap; gap: 4px; margin-top: 2px; -webkit-touch-callout: none; user-select: none; }
  .chip { border: 1px solid var(--border); background: var(--bg); border-radius: 12px; padding: 0 6px; font-size: 0.85em; display: inline-flex; gap: 3px; align-items: center; }
  .chip.me { border-color: var(--brand); background: color-mix(in srgb, var(--brand) 12%, var(--bg)); }
  .count { font-size: 0.85em; color: var(--meta); }
</style>
