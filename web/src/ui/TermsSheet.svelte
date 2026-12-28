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

<!-- Material Icons paths (Apache 2.0), drawn inline: no request before the terms are accepted. -->
{#snippet icon(name: 'shield' | 'people' | 'forbidden' | 'flag')}
  <svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">
    {#if name === 'shield'}
      <path d="M12 1 3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm-2 16-4-4 1.41-1.41L10 14.17l6.59-6.59L18 9l-8 8z" />
    {:else if name === 'people'}
      <path d="M16 11c1.66 0 2.99-1.34 2.99-3S17.66 5 16 5c-1.66 0-3 1.34-3 3s1.34 3 3 3zm-8 0c1.66 0 2.99-1.34 2.99-3S9.66 5 8 5C6.34 5 5 6.34 5 8s1.34 3 3 3zm0 2c-2.33 0-7 1.17-7 3.5V19h14v-2.5c0-2.33-4.67-3.5-7-3.5zm8 0c-.29 0-.62.02-.97.05 1.16.84 1.97 1.97 1.97 3.45V19h6v-2.5c0-2.33-4.67-3.5-7-3.5z" />
    {:else if name === 'forbidden'}
      <path d="M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zM4 12c0-4.42 3.58-8 8-8 1.85 0 3.55.63 4.9 1.69L5.69 16.9C4.63 15.55 4 13.85 4 12zm8 8c-1.85 0-3.55-.63-4.9-1.69L18.31 7.1C19.37 8.45 20 10.15 20 12c0 4.42-3.58 8-8 8z" />
    {:else}
      <path d="M14.4 6 14 4H5v17h2v-7h5.6l.4 2h7V6z" />
    {/if}
  </svg>
{/snippet}

<div class="backdrop" role="presentation">
  <div class="panel" role="alertdialog" aria-modal="true" aria-labelledby="terms-title" aria-describedby="terms-subtitle" data-testid="terms-sheet">
    <div class="content">
      <div class="badge">{@render icon('shield')}</div>
      <h2 id="terms-title">{TERMS_TEXT.welcome}</h2>
      <p id="terms-subtitle" class="subtitle">{TERMS_TEXT.subtitle}</p>
      <ul class="rules">
        {#each TERMS_TEXT.rules as rule (rule.icon)}
          <li>
            <div class="rule-icon">{@render icon(rule.icon)}</div>
            <div>
              <h3>{rule.title}</h3>
              <p>{rule.detail}</p>
            </div>
          </li>
        {/each}
      </ul>
      <a class="read" href={TERMS_TEXT.url} target="_blank" rel="noopener">{TERMS_TEXT.read}</a>
    </div>
    <div class="footer">
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
      <button class="button-primary" bind:this={button} onclick={accept} disabled={busy} aria-busy={busy} data-testid="terms-accept">{TERMS_TEXT.accept}</button>
    </div>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 50; background: rgb(0 0 0 / 0.45); display: grid; place-items: center; padding: 16px; }
  .panel {
    --tint: color-mix(in srgb, var(--brand) 14%, transparent);
    background: var(--bg); border: 1px solid var(--border); border-radius: 20px; box-shadow: var(--shadow);
    width: min(420px, 100%); max-height: 100%; display: flex; flex-direction: column; overflow: hidden;
  }
  /* The text scrolls on a short screen; the button stays at the bottom. */
  .content { overflow-y: auto; padding: 32px 28px 8px; display: flex; flex-direction: column; align-items: center; text-align: center; }
  .badge { width: 72px; height: 72px; border-radius: 50%; background: var(--tint); color: var(--accent); display: grid; place-items: center; margin-bottom: 18px; }
  .badge svg { width: 36px; height: 36px; fill: currentColor; }
  h2 { margin: 0; font-size: 1.6em; font-weight: 700; line-height: 1.2; }
  .subtitle { margin: 8px 0 0; color: var(--meta); line-height: 1.45; }
  .rules { list-style: none; margin: 28px 0 0; padding: 0; display: grid; gap: 20px; text-align: start; width: 100%; }
  .rules li { display: flex; gap: 14px; align-items: flex-start; }
  .rule-icon { flex: none; width: 38px; height: 38px; border-radius: 50%; background: var(--tint); color: var(--accent); display: grid; place-items: center; }
  .rule-icon svg { width: 20px; height: 20px; fill: currentColor; }
  h3 { margin: 1px 0 2px; font-size: 1em; font-weight: 600; }
  .rules p { margin: 0; color: var(--meta); font-size: 0.93em; line-height: 1.4; }
  .read { margin-top: 24px; font-size: 0.9em; text-decoration: none; }
  .read:hover { text-decoration: underline; }
  .footer { padding: 16px 28px 28px; display: grid; gap: 10px; }
  .footer .error-text { margin: 0; text-align: center; }
  .footer .button-primary { width: 100%; padding: 14px 16px; border-radius: 14px; font-size: 1.02em; }
  @media (max-width: 480px) {
    .backdrop { padding: 12px; }
    .content { padding: 28px 20px 8px; }
    .footer { padding: 14px 20px 20px; }
  }
</style>
