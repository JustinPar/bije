<script lang="ts">
  import { onDestroy, onMount } from 'svelte'
  import type { GifItem } from '../lib/api/types'
  import { GIF_TEXT } from '../lib/logic/animated'
  import { gifCellLabel, GifSearch, type GifLoader, type GifSearchState } from '../lib/logic/gifSearch'
  import klipyBlack from '../assets/powered-by-klipy-black.svg'
  import klipyWhite from '../assets/powered-by-klipy-white.svg'

  /** The GIF panel (#13): « Rechercher sur KLIPY » with the « Powered by KLIPY » logo beside it, 3 columns. */
  let { load, onPick, onClose }: { load: GifLoader; onPick: (gif: GifItem) => void; onClose: () => void } = $props()

  let view = $state<GifSearchState>({ query: '', items: [], phase: 'loading', hasNext: false })
  // svelte-ignore state_referenced_locally
  const search = new GifSearch(load, (next) => (view = next))
  let text = $state('')
  let field = $state<HTMLInputElement>()
  let sentinel = $state<HTMLElement>()

  onMount(() => {
    search.start()
    field?.focus()
  })
  onDestroy(() => search.stop())

  // The next page when the grid's end shows.
  $effect(() => {
    if (!sentinel || typeof IntersectionObserver === 'undefined') return
    const observer = new IntersectionObserver(([entry]) => {
      const last = view.items.at(-1)
      if (entry.isIntersecting && last) search.loadMore(last)
    })
    observer.observe(sentinel)
    return () => observer.disconnect()
  })

  let panel = $state<HTMLElement>()

  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    event.preventDefault()
    onClose()
  }

  /** A press outside the panel and outside the « + » menu button closes it. */
  function outside(event: PointerEvent) {
    const target = event.target as Element | null
    if (!target || panel?.contains(target) || target.closest('.attach')) return
    onClose()
  }
</script>

<svelte:window onkeydown={key} onpointerdown={outside} />

<div class="gif-panel" role="dialog" aria-label="GIF" tabindex="-1" bind:this={panel}>
  <div class="head">
    <input bind:this={field} class="field" type="search" maxlength="100" placeholder={GIF_TEXT.placeholder} aria-label={GIF_TEXT.placeholder}
      bind:value={text} oninput={() => search.search(text)} data-testid="gif-search" />
    <picture class="klipy">
      <source srcset={klipyWhite} media="(prefers-color-scheme: dark)" />
      <img src={klipyBlack} alt={GIF_TEXT.attribution} />
    </picture>
    <button class="close" onclick={onClose} aria-label="Fermer" title="Fermer">✕</button>
  </div>
  {#if view.phase === 'unavailable'}
    <p class="message" role="status" data-testid="gif-message">{GIF_TEXT.unavailable}</p>
  {:else if view.phase === 'empty'}
    <p class="message" role="status" data-testid="gif-message">{GIF_TEXT.noResults}</p>
  {:else}
    <div class="grid">
      {#each view.items as gif (gif.id)}
        <button class="cell" onclick={() => onPick(gif)} aria-label={gifCellLabel(gif)} title={gifCellLabel(gif)}>
          <img src="/gifs/preview/{encodeURIComponent(gif.id)}" alt="" loading="lazy" />
        </button>
      {/each}
      <div class="sentinel" bind:this={sentinel}></div>
    </div>
  {/if}
</div>

<style>
  .gif-panel { position: absolute; bottom: calc(100% + 6px); left: 0; z-index: 6; width: min(420px, calc(100vw - 32px)); height: 460px;
    display: flex; flex-direction: column; background: var(--bg); border: 1px solid var(--border); border-radius: 12px; box-shadow: var(--shadow); }
  .head { display: flex; align-items: center; gap: 8px; padding: 10px; }
  .head .field { flex: 1; min-width: 0; }
  .klipy img { display: block; height: 14px; width: auto; }
  .close { border: 0; background: none; padding: 4px 6px; border-radius: 6px; cursor: pointer; }
  .close:hover { background: var(--hover); }
  .grid { flex: 1; overflow-y: auto; display: grid; grid-template-columns: repeat(3, 1fr); gap: 4px; padding: 0 10px 10px; align-content: start; }
  .cell { border: 0; padding: 0; aspect-ratio: 1; border-radius: 6px; overflow: hidden; background: var(--hover); cursor: pointer; }
  .cell img { display: block; width: 100%; height: 100%; object-fit: cover; }
  .sentinel { grid-column: 1 / -1; height: 1px; }
  .message { margin: auto; padding: 16px; color: var(--muted, inherit); text-align: center; }
</style>
