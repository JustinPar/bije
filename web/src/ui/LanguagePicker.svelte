<script lang="ts">
  // « 🌐 Traduire en… » (« Traduction privée »), opened from the message's menu: the languages of the server's list,
  // in its order; a click translates into it.
  import { onMount } from 'svelte'
  import type { TranslationLanguage } from '../lib/api/types'
  import { TRANSLATION_TEXT } from '../lib/logic/privateTranslation'

  let { load, onPick, onClose }: {
    load: () => Promise<TranslationLanguage[]>
    onPick: (code: string) => void
    onClose: () => void
  } = $props()

  let languages: TranslationLanguage[] | null = $state(null)
  let failed = $state(false)
  let panel: HTMLElement

  onMount(() => {
    panel.focus()
    load().then((list) => (languages = list), () => (failed = true))
  })

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="language-picker-title" tabindex="-1" bind:this={panel}>
    <header>
      <h2 id="language-picker-title">{TRANSLATION_TEXT.chooseTitle}</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      {#if failed}
        <p class="status" role="alert">{TRANSLATION_TEXT.unavailable}</p>
      {:else if languages === null}
        <p class="status" role="status">Chargement…</p>
      {:else}
        <ul>
          {#each languages as language (language.code)}
            <li><button onclick={() => onPick(language.code)}>{language.name}</button></li>
          {/each}
        </ul>
      {/if}
    </div>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(360px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  .panel:focus { outline: none; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 8px 12px 12px; }
  ul { list-style: none; margin: 0; padding: 0; }
  li button { width: 100%; text-align: left; border: 0; background: none; padding: 10px 12px; border-radius: 8px; min-height: 44px; }
  li button::first-letter { text-transform: uppercase; }
  li button:hover, li button:focus-visible { background: var(--hover); outline: none; }
  .status { margin: 8px; color: var(--meta); }
</style>
