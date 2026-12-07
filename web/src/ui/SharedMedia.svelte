<script lang="ts">
  // « Médias, liens et fichiers » (docs/superpowers/specs/2026-10-20-media-links-files-design.md): a sub-page of the
  // conversation's infos. Three tabs, read from the server's whole history (the browser keeps only part of it), newest
  // first, the next page when the end of the list comes into view. « Sélectionner », then « Enregistrer » (one download
  // per item, a moment apart) or, for links, « Copier » (the addresses, one per line).
  import { untrack } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import type { Message, SharedTab, Uuid } from '../lib/api/types'
  import {
    byline, copiedText, linkHost, nextBefore, SAVE_INTERVAL_MS, savedText, selectionText, SHARED_PAGE_SIZE, SHARED_TABS, SHARED_TEXT, sharedLink,
  } from '../lib/logic/sharedMedia'
  import { fileDetails, shortFileName } from '../lib/logic/file'
  import { GIF_TEXT } from '../lib/logic/animated'
  import { formatVideoDuration, VIDEO_TEXT } from '../lib/logic/video'
  import { saveMessageFile, saveMessagePhoto } from './download'
  import PhotoViewer from './PhotoViewer.svelte'
  import SavedBadge from './SavedBadge.svelte'
  import { nearEnd } from './nearEnd'

  let { session, conversationId, backLabel, onBack }: { session: Session; conversationId: Uuid; backLabel: string; onBack: () => void } = $props()

  /** `next`: the `before` of the next page; `pages`: how many came back (the end is watched again after each). */
  interface TabState { messages: Message[]; next: number | undefined; pages: number; done: boolean; loading: boolean; error: boolean }
  const blank = (): TabState => ({ messages: [], next: undefined, pages: 0, done: false, loading: false, error: false })
  /** Each tab keeps what it loaded while the page is open. */
  const tabs = $state<Record<SharedTab, TabState>>({ media: blank(), links: blank(), files: blank() })
  let tab = $state<SharedTab>('media')
  const current = $derived(tabs[tab])
  const empty = $derived(SHARED_TABS.find((t) => t.tab === tab)!.empty)
  /** Deleted in the meantime (the browser saw it): left out like the server does. */
  const deleted = $derived(new Set((session.data.messages[conversationId] ?? []).filter((m) => m.deleted_at).map((m) => m.id)))
  const shown = $derived(current.messages.filter((m) => !deleted.has(m.id) && shows(tab, m)))
  const now = new Date()

  let viewing = $state<Message | null>(null)
  let selecting = $state(false)
  let selected = $state<Record<Uuid, true>>({})
  const count = $derived(shown.filter((m) => selected[m.id]).length)
  /** What the last « Enregistrer » or « Copier » did, in place of the count until the selection changes. */
  let notice = $state('')
  let busy = $state(false)

  function shows(which: SharedTab, message: Message): boolean {
    if (which === 'media') return message.media_id !== null
    if (which === 'links') return sharedLink(message) !== null
    return message.media_id !== null && !!message.file
  }

  // A tab loads its first page when it is first shown (and again after a failure, when it comes back).
  $effect(() => {
    const which = tab
    untrack(() => {
      if (!tabs[which].messages.length) void load(which)
    })
  })

  async function load(which: SharedTab) {
    const state = tabs[which]
    if (state.loading || state.done) return
    state.loading = true
    state.error = false
    try {
      const page = await session.shared(conversationId, which, state.next)
      const known = new Set(state.messages.map((m) => m.id))
      state.messages.push(...page.messages.filter((m) => !known.has(m.id)))
      const next = nextBefore(page, SHARED_PAGE_SIZE)
      state.next = next ?? undefined
      state.done = next === null
      state.pages += 1
    } catch {
      state.error = true
    } finally {
      state.loading = false
    }
  }

  function switchTab(next: SharedTab) {
    if (next === tab) return
    tab = next
    stopSelecting()
  }

  function startSelecting() {
    selected = {}
    notice = ''
    selecting = true
  }

  function stopSelecting() {
    selected = {}
    notice = ''
    selecting = false
  }

  function toggle(id: Uuid) {
    notice = ''
    if (selected[id]) delete selected[id]
    else selected[id] = true
  }

  /** One download per item, a moment apart: a browser drops the ones that start together. */
  async function saveSelected() {
    const which = tab
    if (which === 'links' || busy) return
    const chosen = shown.filter((m) => selected[m.id])
    if (!chosen.length) return
    busy = true
    notice = SHARED_TEXT.saving
    let done = 0
    for (const [index, message] of chosen.entries()) {
      if (index > 0) await new Promise((resolve) => setTimeout(resolve, SAVE_INTERVAL_MS))
      if (which === 'media' ? saveMessagePhoto(message, session.savedMedia) : saveMessageFile(message, session.savedMedia)) done++
    }
    selected = {}
    notice = savedText(which, done, chosen.length, chosen.filter((m) => m.kind === 'video').length)
    busy = false
  }

  async function copySelected() {
    const urls = shown.filter((m) => selected[m.id]).flatMap((m) => sharedLink(m) ?? [])
    if (!urls.length) return
    try {
      await navigator.clipboard.writeText(urls.join('\n'))
      selected = {}
      notice = copiedText(urls.length)
    } catch {
      notice = SHARED_TEXT.copyFailed
    }
  }

  function authorOf(message: Message): string {
    return message.author_id === session.me.id ? 'Toi' : session.data.users[message.author_id]?.display_name ?? 'Quelqu’un'
  }

  const bylineOf = (message: Message) => byline(authorOf(message), new Date(message.created_at), now)

  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape' || !selecting || viewing) return
    // Before the panel's own Escape: it leaves the selection only.
    event.stopPropagation()
    stopSelecting()
  }
