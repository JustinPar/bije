<script lang="ts">
  // Any emoji (#8): emoji-picker-element, its data (French names) served by our own server.
  import 'emoji-picker-element'
  import fr from 'emoji-picker-element/i18n/fr'
  import dataSource from 'emoji-picker-element-data/fr/emojibase/data.json?url'
  import { onMount } from 'svelte'
  import { isEmoji } from '../lib/logic/quick'

  let { onPick, onClose }: { onPick: (emoji: string) => void; onClose: () => void } = $props()

  let host: HTMLElement

  onMount(() => {
    const picker = document.createElement('emoji-picker')
    picker.dataSource = dataSource
    picker.locale = 'fr'
    picker.i18n = fr
    picker.addEventListener('emoji-click', (event) => {
      const unicode = event.detail.unicode
      if (unicode && isEmoji(unicode)) onPick(unicode)
    })
    host.append(picker)
    // The search field takes the keyboard at once.
    requestAnimationFrame(() => picker.shadowRoot?.querySelector<HTMLInputElement>('input')?.focus())
  })

  // In the capture phase: an Escape closes the picker only, not the panel below it.
  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.stopPropagation()
      onClose()
    }
  }
</script>

<svelte:window onkeydowncapture={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="sheet" role="dialog" aria-modal="true" aria-label="Choisir un emoji" bind:this={host}></div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 40; background: rgb(0 0 0 / 0.25); display: grid; place-items: center; }
  .sheet { border-radius: 12px; overflow: hidden; box-shadow: var(--shadow); }
  .sheet :global(emoji-picker) { --border-radius: 12px; --num-columns: 9; height: min(420px, 80vh); }
</style>
