<script lang="ts">
  // A Bijou's card in a conversation (layout B of docs/superpowers/specs/2026-10-20-bijoux-design.md): « 💎 Tony a
  // créé un Bijou », the banner with its date pill, the name, « Samedi, 21 h · Le Perchoir », the faces and
  // « Justin, Gabou et 6 autres participent », then « Participer ». The banner, the name or a double-click
  // anywhere on the card open the Bijou. It follows the Bijou live: cancelled, it says « Annulé » (no answer). A private Bijou I do not see shows « 🔒 Sur invitation ».
  import type { BijouCard, Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { canRespond, cardHeader, HIDDEN_CARD, isPast, namesLine, whenLine } from '../lib/logic/bijou'
  import { router } from './router.svelte'
  import Avatar from './Avatar.svelte'
  import BijouBanner from './BijouBanner.svelte'
  import BijouResponseButton from './BijouResponseButton.svelte'

  let { message, card, session, mine }: { message: Message; card: BijouCard; session: Session; mine: boolean } = $props()

  const author = $derived(session.data.users[message.author_id]?.display_name ?? 'Quelqu’un')
  const bijou = $derived(session.data.bijoux[card.id] ?? null)
  const over = $derived(isPast(card.starts_at, card.ends_at))
  const answerable = $derived(card.visible && !card.cancelled && (bijou ? canRespond(bijou) : !over))
  const nameOf = (id: string) => (id === session.me.id ? session.me.display_name : session.data.users[id]?.display_name ?? 'Quelqu’un')
  const going = $derived(card.counts?.going ?? 0)
  let told = $state(false)
  /** The Bijou is being asked for: « Participer » waits (it needs the owner and organizers to know its menu). */
  let asking = $state(false)

  async function ask() {
    asking = true
    try {
      await session.ensureBijou(card.id)
    } finally {
      asking = false
    }
  }

  // Asked for once when it is not loaded; a failed request (offline) is asked again on the next tap or when the
  // browser is back online.
  $effect(() => {
    if (card.visible && !card.cancelled && !bijou) void ask()
  })
  $effect(() => {
    const retry = () => {
      if (card.visible && !card.cancelled && !bijou && !asking) void ask()
    }
    window.addEventListener('online', retry)
    return () => window.removeEventListener('online', retry)
  })

  function hiddenTouched() {
    told = true
    setTimeout(() => (told = false), 3000)
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="card" class:hidden={!card.visible} data-testid="bijou-card" ondblclick={() => card.visible && router.go(`/b/${card.id}`)}>
  <p class="header">{cardHeader(card.header, author, mine)}</p>
  {#if card.visible}
    <button type="button" class="open-area" onclick={() => router.go(`/b/${card.id}`)} aria-label="Ouvrir {card.title}" data-testid="bijou-card-open">
      <BijouBanner banner={card.banner} startsAt={card.starts_at} seed={card.id} variant="card" />
    </button>
  {:else}
    <button type="button" class="open-area" onclick={hiddenTouched} aria-label="{card.title}, sur invitation">
      <BijouBanner banner={card.banner} startsAt={card.starts_at} seed={card.id} variant="card" />
    </button>
  {/if}
  <div class="body">
    {#if card.visible}
      <button type="button" class="title linklike" class:struck={card.cancelled} onclick={() => router.go(`/b/${card.id}`)}>{card.title}</button>
    {:else}
      <p class="title">{card.title}</p>
    {/if}
    <p class="info">{whenLine(card.starts_at)}{card.visible && card.location?.trim() ? ` · ${card.location}` : ''}</p>
    {#if !card.visible}
      <p class="locked">{HIDDEN_CARD.label}</p>
      {#if told}<p class="told" role="status">{HIDDEN_CARD.touched}</p>{/if}
    {:else if card.cancelled}
      <span class="cancelled" data-testid="bijou-card-cancelled">Annulé</span>
    {:else if going > 0}
      <p class="faces">
        <span class="stack">
          {#each card.going_preview as id (id)}<span class="ring"><Avatar name={nameOf(id)} mediaId={session.data.users[id]?.avatar_media_id ?? null} size={22} /></span>{/each}
        </span>
        <span>{namesLine(card.going_preview.map(nameOf), going, 'participate')}</span>
      </p>
    {/if}
  </div>
  {#if card.visible && answerable}
    <div class="buttons">
      {#if answerable}
        {#if bijou}
          <BijouResponseButton {session} {bijou} compact />
        {:else}
          <button type="button" class="ghost" disabled={asking} onclick={ask} data-testid="bijou-card-participate">Participer</button>
        {/if}
      {/if}
    </div>
  {/if}
</div>

<style>
  .card { width: 340px; max-width: 100%; display: grid; color: var(--text); }
  .header { margin: 0; padding: 9px 12px 8px; font-size: 0.82em; font-weight: 600; color: var(--meta); }
  .open-area { display: block; width: 100%; border: 0; padding: 0; background: none; text-align: left; }
  .body { padding: 26px 12px 4px; display: grid; gap: 3px; }
  .body p { margin: 0; }
  .title { font-weight: 700; font-size: 1.05em; overflow-wrap: anywhere; }
  .linklike { border: 0; background: none; padding: 0; text-align: left; color: inherit; font: inherit; font-weight: 700; font-size: 1.05em; }
  .struck { text-decoration: line-through; color: var(--meta); }
  .info { font-size: 0.9em; color: var(--meta); overflow-wrap: anywhere; }
  .locked { margin-top: 4px !important; font-size: 0.9em; font-weight: 600; color: var(--meta); }
  .told { font-size: 0.85em; color: var(--accent); }
  .cancelled { justify-self: start; margin-top: 4px; font-size: 0.82em; font-weight: 600; padding: 2px 8px; border-radius: 6px; text-decoration: line-through;
    color: var(--tag-neutral); background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); }
  .faces { display: flex; align-items: center; gap: 8px; margin-top: 4px !important; font-size: 0.85em; color: var(--meta); }
  .stack { display: inline-flex; flex: none; }
  .ring { display: inline-grid; border-radius: 50%; padding: 1.5px; background: var(--card-surface, var(--card-on-in)); }
  .ring + .ring { margin-left: -8px; }
  .buttons { display: flex; gap: 8px; padding: 8px 12px 4px; }
  .buttons > :global(*) { flex: 1 1 0; }
  .ghost { min-height: 36px; border: 0; border-radius: 10px; font-weight: 600; font-size: 0.93em; background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); color: var(--text); }
  .ghost:hover:not(:disabled) { background: color-mix(in srgb, var(--tag-neutral) 24%, transparent); }
  .ghost:disabled { opacity: 0.6; cursor: default; }
  .hidden .body { padding-bottom: 6px; }
</style>