</script>

<svelte:window onkeydowncapture={key} />

{#snippet check(on: boolean)}
  <span class="check" class:on aria-hidden="true">
    {#if on}<svg viewBox="0 0 24 24" width="13" height="13"><path d="m5 12.5 4.5 4.5L19 7.5" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" /></svg>{/if}
  </span>
{/snippet}

{#snippet linkRow(message: Message, url: string)}
  {@const card = message.link_preview?.url === url ? message.link_preview : null}
  <span class="icon">
    {#if card?.image_media_id}
      <img src="/media/{card.image_media_id}/thumb" alt="" loading="lazy" />
    {:else}
      <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="M10 14a4.5 4.5 0 0 0 6.4 0l3-3a4.5 4.5 0 0 0-6.4-6.4l-1 1M14 10a4.5 4.5 0 0 0-6.4 0l-3 3a4.5 4.5 0 0 0 6.4 6.4l1-1" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" /></svg>
    {/if}
  </span>
  <span class="text">
    <span class="title">{card?.title || linkHost(url)}</span>
    <span class="detail url">{url}</span>
    <span class="detail">{bylineOf(message)}</span>
  </span>
{/snippet}

{#snippet mediaFace(message: Message)}
  {#if message.kind === 'video'}
    {#if message.video?.poster}<img src="/media/{message.media_id}/thumb" alt="" loading="lazy" />{/if}
    <span class="video-badge" aria-hidden="true">▶︎{#if message.video} {formatVideoDuration(message.video.duration_ms)}{/if}</span>
  {:else}
    <img src="/media/{message.media_id}/thumb" alt="" loading="lazy" />
    {#if message.image?.animated}<span class="gif-badge" aria-hidden="true">{GIF_TEXT.badge}</span>{/if}
  {/if}
{/snippet}

{#snippet fileRow(message: Message)}
  {@const file = message.file!}
  <span class="icon">
    <svg viewBox="0 0 24 24" width="22" height="22" aria-hidden="true"><path fill="currentColor" d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6zm2 16H8v-2h8v2zm0-4H8v-2h8v2zm-3-5V3.5L18.5 9H13z"/></svg>
  </span>
  <span class="text">
    <span class="title">{shortFileName(file.name)}</span>
    <span class="detail">{fileDetails(file.name, file.size)}</span>
    <span class="detail">{bylineOf(message)}</span>
  </span>
  {#if session.savedMedia.has(message.media_id)}<SavedBadge label={SHARED_TEXT.savedFile} inline />{/if}
{/snippet}

<div class="shared" data-testid="shared-media">
  <div class="top">
    <button type="button" class="button-plain back" onclick={onBack}>‹ {backLabel}</button>
    {#if !selecting && shown.length > 0}
      <button type="button" class="button-plain" onclick={startSelecting} data-testid="shared-select">{SHARED_TEXT.select}</button>
    {/if}
  </div>
  <h3 class="page-title">{SHARED_TEXT.row}</h3>
  <div class="segmented" role="radiogroup" aria-label={SHARED_TEXT.row}>
    {#each SHARED_TABS as option (option.tab)}
      <button type="button" role="radio" aria-checked={tab === option.tab} class:on={tab === option.tab} onclick={() => switchTab(option.tab)}
        data-testid="shared-tab.{option.tab}">{option.title}</button>
    {/each}
  </div>

  {#if tab === 'media'}
    <ul class="grid">
      {#each shown as message (message.id)}
        {@const saved = session.savedMedia.has(message.media_id)}
        {@const on = !!selected[message.id]}
        {@const kindLabel = message.kind === 'video' ? `${VIDEO_TEXT.word}${message.video ? ` (${formatVideoDuration(message.video.duration_ms)})` : ''}` : message.image?.animated ? 'GIF' : 'Photo'}
        {@const label = `${kindLabel}, ${bylineOf(message)}${saved ? ', déjà enregistrée' : ''}`}
        <li>
          {#if selecting}
            <button type="button" class="tile" class:on role="checkbox" aria-checked={on} aria-label={label} onclick={() => toggle(message.id)} data-testid="shared-item">
              {@render mediaFace(message)}
              {#if saved}<SavedBadge label={SHARED_TEXT.savedPhoto} />{/if}
              {@render check(on)}
            </button>
          {:else}
            <button type="button" class="tile" class:video={message.kind === 'video'} aria-label={label} onclick={() => (viewing = message)} data-testid="shared-item">
              {@render mediaFace(message)}
              {#if saved}<SavedBadge label={SHARED_TEXT.savedPhoto} />{/if}
            </button>
          {/if}
        </li>
      {/each}
    </ul>
  {:else}
    <ul class="rows">
      {#each shown as message (message.id)}
        {@const on = !!selected[message.id]}
        {@const url = tab === 'links' ? sharedLink(message) : null}
        <li>
          {#if selecting}
            <button type="button" class="row" class:on role="checkbox" aria-checked={on} onclick={() => toggle(message.id)} data-testid="shared-item">
              {@render check(on)}
              {#if url}{@render linkRow(message, url)}{:else}{@render fileRow(message)}{/if}
            </button>
          {:else if url}
            <a class="row" href={url} target="_blank" rel="noopener noreferrer" data-testid="shared-item">{@render linkRow(message, url)}</a>
          {:else}
            <a class="row" href="/media/{message.media_id}" download={message.file?.name} title="Télécharger {message.file?.name}"
              onclick={() => message.media_id && session.savedMedia.mark(message.media_id)} data-testid="shared-item">{@render fileRow(message)}</a>
          {/if}
        </li>
      {/each}
    </ul>
  {/if}

  {#if current.done && !shown.length}
    <p class="state">{empty}</p>
  {:else if current.error}
    <p class="error-text state" role="alert">{SHARED_TEXT.error} <button type="button" class="button-plain" onclick={() => load(tab)}>{SHARED_TEXT.retry}</button></p>
  {:else if current.loading}
    <p class="state">Chargement…</p>
  {/if}
  {#if !current.done && !current.error}
    <div class="end" use:nearEnd={{ count: current.pages, onVisible: () => load(tab) }}></div>
  {/if}

  {#if selecting}
    <div class="select-bar" data-testid="shared-selection">
      <span class="count" role="status">{notice || selectionText(count)}</span>
      <button type="button" class="button-plain" onclick={stopSelecting}>{SHARED_TEXT.cancel}</button>
      {#if tab === 'links'}
        <button type="button" class="button-primary" onclick={copySelected} disabled={count === 0} data-testid="shared-copy">{SHARED_TEXT.copy}</button>
      {:else}
        <button type="button" class="button-primary" onclick={saveSelected} disabled={count === 0 || busy} data-testid="shared-save">{SHARED_TEXT.save}</button>
      {/if}
    </div>
  {/if}
</div>

{#if viewing?.media_id}
  {@const mediaId = viewing.media_id}
  <PhotoViewer {mediaId} date={new Date(viewing.created_at)} mime={viewing.image?.mime ?? null} animated={!!viewing.image?.animated}
    video={viewing.kind === 'video' ? { poster: !!viewing.video?.poster } : null}
    onSave={() => session.savedMedia.mark(mediaId)} onClose={() => (viewing = null)} />
{/if}

<style>
  .top { display: flex; align-items: center; justify-content: space-between; margin-bottom: 8px; }
  .back { margin-left: -8px; font-weight: 500; }
  .page-title { margin: 0 0 12px; font-size: 1em; font-weight: 600; }
  .segmented { display: flex; gap: 2px; padding: 2px; margin-bottom: 12px; border-radius: 9px; background: var(--hover); border: 1px solid var(--border); }
  .segmented button { flex: 1; border: 0; background: none; padding: 6px 12px; border-radius: 7px; font-weight: 500; color: var(--meta); }
  .segmented button:hover:not(.on) { color: var(--text); }
  .segmented button.on { background: var(--bg); color: var(--text); box-shadow: 0 1px 3px rgb(0 0 0 / 0.14); }
  /* Dark: the chosen segment is lighter than the track, as on iOS. */
  @media (prefers-color-scheme: dark) {
    .segmented button.on { background: color-mix(in srgb, var(--text) 24%, var(--bg)); }
  }
  ul { list-style: none; margin: 0; padding: 0; }
  .grid { display: grid; grid-template-columns: repeat(4, 1fr); gap: 3px; }
  .tile { position: relative; display: block; width: 100%; aspect-ratio: 1; padding: 0; border: 0; border-radius: 4px; overflow: hidden; background: var(--hover); cursor: zoom-in; }
  .tile[role='checkbox'] { cursor: pointer; }
  .tile img { display: block; width: 100%; height: 100%; object-fit: cover; }
  .tile:hover img { filter: brightness(0.92); }
  .tile:focus-visible { outline: 2px solid var(--brand); outline-offset: 2px; }
  .tile.on img { filter: brightness(0.75); }
  .tile.video { cursor: pointer; }
  .video-badge { position: absolute; left: 6px; bottom: 6px; padding: 1px 5px; border-radius: 4px; background: rgb(0 0 0 / 0.55); color: #fff; font-size: 11px; font-weight: 600; font-variant-numeric: tabular-nums; pointer-events: none; }
  .gif-badge { position: absolute; left: 6px; bottom: 6px; padding: 1px 5px; border-radius: 4px; background: rgb(0 0 0 / 0.55); color: #fff; font-size: 11px; font-weight: 700; pointer-events: none; }
  /* A check: bottom right of a thumbnail, at the start of a row. */
  .check { flex: none; width: 20px; height: 20px; border-radius: 50%; display: grid; place-items: center; border: 2px solid var(--meta); color: #fff; box-sizing: border-box; }
  .check.on { background: var(--brand); border-color: var(--brand); }
  .tile .check { position: absolute; right: 6px; bottom: 6px; border-color: #fff; background: rgb(0 0 0 / 0.25); }
  .tile .check.on { background: var(--brand); border-color: #fff; }
  .row { display: flex; align-items: center; gap: 10px; width: 100%; padding: 8px 4px; border: 0; border-radius: 8px; background: none; color: inherit; text-align: left; text-decoration: none; font: inherit; }
  .row:hover { background: var(--hover); }
  .row:focus-visible { outline: 2px solid var(--brand); outline-offset: -2px; }
  .icon { flex: none; width: 44px; height: 44px; border-radius: 8px; display: grid; place-items: center; overflow: hidden; color: var(--meta); background: var(--hover); }
  .icon img { width: 100%; height: 100%; object-fit: cover; }
  .text { flex: 1; min-width: 0; display: grid; gap: 1px; }
  .title { font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .detail { color: var(--meta); font-size: 0.85em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .url { color: var(--accent); }
  .state { margin: 18px 0; text-align: center; color: var(--meta); font-size: 0.93em; }
  .state.error-text { color: var(--failure); }
  .end { height: 1px; }
  .select-bar { position: sticky; bottom: 0; display: flex; align-items: center; gap: 8px; margin-top: 12px; padding: 10px 12px;
    border: 1px solid var(--border); border-radius: 12px; background: var(--bg); box-shadow: var(--shadow); }
  .count { flex: 1; font-weight: 500; }
</style>
