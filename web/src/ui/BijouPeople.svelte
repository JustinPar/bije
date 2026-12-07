<script lang="ts">
  // The people of a Bijou by answer (the counters of its page, clicked): « Je participe », « Peut-être »,
  // « Sans réponse », then « Non », which the counters leave out. An organizer can uninvite someone (#271): the
  // « Désinviter » button shown on hover or focus, or a right click on the row; confirmed first for someone who said
  // « Je participe » or « Peut-être » (they are told).
  import type { Bijou, BijouStatus } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { bijouErrorMessage, canUninvite, peopleSections, uninviteConfirmation, uninviteNeedsConfirmation } from '../lib/logic/bijou'
  import Avatar from './Avatar.svelte'
  import ConversationMenu from './ConversationMenu.svelte'

  let { session, bijou, onClose }: { session: Session; bijou: Bijou; onClose: () => void } = $props()
  const sections = $derived(peopleSections(bijou.responses))
  const user = (id: string) => session.data.users[id]
  const displayName = (id: string) => user(id)?.display_name ?? 'Quelqu’un'
  const name = (id: string) => (id === session.me.id ? `${session.me.display_name} (toi)` : displayName(id))
  // The AI is never uninvited (403).
  const uninvitable = (id: string) => user(id)?.kind !== 'bot' && canUninvite(bijou, session.me.id, id)

  let menu = $state<{ x: number; y: number; label: string; items: { title: string; testId: string; run: () => void }[] } | null>(null)
  let confirming = $state<{ id: string; title: string; message: string; confirm: string; cancel: string } | null>(null)
  let busy = $state<string | null>(null)
  let error = $state<string | null>(null)

  function ask(id: string, status: BijouStatus) {
    error = null
    if (uninviteNeedsConfirmation(status)) confirming = { id, ...uninviteConfirmation(displayName(id)) }
    else void uninvite(id)
  }

  async function uninvite(id: string) {
    confirming = null
    busy = id
    try {
      await session.uninviteFromBijou(bijou.id, id)
    } catch (e) {
      error = bijouErrorMessage(e, 'Désinvitation impossible. Réessaie.')
    } finally {
      busy = null
    }
  }

  function contextMenu(e: MouseEvent, id: string, status: BijouStatus) {
    if (!uninvitable(id)) return
    e.preventDefault()
    // The menu closes before its item runs: the item keeps what it needs.
    const items = [{ title: 'Désinviter', testId: 'bijou-uninvite-menu', run: () => ask(id, status) }]
    menu = { x: e.clientX, y: e.clientY, label: `Actions pour ${displayName(id)}`, items }
  }

  function key(e: KeyboardEvent) {
    if (e.key !== 'Escape') return
    if (menu) menu = null
    else if (confirming) confirming = null
    else onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="people-title" data-testid="bijou-people">
    <header>
      <h2 id="people-title">Réponses</h2>
      <button type="button" class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
      {#each sections as group (group.status)}
        <section>
          <h3>{group.title} <span class="count">{group.userIds.length}</span></h3>
          <ul>
            {#each group.userIds as id (id)}
              <li class:can-uninvite={uninvitable(id)} oncontextmenu={(e) => contextMenu(e, id, group.status)} data-testid="bijou-person">
                <Avatar name={user(id)?.display_name ?? '?'} mediaId={user(id)?.avatar_media_id ?? null} size={32} />
                <span class="name">{name(id)}</span>
                {#if bijou.organizer_ids.includes(id)}<span class="role">Organisateur</span>{/if}
                {#if uninvitable(id)}
                  <button type="button" class="uninvite" class:busy={busy === id} disabled={busy !== null} onclick={() => ask(id, group.status)}
                    aria-label="Désinviter {displayName(id)}" data-testid="bijou-uninvite">Désinviter</button>
                {/if}
              </li>
            {/each}
          </ul>
        </section>
      {/each}
    </div>
  </div>
</div>

{#if menu}
  <ConversationMenu x={menu.x} y={menu.y} label={menu.label} items={menu.items} onClose={() => (menu = null)} />
{/if}

{#if confirming}
  {@const box = confirming}
  <div class="confirm-backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && (confirming = null)}>
    <div class="confirm" role="alertdialog" aria-modal="true" aria-labelledby="uninvite-title" aria-describedby="uninvite-message">
      <p id="uninvite-title" class="confirm-title">{box.title}</p>
      <p id="uninvite-message">{box.message}</p>
      <div class="confirm-actions">
        <button type="button" class="button-plain" onclick={() => (confirming = null)}>{box.cancel}</button>
        <button type="button" class="button-primary danger" onclick={() => uninvite(box.id)} data-testid="bijou-uninvite-confirm">{box.confirm}</button>
      </div>
    </div>
  </div>
{/if}

<style>
  .backdrop { position: fixed; inset: 0; z-index: 25; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(400px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 18px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 6px 10px 16px; }
  .body > .error-text { margin: 10px 8px 0; }
  h3 { margin: 14px 8px 6px; font-size: 0.78em; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  .count { font-weight: 500; }
  ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 2px; }
  li { position: relative; display: flex; align-items: center; gap: 10px; min-height: 42px; padding: 0 8px; border-radius: 8px; }
  li:hover, li:focus-within { background: var(--hover); }
  .name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .role { font-size: 0.8em; color: var(--meta); }
  /* Discreet: over the right end of the row, shown on its hover or keyboard focus (« Organisateur » steps aside), red
     only when pointed at. */
  .uninvite { position: absolute; right: 0; top: 50%; transform: translateY(-50%); border: 0; background: none; padding: 4px 8px; border-radius: 6px;
    font-size: 0.85em; color: var(--meta); opacity: 0; transition: opacity 0.12s; }
  li:hover .uninvite, li:focus-within .uninvite, .uninvite.busy { opacity: 1; }
  .can-uninvite:hover .role, .can-uninvite:focus-within .role { visibility: hidden; }
  .can-uninvite .name { padding-right: 80px; }
  .uninvite:hover:not(:disabled), .uninvite:focus-visible { color: var(--failure); background: color-mix(in srgb, var(--failure) 10%, transparent); outline: none; }
  .uninvite:disabled { cursor: default; }
  @media (hover: none) { .uninvite { opacity: 1; } .can-uninvite .role { visibility: hidden; } }
  .confirm-backdrop { position: fixed; inset: 0; z-index: 30; background: rgb(0 0 0 / 0.2); display: grid; place-items: center; padding: 16px; }
  .confirm { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); padding: 18px; width: min(380px, 100%); border: 1px solid var(--border); }
  .confirm p { margin: 0 0 8px; }
  .confirm-title { font-weight: 700; }
  .confirm-actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 14px; }
  .danger { background: var(--failure); }
</style>
