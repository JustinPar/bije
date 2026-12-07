<script lang="ts">
  import { tick } from 'svelte'
  import {
    completeMention, mentionMenu as mentionGroups, mentionQuery, mentionRowId, mentionRows, type MentionRow,
  } from '../lib/logic/mentions'
  import { fileDetails, fileProblem } from '../lib/logic/file'
  import { isImageFile } from './image'
  import { readVideo, type VideoInfo as StagedVideo } from './video'
  import { formatVideoDuration, sendableVideo, VIDEO_TEXT, videoProblem } from '../lib/logic/video'
  import { formatDuration } from '../lib/logic/voice'
  import { Recorder, browserEnv, canRecordVoice, type RecorderPhase } from '../lib/voice/recorder'
  import { voicePlayback } from './voicePlayback.svelte'
  import SuggestionMenu from './SuggestionMenu.svelte'
  import {
    completeEmoji, countEmojiChoice, emojiQuery, emojiSuggestions, emojiUsage, emojisLoaded, loadEmojis, type EmojiSuggestion,
  } from '../lib/logic/emoji'
  import type { SlashCommand } from '../lib/api/types'
  import { commandMenu, commandQuery, completeCommand, isHiddenReminder, isShortcut, parseCommand, type Shortcut } from '../lib/logic/slashCommands'
  import {
    handleMenuKey, initialMenuState, isMenuOpen, menuKey, select, selectedIndex, textChanged, triggerAnchor, type MenuState,
  } from '../lib/logic/suggestionMenu'

  let {
    names, botNames = [], nicknames = {}, reply, editing, onSend, onPhoto, onGif, onPoll, onBijou, onFile, onVideo, onFileError, onVoice, onVoiceError, onTyping, onCancelReply, onCancelEdit,
    suggestion = null, onDismissSuggestion = () => {}, onDraftEmpty = () => {},
    commands = [], onShortcut = () => {}, onReminder = () => {},
  }: {
    /** Names offered after « @ » (the other members, the AI personas included when they are in the group). */
    names: string[]
    /** The AI personas among `names`, listed right after « ia ». */
    botNames?: string[]
    /** Real name → nickname in this group (#261): searched too and shown first; the real name is written. */
    nicknames?: Record<string, string>
    reply: { author: string; text: string } | null
    onSend: (text: string) => void
    /** Resolves to whether the photo was queued: the caption is cleared only then. */
    onPhoto: (file: File, caption: string) => Promise<boolean>
    /** The « Sondage » item of the « + » menu (docs/superpowers/specs/2026-10-17-polls-design.md). */
    onPoll: () => void
    /** The « Bijou » item of the « + » menu (docs/superpowers/specs/2026-10-20-bijoux-design.md); absent: no item. */
    onBijou?: () => void
    /** The « GIF » item of the « + » menu (#13). */
    onGif: () => void
    /** A file sent as it is, with the text as its caption; resolves to whether it was queued, like `onPhoto`. */
    onFile: (file: File, caption: string) => Promise<boolean>
    /** A video (MP4 or MOV) sent as it is, with what the browser read of it; resolves to whether it was queued. */
    onVideo: (file: File, video: StagedVideo, caption: string) => Promise<boolean>
    /** A file or a video refused before it waits (too large, too long, empty, not an MP4 or a MOV): the message to show. */
    onFileError: (message: string) => void
    /** A finished voice take (#14), at least a second long. */
    onVoice: (audio: Blob, durationMs: number) => void
    /** The microphone could not be used: the message to show. */
    onVoiceError: (message: string) => void
    onTyping: () => void
    onCancelReply: () => void
    /** « Modifier le message »: the composer holds the message's text; Entrée saves it. */
    editing: { text: string; preview: string; allowsEmpty: boolean } | null
    onCancelEdit: () => void
    /** A local reply suggestion (#217), shown in grey in the empty field; Tab takes it. */
    suggestion?: string | null
    /** The suggestion is dropped: Échap, or the field is typed in (also while it is still being asked for). */
    onDismissSuggestion?: () => void
    /** Whether the field is empty (no photo or file waiting either), at once and on each change: the suggestion
     *  waits for an empty draft. */
    onDraftEmpty?: (empty: boolean) => void
    /** The « / » commands (#267), `GET /commands`; empty: « / » opens no menu. */
    commands?: SlashCommand[]
    /** « /sondage … » or « /bijou … » sent: nothing goes, the app opens the screen with the rest of the text. */
    onShortcut?: (name: Shortcut, arg: string, text: string) => void
    /** « /rappel … » or « /rappelperso … » (#285): sent to the server apart, the text as typed. */
    onReminder?: (text: string) => void
  } = $props()

  let text = $state('')
  let field = $state<HTMLTextAreaElement>()
  let photoPicker = $state<HTMLInputElement>()
  let filePicker = $state<HTMLInputElement>()
  /** A photo, a video or a file chosen, pasted or dropped, waiting for « Envoyer » (the text is its caption). One at a time.
   *  A video is read first (`reading`): « Envoyer » waits; `url` shows its poster. */
  let pending = $state.raw<
    | { kind: 'photo'; file: File; url: string }
    | { kind: 'video'; file: File; url: string | null; video: StagedVideo; reading: boolean }
    | { kind: 'file'; file: File }
    | null
  >(null)
  let sendingPending = false
  /** The « + » menu: « Photo ou vidéo… », « GIF », « Fichier… », … */
  let attachOpen = $state(false)
  let attachButton = $state<HTMLButtonElement>()
  let attachMenu = $state<HTMLElement>()

  const NO_RECORDING = 'Ton navigateur ne sait pas enregistrer de vocal. Chrome, Edge et Safari le savent.'
  const MIC_BLOCKED = 'Le micro est bloqué pour Bije. Autorise-le dans les réglages du site (icône à gauche de l’adresse), puis réessaie.'
  const canRecord = canRecordVoice()
  const recorder = new Recorder(browserEnv())
  let phase = $state<RecorderPhase>('idle')
  let elapsed = $state(0)
  let listening = $state(false)
  /** The microphone was asked for and the answer is not in yet. */
  let starting = $state(false)
  /** The review take claims the one playback slot under this id, so it never overlaps a bubble. */
  const TAKE_ID = 'composer-take'
  let takeAudio: HTMLAudioElement | null = null
  recorder.onChange = () => {
    phase = recorder.phase
    voicePlayback.take = recorder.phase
    elapsed = recorder.elapsed()
  }
  // The running time, while recording.
  $effect(() => {
    if (phase !== 'recording') return
    const id = setInterval(() => (elapsed = recorder.elapsed()), 200)
    return () => clearInterval(id)
  })
  // Leaving the component or hiding the page releases the microphone.
  $effect(() => {
    const hide = () => discardVoice()
    window.addEventListener('pagehide', hide)
    return () => {
      window.removeEventListener('pagehide', hide)
      discardVoice()
    }
  })

  const mentionMenuId = $props.id()
  /** The « / » list (#267, #319): a « / » word at the caret, no whitespace yet; not in an edit. It wins over the others. */
  const commandRows = $derived(editing ? [] : commandMenu(text, commands))
  const commandIds = $derived(commandRows.map((c) => c.name))
  const commandAnchor = $derived(commandRows.length ? (commandQuery(text)?.anchor ?? null) : null)
  let commandMenuState = $state.raw<MenuState>(initialMenuState)
  const commandsOpen = $derived(isMenuOpen(commandMenuState, commandAnchor, commandRows.length))
  const commandSelected = $derived(selectedIndex(commandMenuState, commandIds))
  const commandMenuId = `${mentionMenuId}-command`
  $effect.pre(() => {
    commandMenuState = textChanged(commandMenuState, commandAnchor)
  })

  const query = $derived(mentionQuery(text))
  const groups = $derived(query === null ? { rows: [], folded: [] } : mentionGroups(query, names, botNames, nicknames))
  // The « IA (n) » row, unfolded by a click or Tab/Entrée on it; folded again for each new mention.
  let aiUnfolded = $state(false)
  $effect(() => { if (query === null || query !== '') aiUnfolded = false })
  const suggestions = $derived(mentionRows(groups, aiUnfolded))
  const suggestionIds = $derived(suggestions.map(mentionRowId))
  /** The « @ » list's keyboard (#159): the selected row, and an « @ » Échap closed. */
  const mentionAnchor = $derived(triggerAnchor(text, query))
  let mentionMenu = $state.raw<MenuState>(initialMenuState)
  const mentionsOpen = $derived(!commandsOpen && isMenuOpen(mentionMenu, mentionAnchor, suggestions.length))
  const mentionSelected = $derived(selectedIndex(mentionMenu, suggestionIds))
  // A closed « @ » opens again once it is gone and another one is typed.
  $effect.pre(() => {
    mentionMenu = textChanged(mentionMenu, mentionAnchor)
  })

  /** The « :nom » list (#160): in every conversation and in an edit. The « @ » list wins if both could open. */
  const emojiText = $derived(emojiQuery(text))
  /** The list is fetched on the first « : » typed, to keep the first page load light. */
  let emojisReady = $state(emojisLoaded())
  let usage = $state.raw(emojiUsage())
  const emojiRows = $derived(emojiText === null || !emojisReady ? [] : emojiSuggestions(emojiText, usage))
  const emojiIds = $derived(emojiRows.map((row) => row.emoji))
  const emojiAnchor = $derived(triggerAnchor(text, emojiText))
  let emojiMenu = $state.raw<MenuState>(initialMenuState)
  const emojisOpen = $derived(!commandsOpen && !mentionsOpen && isMenuOpen(emojiMenu, emojiAnchor, emojiRows.length))
  const emojiSelected = $derived(selectedIndex(emojiMenu, emojiIds))
  const emojiMenuId = `${mentionMenuId}-emoji`
  $effect.pre(() => {
    emojiMenu = textChanged(emojiMenu, emojiAnchor)
  })
  $effect(() => {
    if (emojiText !== null && !emojisReady) void loadEmojis().then(() => (emojisReady = true))
  })

  export function focus() {
    field?.focus()
  }

  // Entering the edit mode puts the message's text in the field; leaving it empties the field.
  let wasEditing = false
  $effect.pre(() => {
    const now = editing
    if (now && !wasEditing) {
      text = now.text
      queueMicrotask(() => {
        field?.focus()
        field?.setSelectionRange(text.length, text.length)
      })
    } else if (!now && wasEditing) text = ''
    wasEditing = !!now
  })

  /** No suggestion either while a photo or file waits above the field: Tab would make it the caption. */
  const draftIsEmpty = $derived(text === '' && !pending)
  /** The suggestion in grey: only in an empty field, never in an edit. */
  const shownSuggestion = $derived(draftIsEmpty && !editing ? suggestion : null)
  $effect(() => onDraftEmpty(draftIsEmpty))

  const canSend = $derived(editing ? editing.allowsEmpty || !!text.trim() : pending ? !(pending.kind === 'video' && pending.reading) : !!text.trim())

  /** The microphone stands where « Envoyer » is while there is nothing to send. */
  const showsMicrophone = $derived(!editing && !pending && !text.trim())

  async function startVoice() {
    if (starting) return
    starting = true
    voicePlayback.stop()
    try {
      await recorder.start()
    } catch (e) {
      onVoiceError(e instanceof DOMException && e.name === 'NotAllowedError' ? MIC_BLOCKED : 'Impossible de lancer l’enregistrement.')
    } finally {
      starting = false
    }
  }

  function stopListening() {
    takeAudio?.pause()
    if (takeAudio) URL.revokeObjectURL(takeAudio.src)
    takeAudio = null
    listening = false
    voicePlayback.release(TAKE_ID)
  }

  // A bubble started playing, or the conversation stopped everything: the take pauses.
  $effect(() => {
    if (voicePlayback.current !== TAKE_ID && listening) {
      takeAudio?.pause()
      listening = false
    }
  })

  /** « ▶︎ » once paused: the take from its start. */
  function listen() {
    if (listening) {
      takeAudio?.pause()
      listening = false
      voicePlayback.release(TAKE_ID)
      return
    }
    if (!takeAudio && recorder.take) {
      takeAudio = new Audio(URL.createObjectURL(recorder.take))
      takeAudio.onended = () => { listening = false; voicePlayback.release(TAKE_ID) }
    }
    voicePlayback.claim(TAKE_ID)
    void takeAudio?.play().then(() => (listening = true)).catch(() => (listening = false))
  }

  async function sendVoice() {
    stopListening()
    const take = await recorder.finish()
    if (take) onVoice(take.blob, take.durationMs)
  }

  /** « Supprimer », and the conversation view when it changes conversation. */
  export function discardVoice() {
    stopListening()
    recorder.discard()
  }

  function stage(file: File) {
    removePending()
    pending = { kind: 'photo', file, url: URL.createObjectURL(file) }
    field?.focus()
  }

  /** A file sent as it is: refused at once when too large or empty. Also a file dropped on the conversation. */
  export function stageFile(file: File) {
    if (editing) return
    const problem = fileProblem(file.size)
    if (problem) {
      onFileError(problem)
      return
    }
    removePending()
    pending = { kind: 'file', file }
    field?.focus()
  }

  /**
   * An MP4 or a MOV (docs/superpowers/specs/2026-11-12-video-messages-design.md): refused at once when too heavy, then
   * read by the browser (length, size, poster) while it waits; refused then when too long. A video the browser cannot
   * read waits all the same, without a poster: the server reads it. Also a video dropped on the conversation.
   */
  export async function stageVideo(file: File) {
    if (editing) return
    const problem = videoProblem(file.size, null)
    if (problem) {
      onFileError(problem)
      return
    }
    removePending()
    pending = { kind: 'video', file, url: null, video: { durationMs: null, width: 0, height: 0, poster: null }, reading: true }
    field?.focus()
    const video = await readVideo(file)
    // Removed or replaced meanwhile.
    if (pending?.kind !== 'video' || pending.file !== file) return
    const late = videoProblem(file.size, video.durationMs)
    if (late) {
      removePending()
      onFileError(late)
      return
    }
    pending = { kind: 'video', file, url: video.poster ? URL.createObjectURL(video.poster) : null, video, reading: false }
  }

  /** « Photo ou vidéo… », a paste: an MP4 or a MOV waits as a video, another video is refused, the rest is a photo. */
  function stageMedia(file: File) {
    const video = sendableVideo(file)
    if (video === 'video') void stageVideo(file)
    else if (video === 'other') onFileError(VIDEO_TEXT.notMp4)
    else stage(file)
  }

  function removePending() {
    revoke()
    pending = null
  }

  function revoke() {
    if (pending?.kind === 'photo') URL.revokeObjectURL(pending.url)
    if (pending?.kind === 'video' && pending.url) URL.revokeObjectURL(pending.url)
  }

  $effect(() => () => revoke())

  async function openAttach() {
    attachOpen = true
    await tick()
    attachMenu?.querySelector<HTMLElement>('[role="menuitem"]')?.focus()
  }

  function closeAttach(refocus = false) {
    attachOpen = false
    if (refocus) attachButton?.focus()
  }

  /** « Photo ou vidéo… » or « Fichier… »: the browser's file dialog. */
  function choose(input: HTMLInputElement | undefined) {
    closeAttach()
    input?.click()
  }

  // The open menu closes on Escape or on a click elsewhere.
  $effect(() => {
    if (!attachOpen) return
    const outside = (event: PointerEvent) => {
      const target = event.target as Node
      if (!attachMenu?.contains(target) && !attachButton?.contains(target)) closeAttach()
    }
    const escape = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return
      event.preventDefault()
      closeAttach(true)
    }
    window.addEventListener('pointerdown', outside)
    window.addEventListener('keydown', escape)
    return () => {
      window.removeEventListener('pointerdown', outside)
      window.removeEventListener('keydown', escape)
    }
  })

  /** The arrows walk the items; Tab leaves the menu. */
  function attachKey(event: KeyboardEvent) {
    if (event.key === 'Tab') {
      closeAttach()
      return
    }
    if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return
    event.preventDefault()
    const items = [...(attachMenu?.querySelectorAll<HTMLElement>('[role="menuitem"]') ?? [])]
    const index = items.indexOf(document.activeElement as HTMLElement)
    const next = event.key === 'ArrowDown' ? index + 1 : index - 1
    items[(next + items.length) % items.length]?.focus()
  }

  $effect(() => {
    // Grows with the text up to 8 lines, then scrolls.
    void text
    if (!field) return
    field.style.height = 'auto'
    field.style.height = `${Math.min(field.scrollHeight, 8 * 21 + 16)}px`
  })

  function send() {
    if (!canSend) return
    if (pending && !editing) {
      void sendPending()
      return
    }
    const command = editing ? null : parseCommand(text, commands)
    if (isShortcut(command)) onShortcut(command.name, command.arg, text)
    else if (isHiddenReminder(command)) onReminder(text)
    else onSend(text)
    if (!editing) text = ''
  }

  /**
   * A refused « / » command (#267) comes back to the field, the caret at its end; false when the field holds
   * something else (a draft, a photo or a file), which stays.
   */
  export function restore(draft: string): boolean {
    if (text.trim() !== '' || pending) return false
    text = draft
    void tick().then(() => {
      field?.focus()
      field?.setSelectionRange(draft.length, draft.length)
    })
    return true
  }

  function key(event: KeyboardEvent) {
    if (event.isComposing) return
    const menu = commandsOpen || mentionsOpen || emojisOpen ? menuKey(event) : null
    if (menu) {
      // The open list takes the key: Entrée does not send, Échap leaves the reply or the edit alone.
      event.preventDefault()
      event.stopPropagation()
      if (commandsOpen && commandAnchor !== null) {
        const result = handleMenuKey(commandMenuState, menu, commandIds, commandAnchor)
        commandMenuState = result.state
        if (result.complete !== null) pickCommand(commandRows[result.complete])
      } else if (mentionsOpen && mentionAnchor !== null) {
        const result = handleMenuKey(mentionMenu, menu, suggestionIds, mentionAnchor)
        mentionMenu = result.state
        if (result.complete !== null) pickRow(suggestions[result.complete])
      } else if (emojiAnchor !== null) {
        const result = handleMenuKey(emojiMenu, menu, emojiIds, emojiAnchor)
        emojiMenu = result.state
        if (result.complete !== null) pickEmoji(emojiRows[result.complete])
      }
      return
    }
    if (event.key === 'Enter' && !event.shiftKey) {
      event.preventDefault()
      send()
    } else if (event.key === 'Tab' && !event.shiftKey && !event.altKey && !event.ctrlKey && !event.metaKey && shownSuggestion) {
      // The grey suggestion becomes the draft (#217), the caret at its end; nothing is sent.
      event.preventDefault()
      text = shownSuggestion
      const end = text.length
      void tick().then(() => field?.setSelectionRange(end, end))
    } else if (event.key === 'Escape' && shownSuggestion) {
      onDismissSuggestion()
    } else if (event.key === 'Escape' && editing) {
      onCancelEdit()
    } else if (event.key === 'Escape' && reply) {
      onCancelReply()
    }
  }

  function typed() {
    if (!editing) onTyping()
    // Typed or pasted: the suggestion goes, even one still being asked for (#217).
    if (text !== '') onDismissSuggestion()
  }

  function pick(name: string) {
    text = completeMention(text, name)
    field?.focus()
  }

  /** A name is completed; the « IA (n) » row folds or unfolds the personas and stays selected. */
  function pickRow(row: MentionRow) {
    if (row.kind === 'name') {
      pick(row.name)
      return
    }
    aiUnfolded = !aiUnfolded
    const ids = mentionRows(groups, aiUnfolded).map(mentionRowId)
    mentionMenu = select(mentionMenu, ids, ids.indexOf('ia-fold'))
    field?.focus()
  }

  /** « /nom » and a space: the menu closes, the argument follows. */
  function pickCommand(command: SlashCommand) {
    text = completeCommand(text, command.name)
    field?.focus()
  }

  /** `:requête` becomes the emoji; the choice is counted on this device. */
  function pickEmoji(row: EmojiSuggestion) {
    text = completeEmoji(text, row.emoji)
    usage = countEmojiChoice(row.emoji)
    field?.focus()
  }

  function photoChosen() {
    if (!photoPicker) return
    const file = photoPicker.files?.[0]
    photoPicker.value = ''
    if (file) stageMedia(file)
  }

  function fileChosen() {
    if (!filePicker) return
    const file = filePicker.files?.[0]
    filePicker.value = ''
    if (file) stageFile(file)
  }

  /** Kept when it cannot be prepared or read (the error is shown): it can be removed or sent again. */
  async function sendPending() {
    if (!pending || sendingPending) return
    if (pending.kind === 'video' && pending.reading) return
    const staged = pending
    const { file } = staged
    const caption = text
    sendingPending = true
    try {
      const queued = staged.kind === 'file' ? onFile(file, caption) : staged.kind === 'video' ? onVideo(file, staged.video, caption) : onPhoto(file, caption)
      if (await queued) {
        if (pending?.file === file) removePending()
        if (text === caption) text = ''
      }
    } finally {
      sendingPending = false
    }
  }

  /**
   * The Mac's rule (ImagePaste): a file without text is staged, an image as the photo, an MP4 or a MOV as the video
   * and anything else as a file; with text, the text is pasted.
   */
  function paste(event: ClipboardEvent) {
    const items = event.clipboardData
    if (!items || editing) return
    const files = [...items.files]
    if (!files.length || items.getData('text/plain')) return
    event.preventDefault()
    const image = files.find(isImageFile)
    const video = files.find((file) => sendableVideo(file) === 'video')
    if (image) stage(image)
    else if (video) void stageVideo(video)
    else stageFile(files[0])
  }
