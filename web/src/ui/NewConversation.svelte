<script lang="ts">
  // « Nouvelle conversation » (#70, as NewConversationView): a direct message (a click on a person opens
  // it, the existing one if any) or a group (name, members, « Groupe public »). The AIs join groups only.
  // « Rejoindre un groupe public » opens the list of public groups (#15). The row « Toi » heads the people of a
  // direct message: the conversation with oneself, opened if it exists, else created with my own id.
  import { onMount } from 'svelte'
  import type { Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { canCreateGroup, directory, groupActionError, MAX_GROUP_TITLE } from '../lib/logic/newConversation'
  import { VISIBILITY_HELP } from '../lib/logic/conversationKind'
  import KindIcon from './KindIcon.svelte'
  import MemberPicker from './MemberPicker.svelte'
  import { isSelf } from './rows'

  let { session, onOpen, onBrowsePublic, onClose }: { session: Session; onOpen: (id: Uuid) => void; onBrowsePublic: () => void; onClose: () => void } = $props()

  let kind = $state<'direct' | 'group'>('direct')
  let title = $state('')
  let isPublic = $state(false)
  let selected = $state<Uuid[]>([])
  let busy = $state(false)
  let error = $state('')
  let titleField = $state<HTMLInputElement>()

  const people = $derived(directory(Object.values(session.data.users), session.me.id, kind, session.blocked))
  const ready = $derived(canCreateGroup(title, selected.length, isPublic))

  onMount(() => {
    void session.refreshDirectory().catch(() => {})
  })

  function choose(next: 'direct' | 'group') {
    kind = next
    error = ''
    if (next === 'group') requestAnimationFrame(() => titleField?.focus())
  }

  async function run(action: () => Promise<Uuid>, what: 'create' | 'save') {
    busy = true
    error = ''
    try {
      onOpen(await action())
    } catch (e) {
      error = what === 'create' ? groupActionError(e, 'create') : 'La conversation n’a pas pu être ouverte.'
    } finally {
      busy = false
    }
  }

  function pick(id: Uuid) {
    if (!busy) void run(() => session.startDirect(id), 'save')
  }

  function pickSelf() {
    if (busy) return
    const existing = Object.values(session.data.conversations ?? {}).find((c) => isSelf(session.data, c, session.me.id))
    if (existing) onOpen(existing.id)
    else void run(() => session.startDirect(session.me.id), 'save')
  }

  function create(event: SubmitEvent) {
    event.preventDefault()
    // Enter in the search of « Message direct » submits too: only a group is created here.
    if (kind !== 'group' || !ready || busy) return
    // Selected people the search hides now are still added.
    void run(() => session.createGroup(title, selected, isPublic), 'create')
  }

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="new-title" data-testid="new-conversation"><form onsubmit={create}>
    <header>
      <h2 id="new-title">Nouvelle conversation</h2>
      <button type="button" class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      <div class="segmented" role="radiogroup" aria-label="Type de conversation">
        <button type="button" role="radio" aria-checked={kind === 'direct'} class:on={kind === 'direct'} onclick={() => choose('direct')} data-testid="new-kind-direct">Message direct</button>
        <button type="button" role="radio" aria-checked={kind === 'group'} class:on={kind === 'group'} onclick={() => choose('group')} data-testid="new-kind-group">Groupe</button>
      </div>

      <button type="button" class="nav-row" onclick={onBrowsePublic} disabled={busy} data-testid="new-browse-public">
        <span class="nav-icon" aria-hidden="true"><KindIcon kind="publicGroup" /></span>
        <span class="nav-text">Rejoindre un groupe public</span>
        <span class="chevron" aria-hidden="true">›</span>
      </button>

      {#if kind === 'group'}
        <div class="group-fields">
          <label for="new-group-title">Nom du groupe</label>
          <input id="new-group-title" class="field" bind:this={titleField} bind:value={title} maxlength={MAX_GROUP_TITLE} placeholder="Ex. : Famille, Voisins, Foot du jeudi…" data-testid="new-group-title" />
          <label class="toggle">
            <input type="checkbox" bind:checked={isPublic} data-testid="new-group-public" />
            Groupe public
          </label>
          <p class="hint">{VISIBILITY_HELP[isPublic ? 'public' : 'private']}</p>
        </div>
      {/if}

      <div class="list-head">
        <h3>{kind === 'direct' ? 'Écrire à' : 'Membres'}</h3>
        {#if kind === 'group' && selected.length > 0}<span class="selected-count">{selected.length} {selected.length > 1 ? 'choisis' : 'choisi'}</span>{/if}
      </div>
      <MemberPicker users={people} bind:selected onPick={kind === 'direct' ? pick : undefined}
        self={{ name: session.me.display_name, mediaId: session.me.avatar_media_id, onPick: pickSelf }} disabled={busy} autofocus
        label={kind === 'direct' ? 'Écrire à' : 'Membres'} />
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    </div>
    {#if kind === 'group'}
      <footer>
        <button type="button" class="button-plain" onclick={onClose}>Annuler</button>
        <button type="submit" class="button-primary" disabled={!ready || busy} data-testid="new-group-create">Créer</button>
      </footer>
    {/if}
  </form></div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(480px, 100%); height: min(640px, calc(100vh - 32px)); display: flex; flex-direction: column; border: 1px solid var(--border); margin: 0; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  form { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  .body { flex: 1; min-height: 0; padding: 16px 20px 12px; display: flex; flex-direction: column; }
  .segmented { display: flex; gap: 2px; padding: 2px; border-radius: 9px; background: var(--hover); border: 1px solid var(--border); }
  .segmented button { flex: 1; border: 0; background: none; padding: 6px 16px; border-radius: 7px; font-weight: 500; color: var(--meta); }
  .segmented button:hover:not(.on) { color: var(--text); }
  .segmented button.on { background: var(--bg); color: var(--text); box-shadow: 0 1px 3px rgb(0 0 0 / 0.14); }
  @media (prefers-color-scheme: dark) {
    .segmented button.on { background: color-mix(in srgb, var(--text) 24%, var(--bg)); }
  }
  .nav-row { display: flex; align-items: center; gap: 10px; width: calc(100% + 8px); margin: 12px 0 0 -4px; min-height: 42px; padding: 0 4px; border: 0; border-radius: 8px; background: none; color: var(--accent); text-align: left; font-weight: 500; }
  .nav-row:hover { background: var(--hover); }
  .nav-icon { width: 34px; height: 34px; border-radius: 50%; display: grid; place-items: center; background: color-mix(in srgb, var(--accent) 14%, transparent); }
  .nav-icon :global(.kind) { margin: 0; color: var(--accent); }
  .nav-text { flex: 1; }
  .chevron { color: var(--meta); font-size: 1.3em; line-height: 1; }
  .group-fields { margin-top: 14px; padding: 14px; border: 1px solid var(--border); border-radius: 12px; }
  label { font-weight: 600; font-size: 0.93em; }
  .group-fields > label:first-child { display: block; margin-bottom: 6px; }
  .toggle { display: flex; align-items: center; gap: 8px; margin-top: 12px; font-weight: 500; cursor: pointer; width: fit-content; }
  .toggle input { width: 16px; height: 16px; margin: 0; accent-color: var(--brand); }
  .hint { margin: 4px 0 0; color: var(--meta); font-size: 0.85em; }
  .list-head { display: flex; align-items: baseline; justify-content: space-between; margin: 18px 0 6px; }
  h3 { margin: 0; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  .selected-count { color: var(--accent); font-size: 0.85em; font-weight: 600; }
  .error-text { margin: 10px 0 0; }
  footer { display: flex; justify-content: flex-end; gap: 8px; padding: 12px 20px; border-top: 1px solid var(--border); }
</style>
