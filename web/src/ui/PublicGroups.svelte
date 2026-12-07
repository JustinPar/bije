<script lang="ts">
  // Groupes publics (#15): every public group of the server, asked when the panel opens (not kept).
  // « Rejoindre » joins the group and opens it; « Ouvrir » when I am in it already. Each group says how
  // alive it is, and the loaded list records my visit (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md).
  import { onMount } from 'svelte'
  import type { PublicConversation, Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { activityBars, activityText, detailsText, joinError, showsActivity } from '../lib/logic/publicGroups'
  import { ApiError } from '../lib/api/client'
  import { groupEmoji } from '../lib/logic/groupPicture'
  import Avatar from './Avatar.svelte'
  import KindIcon from './KindIcon.svelte'

  let { session, onOpen, onClose }: { session: Session; onOpen: (id: Uuid) => void; onClose: () => void } = $props()
  /** null while loading. */
  let groups: PublicConversation[] | null = $state(null)
  let failed = $state(false)
  /** The group being joined: one at a time. */
  let joining: Uuid | null = $state(null)
  let error = $state('')
  /** The groups new at a load: they keep their « Nouveau » until the panel closes, though the visit is recorded. */
  let newIds: Set<Uuid> = $state(new Set())
  let now = $state(new Date())
  /** When the server read the loaded list: the visit is recorded as of then. */
  let listedAt: string | undefined

  async function load() {
    groups = null
    failed = false
    try {
      const loaded = await session.publicGroups()
      now = new Date()
      newIds = new Set([...newIds, ...loaded.conversations.filter((g) => g.is_new).map((g) => g.id)])
      groups = loaded.conversations
      listedAt = loaded.listed_at
    } catch {
      failed = true
      return
    }
    session.publicGroupsSeen(listedAt)
  }

  /** One bar per week, 3 px wide with 2 px between, bottom-aligned; an empty week is a 1.5 px stub. */
  const BAR_WIDTH = 3
  const BAR_GAP = 2
  const CHART_HEIGHT = 14
  const STUB_HEIGHT = 1.5
  const chartWidth = (count: number) => Math.max(0, count * BAR_WIDTH + (count - 1) * BAR_GAP)

  onMount(() => void load())

  async function open(group: PublicConversation) {
    if (joining) return
    error = ''
    // Joining again is harmless (the server answers the same): it also brings a group the last sync missed.
    if (group.is_member && session.data.conversations[group.id]) return onOpen(group.id)
    joining = group.id
    try {
      onOpen(await session.joinPublicGroup(group.id))
    } catch (e) {
      error = joinError(e)
      if (e instanceof ApiError && e.code === 'not_found') void load()
    } finally {
      joining = null
    }
  }

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="public-groups-title">
    <header>
      <h2 id="public-groups-title"><KindIcon kind="publicGroup" />Groupes publics</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body" aria-busy={groups === null && !failed}>
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
      {#if failed}
        <div class="state">
          <p class="error-text" role="alert">Impossible de charger les groupes publics.</p>
          <button type="button" class="button-plain" onclick={load} data-testid="public-groups-retry">Réessayer</button>
        </div>
      {:else if groups === null}
        <p class="state">Chargement…</p>
      {:else}
        <ul aria-labelledby="public-groups-title">
          {#each groups as group (group.id)}
            <li data-testid="public-group">
              <Avatar name={group.title ?? 'Groupe'} mediaId={group.avatar_media_id} emoji={groupEmoji(group)} kind="group" size={44} />
              <div class="text">
                <p class="name"><span class="title">{group.title ?? 'Groupe'}</span>{#if newIds.has(group.id)}<span class="tag" data-testid="public-group-new">Nouveau</span>{/if}</p>
                {#if group.description}<p class="description">{group.description}</p>{/if}
                <p class="count" data-testid="public-group-details">{detailsText(group, now)}</p>
                {#if showsActivity(group)}
                  <p class="activity">
                    {#if group.last_message_at}
                      {@const bars = activityBars(group.activity ?? [])}
                      <svg class="chart" width={chartWidth(bars.length)} height={CHART_HEIGHT} viewBox="0 0 {chartWidth(bars.length)} {CHART_HEIGHT}"
                        aria-hidden="true" data-testid="public-group-chart">
                        {#each bars as bar, i}
                          {@const height = bar === 0 ? STUB_HEIGHT : bar * CHART_HEIGHT}
                          <rect class:empty={bar === 0} x={i * (BAR_WIDTH + BAR_GAP)} y={CHART_HEIGHT - height} width={BAR_WIDTH} {height} />
                        {/each}
                      </svg>
                    {/if}
                    <span data-testid="public-group-activity">{activityText(group.messages_per_month ?? 0, group.last_message_at ? new Date(group.last_message_at) : null)}</span>
                  </p>
                {/if}
              </div>
              {#if group.is_member}
                <button type="button" class="button-plain" onclick={() => open(group)} disabled={joining !== null} data-testid="public-group-open">Ouvrir</button>
              {:else}
                <button type="button" class="button-primary" onclick={() => open(group)} disabled={joining !== null}
                  aria-busy={joining === group.id} data-testid="public-group-join">Rejoindre</button>
              {/if}
            </li>
          {:else}
            <li class="state">Aucun groupe public pour l'instant.</li>
          {/each}
        </ul>
      {/if}
    </div>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(520px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 8px 12px 14px; }
  ul { list-style: none; margin: 0; padding: 0; }
  li { display: flex; gap: 12px; align-items: center; padding: 10px 8px; border-bottom: 1px solid var(--border); }
  li:last-child { border-bottom: 0; }
  .text { min-width: 0; flex: 1; display: grid; gap: 2px; }
  .text p { margin: 0; }
  .name { font-weight: 600; display: flex; align-items: center; gap: 6px; min-width: 0; }
  .title { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
  .tag { flex: none; font-size: 0.72em; font-weight: 600; padding: 1px 6px; border-radius: 999px; color: var(--brand); background: color-mix(in srgb, var(--brand) 15%, transparent); }
  .description { color: var(--meta); font-size: 0.9em; line-height: 1.35; overflow-wrap: anywhere; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; overflow: hidden; }
  .count { color: var(--meta); font-size: 0.8em; }
  .activity { display: flex; align-items: center; gap: 6px; color: var(--meta); font-size: 0.8em; }
  .chart { flex: none; }
  .chart rect { fill: var(--brand); }
  .chart rect.empty { fill: color-mix(in srgb, var(--meta) 45%, transparent); }
  li button { flex: none; }
  .button-primary { padding: 7px 14px; }
  .state { display: block; padding: 24px 12px; color: var(--meta); text-align: center; font-size: 0.93em; border: 0; }
  .state p { margin: 0 0 8px; }
  .body > .error-text { margin: 8px 8px 4px; }
</style>