</script>

<div class="composer">
  {#if editing}
    <div class="reply">
      <div class="reply-text"><span class="reply-author">Modifier le message</span><span class="reply-preview">{editing.preview}</span></div>
      <button class="cancel" onclick={onCancelEdit} aria-label="Annuler la modification">✕</button>
    </div>
  {:else if reply}
    <div class="reply">
      <div class="reply-text"><span class="reply-author">Réponse à {reply.author}</span><span class="reply-preview">{reply.text}</span></div>
      <button class="cancel" onclick={onCancelReply} aria-label="Annuler la réponse">✕</button>
    </div>
  {/if}
  {#if pending?.kind === 'photo' && !editing}
    <div class="pending" data-testid="pending-photo">
      <img src={pending.url} alt="Photo à envoyer" />
      <button class="remove" onclick={removePending} aria-label="Retirer la photo" title="Retirer la photo">✕</button>
    </div>
  {:else if pending?.kind === 'video' && !editing}
    <div class="pending video" class:reading={pending.reading} data-testid="pending-video" role="img"
      aria-label={pending.video.durationMs !== null ? `${VIDEO_TEXT.pending}, ${formatVideoDuration(pending.video.durationMs)}` : VIDEO_TEXT.pending}>
      {#if pending.url}<img src={pending.url} alt="" />{/if}
      {#if pending.reading}
        <span class="spinner" aria-hidden="true"></span>
      {:else}
        <span class="play" aria-hidden="true">▶︎</span>
      {/if}
      {#if pending.video.durationMs !== null}<span class="duration" aria-hidden="true">{formatVideoDuration(pending.video.durationMs)}</span>{/if}
      <button class="remove" onclick={removePending} aria-label={VIDEO_TEXT.remove} title={VIDEO_TEXT.remove}>✕</button>
    </div>
  {:else if pending?.kind === 'file' && !editing}
    <div class="pending-file" data-testid="pending-file">
      <svg class="doc" viewBox="0 0 24 24" width="28" height="28" aria-hidden="true"><path fill="currentColor" d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6zm2 16H8v-2h8v2zm0-4H8v-2h8v2zm-3-5V3.5L18.5 9H13z"/></svg>
      <div class="pending-text">
        <span class="pending-name" title={pending.file.name}>{pending.file.name}</span>
        <span class="pending-details">{fileDetails(pending.file.name, pending.file.size)}</span>
      </div>
      <button class="cancel" onclick={removePending} aria-label="Retirer le fichier" title="Retirer le fichier">✕</button>
    </div>
  {/if}
  {#if commandsOpen}
    <SuggestionMenu id={commandMenuId} items={commandRows} selected={commandSelected} label="Commandes" testid="command-menu" rowHeight={48}
      rowLabel={(c) => `/${c.name} ${c.usage}, ${c.description}`}
      onSelect={(index) => (commandMenuState = select(commandMenuState, commandIds, index))} onPick={pickCommand}>
      {#snippet row(c)}
        <span class="command">
          <span class="command-line"><span class="command-name">/{c.name}</span>{#if c.usage}<span class="command-usage">{c.usage}</span>{/if}</span>
          <span class="command-description">{c.description}</span>
        </span>
      {/snippet}
    </SuggestionMenu>
  {:else if mentionsOpen}
    <SuggestionMenu id={mentionMenuId} items={suggestions} selected={mentionSelected} label="Mentions" testid="mention-menu"
      rowLabel={(row) => row.kind === 'fold' ? `IA (${row.count}), ${row.unfolded ? 'dépliées' : 'repliées'}` : `Mentionner ${nicknames[row.name] ? `${nicknames[row.name]} @${row.name}` : row.name}`}
      onSelect={(index) => (mentionMenu = select(mentionMenu, suggestionIds, index))} onPick={pickRow}>
      {#snippet row(row)}
        {#if row.kind === 'fold'}
          <span class="fold">✨ IA ({row.count}) {row.unfolded ? '▾' : '▸'}</span>
        {:else}
          {@const nickname = nicknames[row.name]}
          {#if nickname}
            <span class="nicknamed"><span>{nickname}</span><span class="real">@{row.name}</span></span>
          {:else}
            <span class:ai={row.ai}>@{row.name}</span>
          {/if}
        {/if}
      {/snippet}
    </SuggestionMenu>
  {:else if emojisOpen}
    <SuggestionMenu id={emojiMenuId} items={emojiRows} selected={emojiSelected} label="Émojis" testid="emoji-menu"
      rowLabel={(row) => `${row.emoji} :${row.code}:`}
      onSelect={(index) => (emojiMenu = select(emojiMenu, emojiIds, index))} onPick={pickEmoji}>
      {#snippet row(row)}<span class="emoji-glyph">{row.emoji}</span><span class="emoji-code">:{row.code}:</span>{/snippet}
    </SuggestionMenu>
  {/if}
  {#if phase !== 'idle'}
    <div class="bar recording" data-testid="voice-recording">
      <button class="icon danger" onclick={discardVoice} aria-label="Supprimer" title="Supprimer le vocal">
        <svg viewBox="0 0 24 24" width="22" height="22"><path fill="currentColor" d="M9 3h6l1 2h4v2H4V5h4l1-2zm-3 6h12l-1 12H7L6 9z"/></svg>
      </button>
      <span class="dot" class:live={phase === 'recording'} aria-hidden="true"></span>
      <span class="elapsed" data-testid="voice-elapsed">{formatDuration(elapsed)}</span>
      <span class="spacer"></span>
      {#if phase === 'recording'}
        <button class="icon" onclick={() => recorder.pause()} aria-label="Pause" title="Pause">⏸</button>
      {:else}
        <button class="icon" onclick={listen} aria-label={listening ? 'Pause' : 'Écouter'} title={listening ? 'Pause' : 'Écouter'}>{listening ? '⏸' : '▶︎'}</button>
      {/if}
      <button class="send" onclick={sendVoice} aria-label="Envoyer le vocal" title="Envoyer le vocal">
        <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 4l7 7-1.4 1.4L13 7.8V20h-2V7.8l-4.6 4.6L5 11z"/></svg>
      </button>
    </div>
  {:else}
    <div class="bar">
      <div class="attach">
        <button class="icon" bind:this={attachButton} onclick={() => (attachOpen ? closeAttach() : openAttach())} disabled={!!editing}
          title="Joindre une photo, une vidéo ou un fichier" aria-label="Joindre une photo, une vidéo ou un fichier" aria-haspopup="menu" aria-expanded={attachOpen}>
          <svg viewBox="0 0 24 24" width="22" height="22"><path fill="currentColor" d="M11 4h2v7h7v2h-7v7h-2v-7H4v-2h7z"/></svg>
        </button>
        {#if attachOpen}
          <div class="attach-menu" role="menu" tabindex="-1" aria-label="Joindre" bind:this={attachMenu} onkeydown={attachKey}>
            <button role="menuitem" onclick={() => choose(photoPicker)}>
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zm0 2v8.6l4.3-4.3 3.2 3.2 4.5-4.5 4 4V7H4zm4 3a2 2 0 1 0 0-4 2 2 0 0 0 0 4z"/></svg>
              Photo ou vidéo…
            </button>
            <button role="menuitem" onclick={() => { closeAttach(); onGif() }}>
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M4 5h16a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2zm3.5 4A1.5 1.5 0 0 0 6 10.5v3A1.5 1.5 0 0 0 7.5 15h1A1.5 1.5 0 0 0 10 13.5V12H8.5v1.5h-1v-3H10V9H7.5zm3.5 0v6h1.5V9H11zm3 0v6h1.5v-2H17v-1.5h-1.5V10.5H18V9h-4z"/></svg>
              GIF
            </button>
            <button role="menuitem" onclick={() => choose(filePicker)}>
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6zm2 16H8v-2h8v2zm0-4H8v-2h8v2zm-3-5V3.5L18.5 9H13z"/></svg>
              Fichier…
            </button>
            <button role="menuitem" onclick={() => { closeAttach(); onPoll() }}>
              <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M4 20V10h3v10H4zm6.5 0V4h3v16h-3zM17 20v-7h3v7h-3z"/></svg>
              Sondage
            </button>
            {#if onBijou}
              <button role="menuitem" onclick={() => { closeAttach(); onBijou() }} data-testid="attach-bijou">
                <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M7 2a1 1 0 0 1 1 1v1h8V3a1 1 0 1 1 2 0v1h1a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V7a3 3 0 0 1 3-3h1V3a1 1 0 0 1 1-1zm13 8H4v9a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-9z"/></svg>
                Bijou
              </button>
            {/if}
          </div>
        {/if}
      </div>
      <input bind:this={photoPicker} type="file" accept="image/*,video/mp4,video/quicktime,.heic,.heif,.mov,.mp4,.m4v" hidden onchange={photoChosen} data-testid="photo-picker" />
      <input bind:this={filePicker} type="file" hidden onchange={fileChosen} data-testid="file-picker" />
      <textarea bind:this={field} bind:value={text} rows="1" placeholder={shownSuggestion || 'Message'} aria-label="Message" data-testid="composer"
        aria-controls={commandsOpen ? commandMenuId : mentionsOpen ? mentionMenuId : emojisOpen ? emojiMenuId : undefined}
        aria-activedescendant={commandsOpen ? `${commandMenuId}-${commandSelected}` : mentionsOpen ? `${mentionMenuId}-${mentionSelected}` : emojisOpen ? `${emojiMenuId}-${emojiSelected}` : undefined}
        onkeydown={key} oninput={typed} onpaste={paste}></textarea>
      {#if showsMicrophone}
        {#if canRecord}
          <button class="send mic" onclick={startVoice} disabled={starting} aria-label="Enregistrer un vocal" title="Enregistrer un vocal">
            <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 15a3 3 0 0 0 3-3V6a3 3 0 0 0-6 0v6a3 3 0 0 0 3 3zm5-3a5 5 0 0 1-10 0H5a7 7 0 0 0 6 6.9V21h2v-2.1a7 7 0 0 0 6-6.9h-2z"/></svg>
          </button>
        {:else}
          <span class="send mic unsupported" role="img" aria-label={NO_RECORDING} title={NO_RECORDING}>
            <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 15a3 3 0 0 0 3-3V6a3 3 0 0 0-6 0v6a3 3 0 0 0 3 3zm5-3a5 5 0 0 1-10 0H5a7 7 0 0 0 6 6.9V21h2v-2.1a7 7 0 0 0 6-6.9h-2z"/></svg>
          </span>
        {/if}
      {:else}
        <button class="send" onclick={send} disabled={!canSend} aria-label={editing ? 'Enregistrer' : 'Envoyer'} title={editing ? 'Enregistrer (Entrée)' : 'Envoyer (Entrée)'}>
          {#if editing}
            <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M9 16.2 4.8 12l-1.4 1.4L9 19 21 7l-1.4-1.4z"/></svg>
          {:else}
            <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M12 4l7 7-1.4 1.4L13 7.8V20h-2V7.8l-4.6 4.6L5 11z"/></svg>
          {/if}
        </button>
      {/if}
    </div>
  {/if}
</div>

<style>
  .composer { border-top: 1px solid var(--border); padding: 8px 12px 10px; position: relative; background: var(--bg); }
  .recording { align-items: center; min-height: 40px; }
  .dot { width: 10px; height: 10px; border-radius: 50%; background: var(--meta); flex: none; }
  .dot.live { background: #e0245e; animation: blink 1s infinite; }
  @keyframes blink { 50% { opacity: 0.3; } }
  .elapsed { font-variant-numeric: tabular-nums; }
  .spacer { flex: 1; }
  .danger { color: var(--failure); }
  .mic.unsupported { background: var(--meta); opacity: 0.35; cursor: help; }
  .bar { display: flex; align-items: flex-end; gap: 8px; }
  textarea { flex: 1; resize: none; border: 1px solid var(--border); border-radius: 18px; padding: 8px 14px; line-height: 21px; background: var(--bubble-in); max-height: 184px; }
  /* The suggestion (#217) stands in the placeholder: one line, cut with « … ». */
  textarea::placeholder { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  textarea:focus { outline: 2px solid var(--brand); outline-offset: -1px; }
  .icon { border: 0; background: none; color: var(--accent); padding: 6px; border-radius: 8px; }
  .icon:hover { background: var(--hover); }
  .icon:disabled { opacity: 0.4; cursor: default; }
  .send { width: 36px; height: 36px; border-radius: 50%; border: 0; background: var(--brand); color: #fff; display: grid; place-items: center; flex: none; }
  .send:disabled { background: var(--meta); opacity: 0.5; cursor: default; }
  .reply { display: flex; align-items: center; gap: 8px; margin-bottom: 8px; padding: 6px 10px; border-left: 3px solid var(--brand-secondary); background: var(--bubble-in); border-radius: 8px; }
  .reply-text { flex: 1; min-width: 0; display: grid; }
  .reply-author { font-weight: 600; font-size: 0.85em; }
  .reply-preview { font-size: 0.85em; color: var(--meta); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .pending { position: relative; width: 96px; height: 96px; margin: 4px 0 8px 4px; }
  .pending img { width: 100%; height: 100%; object-fit: cover; border-radius: 12px; display: block; }
  .pending.video { background: #2b2b2b; border-radius: 12px; }
  .pending.video .play { position: absolute; inset: 0; margin: auto; width: 34px; height: 34px; border-radius: 50%; background: rgb(0 0 0 / 0.5); color: #fff; font-size: 14px; display: grid; place-items: center; }
  .pending.video .duration { position: absolute; left: 5px; bottom: 5px; padding: 0 5px; border-radius: 6px; background: rgb(0 0 0 / 0.6); color: #fff; font-size: 11px; font-variant-numeric: tabular-nums; }
  .pending.video .spinner { position: absolute; inset: 0; margin: auto; width: 24px; height: 24px; border-radius: 50%; border: 3px solid rgb(255 255 255 / 0.35); border-top-color: #fff; animation: spin 0.9s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  .remove { position: absolute; top: -8px; right: -8px; width: 26px; height: 26px; border-radius: 50%; border: 0; background: rgba(0, 0, 0, 0.65); color: #fff; font-size: 13px; display: grid; place-items: center; }
  .cancel { border: 0; background: none; color: var(--meta); }
  .pending-file { display: flex; align-items: center; gap: 10px; margin-bottom: 8px; padding: 8px 10px; background: var(--bubble-in); border-radius: 8px; }
  .pending-file .doc { flex: none; color: var(--accent); }
  .pending-text { flex: 1; min-width: 0; display: grid; }
  .pending-name { font-weight: 600; font-size: 0.9em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .pending-details { font-size: 0.8em; color: var(--meta); }
  .emoji-glyph { font-size: 1.35em; line-height: 1; width: 1.2em; text-align: center; flex: none; }
  .emoji-code { color: var(--meta); overflow: hidden; text-overflow: ellipsis; }
  .attach { position: relative; flex: none; }
  .attach-menu { position: absolute; bottom: calc(100% + 6px); left: 0; z-index: 5; min-width: 170px; padding: 4px; display: grid; background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow); }
  .attach-menu:focus { outline: none; }
  .attach-menu button { display: flex; align-items: center; gap: 10px; text-align: left; border: 0; background: none; padding: 8px 10px; border-radius: 6px; }
  .attach-menu button:hover, .attach-menu button:focus-visible { background: var(--hover); outline: none; }
  .attach-menu svg { color: var(--accent); flex: none; }
  .command { display: grid; gap: 1px; min-width: 0; }
  .command-line { display: flex; align-items: baseline; gap: 6px; min-width: 0; }
  .command-name { font-weight: 600; flex: none; }
  .command-usage, .command-description { color: var(--meta); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .command-description { font-size: 0.85em; }
  :global(.suggestions) .fold { color: var(--meta); }
  :global(.suggestions) .ai { padding-left: 12px; }
  .nicknamed { display: flex; flex-direction: column; min-width: 0; line-height: 1.2; }
  .nicknamed > span { overflow: hidden; text-overflow: ellipsis; }
  .nicknamed .real { color: var(--meta); font-size: 12px; }
</style>
