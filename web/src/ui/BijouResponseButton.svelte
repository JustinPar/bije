<script lang="ts">
  // « Participer » until I answer (one click: « Je participe »; its ▾ offers the other answers), then
  // « ✓ Je participe ▾ », « Peut-être ▾ » or « Non ▾ »: a menu of the answers (« Non » left out for the owner). An
  // organizer who is not the owner confirms « Non » (the role goes with it). No Agenda Bije offer follows
  // « Je participe » (#253). Disabled while the answer is sent (a double click sends one). The detail page and the
  // card (`compact`) share it.
  import type { Bijou } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import {
    bijouErrorMessage, choiceLabel, DECLINE_CONFIRMATION, declineNeedsConfirmation, responseButton, responseChoices, type Answer,
  } from '../lib/logic/bijou'

  let { session, bijou, compact = false }: { session: Session; bijou: Bijou; compact?: boolean } = $props()

  const status = $derived(bijou.my_status)
  const answered = $derived(status === 'going' || status === 'maybe' || status === 'declined')
  const choices = $derived(responseChoices(bijou, session.me.id))
  let sending = $state(false)
  let menuOpen = $state(false)
  let confirmingDecline = $state(false)
  let error = $state<string | null>(null)
  let root = $state<HTMLElement>()

  function choose(choice: Answer) {
    menuOpen = false
    if (choice === status) return
    if (choice === 'declined' && declineNeedsConfirmation(bijou, session.me.id)) confirmingDecline = true
    else void send(choice)
  }

  async function send(choice: Answer) {
    if (sending) return
    sending = true
    error = null
    try {
      await session.respondBijou(bijou, choice)
    } catch (e) {
      error = bijouErrorMessage(e, 'Réponse impossible. Réessaie.', 'answer')
    } finally {
      sending = false
    }
  }

  function outside(event: PointerEvent) {
    if (menuOpen && root && !root.contains(event.target as Node)) menuOpen = false
  }

  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    if (confirmingDecline) confirmingDecline = false
    else menuOpen = false
  }
</script>

<svelte:window onpointerdown={outside} onkeydown={key} />

<div class="response" class:compact bind:this={root}>
  {#if answered}
    <button type="button" class="answer {status}" onclick={() => (menuOpen = !menuOpen)} disabled={sending}
      aria-haspopup="menu" aria-expanded={menuOpen} data-testid="bijou-response">
      {#if sending}<span class="spinner" aria-hidden="true"></span>{/if}{responseButton(status)}
    </button>
  {:else}
    <div class="split">
      <button type="button" class="answer go" onclick={() => send('going')} disabled={sending} data-testid="bijou-response">
        {#if sending}<span class="spinner" aria-hidden="true"></span>{/if}{responseButton(status)}
      </button>
      <button type="button" class="answer go more" onclick={() => (menuOpen = !menuOpen)} disabled={sending}
        aria-haspopup="menu" aria-expanded={menuOpen} aria-label="Autres réponses" title="Autres réponses" data-testid="bijou-response-more">
        <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="m6.5 9.5 5.5 5.5 5.5-5.5" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" /></svg>
      </button>
    </div>
  {/if}
  {#if menuOpen}
    <div class="menu" role="menu">
      {#each choices as choice (choice)}
        <button type="button" role="menuitemradio" aria-checked={choice === status} onclick={() => choose(choice)} data-testid="bijou-choice-{choice}">
          <span class="check" aria-hidden="true">{choice === status ? '✓' : ''}</span>{choiceLabel(choice)}
        </button>
      {/each}
    </div>
  {/if}
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
</div>

{#if confirmingDecline}
  <div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && (confirmingDecline = false)}>
    <div class="confirm" role="alertdialog" aria-modal="true" aria-labelledby="decline-title">
      <p id="decline-title">{DECLINE_CONFIRMATION.message}</p>
      <div class="confirm-actions">
        <button type="button" class="button-plain" onclick={() => (confirmingDecline = false)}>{DECLINE_CONFIRMATION.cancel}</button>
        <button type="button" class="button-primary danger" onclick={() => { confirmingDecline = false; void send('declined') }}>{DECLINE_CONFIRMATION.confirm}</button>
      </div>
    </div>
  </div>
{/if}

<style>
  .response { position: relative; flex: 1 1 auto; min-width: 0; display: grid; }
  .split { display: flex; gap: 2px; }
  .answer {
    width: 100%; min-height: 44px; display: inline-flex; align-items: center; justify-content: center; gap: 8px; padding: 0 16px;
    border: 0; border-radius: 12px; font-weight: 600; white-space: nowrap;
    background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); color: var(--text);
  }
  .compact .answer { min-height: 36px; font-size: 0.93em; border-radius: 10px; }
  .answer.go { background: var(--brand); color: #fff; }
  .split .answer.go:first-child { border-radius: 12px 0 0 12px; flex: 1; }
  .compact .split .answer.go:first-child { border-radius: 10px 0 0 10px; }
  /* « Autres réponses »: a real target (44 px, 40 on a card), not a sliver beside « Participer ». */
  .answer.more { width: auto; flex: none; min-width: 44px; padding: 0 10px; border-radius: 0 12px 12px 0; }
  .compact .answer.more { min-width: 40px; border-radius: 0 10px 10px 0; padding: 0 8px; }
  .answer.go:hover:not(:disabled) { background: color-mix(in srgb, var(--brand) 88%, #000); }
  .answer.going { background: color-mix(in srgb, var(--going-green) 15%, transparent); color: var(--going-green); }
  .answer:not(.go):hover:not(:disabled) { filter: brightness(0.97); }
  .answer:disabled { cursor: default; opacity: 0.75; }
  .spinner { width: 14px; height: 14px; border-radius: 50%; border: 2px solid currentColor; border-right-color: transparent; animation: spin 0.8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  .menu { position: absolute; top: calc(100% + 6px); left: 0; z-index: 15; min-width: 190px; padding: 4px; display: grid;
    background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow); }
  .menu button { display: flex; align-items: center; gap: 6px; text-align: left; border: 0; background: none; padding: 8px 10px; border-radius: 6px; }
  .menu button:hover, .menu button:focus-visible { background: var(--hover); outline: none; }
  .check { width: 1.1em; color: var(--accent); font-weight: 700; }
  .error-text { margin: 6px 0 0; }
  .backdrop { position: fixed; inset: 0; z-index: 30; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .confirm { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); padding: 18px; width: min(360px, 100%); border: 1px solid var(--border); }
  .confirm p { margin: 0 0 14px; font-weight: 600; }
  .confirm-actions { display: flex; justify-content: flex-end; gap: 8px; }
  .danger { background: var(--failure); }
</style>
