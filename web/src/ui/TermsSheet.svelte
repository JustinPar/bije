<script lang="ts">
  // « Conditions d'utilisation » (#3): an account that has not accepted them yet sees this first, above everything,
  // until « J'accepte ». Once for the account, on all its devices.
  import { onMount } from 'svelte'
  import { ApiError } from '../lib/api/client'
  import type { Session } from '../lib/session.svelte'
  import { TERMS_TEXT } from '../lib/logic/report'

  let { session }: { session: Session } = $props()
  let busy = $state(false)
  let error: string | null = $state(null)
  let button: HTMLButtonElement

  onMount(() => button.focus())

  async function accept() {
    busy = true
    error = null
    try {
      await session.acceptTerms()
    } catch (e) {
      error = e instanceof ApiError && e.status === 0 ? 'Impossible d’enregistrer ton accord. Vérifie ta connexion internet.' : 'Impossible d’enregistrer ton accord. Réessaie.'
    } finally {
      busy = false
    }
  }
</script>

<div class="backdrop" role="presentation">
  <div class="panel" role="alertdialog" aria-modal="true" aria-labelledby="terms-title" aria-describedby="terms-text" data-testid="terms-sheet">
    <h2 id="terms-title">{TERMS_TEXT.title}</h2>
    <p id="terms-text">{TERMS_TEXT.summary}</p>
    <p><a href={TERMS_TEXT.url} target="_blank" rel="noopener">{TERMS_TEXT.read}</a></p>
    {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    <button class="button-primary" bind:this={button} onclick={accept} disabled={busy} data-testid="terms-accept">{TERMS_TEXT.accept}</button>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 50; background: rgb(0 0 0 / 0.45); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(460px, 100%); padding: 20px; display: grid; gap: 12px; }
  h2 { margin: 0; font-size: 1.1em; }
  p { margin: 0; line-height: 1.45; }
</style>
