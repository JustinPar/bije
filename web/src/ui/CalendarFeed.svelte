<script lang="ts">
  // The Agenda Bije (docs/superpowers/specs/2026-10-20-bijoux-design.md): my secret calendar address, with the
  // Bijoux I go to: its section of the Réglages. No dialog offers it after « Je participe » any more (#253): the
  // Bijou only offers to add itself to the calendar.
  import { onMount } from 'svelte'
  import type { CalendarFeed } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { CALENDAR_FEED_TEXT as T, googleSubscribeUrl } from '../lib/logic/bijou'

  let { session }: { session: Session } = $props()

  let feed = $state<CalendarFeed | null>(null)
  let error = $state<string | null>(null)
  let copied = $state(false)
  let confirmingReset = $state(false)
  let busy = $state(false)

  onMount(() => {
    feed = session.calendarFeed
    if (!feed) {
      session.loadCalendarFeed().then((f) => (feed = f)).catch(() => (error = 'L’agenda Bije ne répond pas. Réessaie plus tard.'))
    }
  })

  async function copy() {
    if (!feed) return
    try {
      await navigator.clipboard.writeText(feed.https_url)
      copied = true
      setTimeout(() => (copied = false), 2000)
    } catch {
      error = 'Copie impossible.'
    }
  }

  async function reset() {
    confirmingReset = false
    busy = true
    error = null
    try {
      feed = await session.resetCalendarFeed()
    } catch {
      error = 'Changement de lien impossible. Réessaie.'
    } finally {
      busy = false
    }
  }
</script>

{#snippet body()}
  <p class="help">{T.help}</p>
  <div class="buttons">
    {#if feed}
      <a class="action primary" href={googleSubscribeUrl(feed.url)} target="_blank" rel="noopener" data-testid="calendar-feed-google">{T.google}</a>
    {:else}
      <span class="action primary disabled" aria-disabled="true">{T.google}</span>
    {/if}
    <button type="button" class="action" onclick={copy} disabled={!feed} data-testid="calendar-feed-copy">{copied ? `✓ ${T.copied}` : T.copy}</button>
  </div>
  <p class="hint">{T.googleHelp}</p>
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
{/snippet}

<section class="feed" data-testid="calendar-feed">
  <h3>{T.title}</h3>
  {@render body()}
  <button type="button" class="reset" onclick={() => (confirmingReset = true)} disabled={!feed || busy} data-testid="calendar-feed-reset">{T.reset}</button>
  {#if confirmingReset}
    <div class="confirm" role="alertdialog" aria-labelledby="feed-reset-title">
      <p id="feed-reset-title">{T.resetConfirm}</p>
      <div class="confirm-actions">
        <button type="button" class="button-plain" onclick={() => (confirmingReset = false)}>{T.cancel}</button>
        <button type="button" class="button-primary danger" onclick={reset}>{T.reset}</button>
      </div>
    </div>
  {/if}
</section>

<style>
  h3 { margin: 0 0 6px; font-size: 1em; }
  .help { margin: 0 0 12px; color: var(--meta); }
  .buttons { display: flex; flex-wrap: wrap; gap: 8px; }
  .action { display: inline-flex; align-items: center; justify-content: center; padding: 9px 14px; border-radius: 10px; border: 1px solid var(--border);
    background: none; font-weight: 600; text-decoration: none; color: var(--text); }
  .action:hover:not(:disabled) { background: var(--hover); }
  .action.primary { background: var(--brand); color: #fff; border-color: transparent; }
  .action.primary:hover { background: color-mix(in srgb, var(--brand) 88%, #000); }
  .action.disabled, .action:disabled { opacity: 0.5; cursor: default; }
  .hint { margin: 10px 0 0; font-size: 0.85em; color: var(--meta); }
  .reset { margin-top: 10px; border: 0; background: none; padding: 0; color: var(--failure); font-size: 0.93em; }
  .reset:disabled { opacity: 0.5; }
  .confirm { margin-top: 10px; padding: 12px; border-radius: 10px; background: var(--hover); }
  .confirm p { margin: 0 0 10px; }
  .confirm-actions { display: flex; justify-content: flex-end; gap: 8px; }
  .danger { background: var(--failure); }
</style>
