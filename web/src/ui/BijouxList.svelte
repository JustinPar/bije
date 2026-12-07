<script lang="ts">
  // The Bijoux tab (docs/superpowers/specs/2026-10-20-bijoux-design.md, « L'onglet Bijoux »): « À venir » by
  // default, under « Aujourd'hui », « Cette semaine » and the months; « Passés » latest first. A row: the banner's
  // thumbnail with its date pill, the name, « Samedi, 21 h · 8 participent » and my state as a tag (`BijouRow`).
  import { onMount } from 'svelte'
  import { BijouxUnsupported, type BijouList, type Session } from '../lib/session.svelte'
  import { listSections, pastOf, upcomingOf } from '../lib/logic/bijou'
  import { ApiError } from '../lib/api/client'
  import BijouRow from './BijouRow.svelte'

  let { session, selectedId, onSelect, onCreate }: {
    session: Session
    selectedId: string | null
    onSelect: (id: string) => void
    onCreate: () => void
  } = $props()

  let when = $state<BijouList>('upcoming')
  let loading = $state<Record<BijouList, boolean>>({ upcoming: false, past: false })
  let loaded = $state<Record<BijouList, boolean>>({ upcoming: false, past: false })
  let error = $state<string | null>(null)
  let now = $state(new Date())

  const all = $derived(Object.values(session.data.bijoux))
  const upcoming = $derived(upcomingOf(all, now))
  const past = $derived(pastOf(all, now))
  const sections = $derived(when === 'upcoming' ? listSections(upcoming, now) : [{ title: '', bijoux: past }])
  const empty = $derived(when === 'upcoming' ? upcoming.length === 0 : past.length === 0)

  async function load(list: BijouList, more = false) {
    if (loading[list]) return
    loading[list] = true
    error = null
    try {
      await session.loadBijoux(list, more)
      loaded[list] = true
    } catch (e) {
      error = e instanceof BijouxUnsupported ? e.message : e instanceof ApiError && e.status === 0 ? 'Hors ligne' : 'Impossible de charger les Bijoux.'
    } finally {
      loading[list] = false
    }
  }

  function choose(list: BijouList) {
    when = list
    if (!loaded[list]) void load(list)
  }

  onMount(() => {
    void load('upcoming')
    const timer = setInterval(() => (now = new Date()), 60_000)
    return () => clearInterval(timer)
  })
</script>

<div class="bijoux" data-testid="bijoux-list">
  <header>
    <h2>Bijoux</h2>
    <button type="button" class="new" onclick={onCreate} title="Nouveau Bijou" aria-label="Nouveau Bijou" data-testid="new-bijou-button">
      <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M11 5h2v6h6v2h-6v6h-2v-6H5v-2h6z"/></svg>
    </button>
  </header>
  <div class="segmented" role="tablist" aria-label="Bijoux">
    <button type="button" role="tab" aria-selected={when === 'upcoming'} class:on={when === 'upcoming'} onclick={() => choose('upcoming')} data-testid="bijoux-upcoming">À venir</button>
    <button type="button" role="tab" aria-selected={when === 'past'} class:on={when === 'past'} onclick={() => choose('past')} data-testid="bijoux-past">Passés</button>
  </div>
  {#if error}<p class="error" role="alert">{error} <button type="button" class="button-plain" onclick={() => load(when)}>Réessayer</button></p>{/if}
  <div class="scroll">
    {#if empty}
      {#if loading[when] || (!loaded[when] && !error)}
        <p class="placeholder">Chargement…</p>
      {:else if !error}
        <p class="placeholder">{when === 'upcoming' ? 'Aucun Bijou à venir. Crée le premier avec « + ».' : 'Aucun Bijou passé.'}</p>
      {/if}
    {:else}
      {#each sections as group (group.title)}
        {#if group.title}<h3>{group.title}</h3>{/if}
        <ul>
          {#each group.bijoux as bijou (bijou.id)}
            <li><BijouRow {bijou} {now} past={when === 'past'} selected={bijou.id === selectedId} {onSelect} /></li>
          {/each}
        </ul>
      {/each}
      {#if session.bijouHasMore[when]}
        <button type="button" class="more" onclick={() => load(when, true)} disabled={loading[when]}>Voir plus</button>
      {/if}
    {/if}
  </div>
</div>

<style>
  .bijoux { display: flex; flex-direction: column; min-height: 0; flex: 1; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 14px 6px 16px; }
  h2 { margin: 0; font-size: 1.5em; font-weight: 700; }
  .new { width: 32px; height: 32px; border: 0; border-radius: 8px; background: none; color: var(--accent); display: grid; place-items: center; padding: 0; }
  .new:hover { background: var(--hover); }
  .segmented { display: flex; margin: 4px 14px 6px; padding: 2px; border-radius: 9px; background: color-mix(in srgb, var(--tag-neutral) 14%, transparent); }
  .segmented button { flex: 1; border: 0; background: none; padding: 5px 0; border-radius: 7px; font-size: 0.9em; color: var(--text); }
  .segmented button.on { background: var(--bg); font-weight: 600; box-shadow: 0 1px 2px rgb(0 0 0 / 0.16); }
  .error { margin: 6px 14px; padding: 6px 10px; border-radius: 8px; background: color-mix(in srgb, var(--failure) 12%, transparent); color: var(--failure); font-size: 0.87em; }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; padding: 0 8px 12px; }
  .placeholder { color: var(--meta); text-align: center; margin: 40px 16px; }
  h3 { margin: 14px 8px 4px; font-size: 0.75em; font-weight: 700; letter-spacing: 0.05em; text-transform: uppercase; color: var(--meta); }
  ul { list-style: none; margin: 0; padding: 0; }
  .more { display: block; margin: 8px auto; border: 0; background: none; color: var(--accent); font-weight: 600; padding: 6px 12px; border-radius: 8px; }
  .more:hover { background: var(--hover); }
</style>
