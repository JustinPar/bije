<script lang="ts">
  // « Qui a lu » (docs/superpowers/specs/2026-10-14-read-by-design.md), opened from the message's menu:
  // « Lu (n) » then « Pas encore lu (n) », following the reads live. The caller closes it when the message goes.
  import { onMount } from 'svelte'
  import type { Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { readBy, readByMembers } from '../lib/logic/reads'
  import Avatar from './Avatar.svelte'
  import { memberNameIn } from '../lib/logic/memberName'

  let { session, message, onClose }: { session: Session; message: Message; onClose: () => void } = $props()

  const lists = $derived(
    readBy(message, readByMembers(session.data.members[message.conversation_id] ?? {}, session.data.users), session.me.id),
  )
  /** An empty list has no section; both empty, the audience was nobody. */
  const sections = $derived(
    [
      { id: 'read', title: `Lu (${lists.read.length})`, people: lists.read },
      { id: 'unread', title: `Pas encore lu (${lists.unread.length})`, people: lists.unread },
    ].filter((s) => s.people.length > 0),
  )

  let panel: HTMLElement
  onMount(() => panel.focus())

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="read-by-title" tabindex="-1" bind:this={panel}>
    <header>
      <h2 id="read-by-title">Qui a lu</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      {#each sections as section (section.id)}
        <section aria-label={section.title}>
          <h3>{section.title}</h3>
          <ul>
            {#each section.people as person (person.user_id)}
              <li>
                <Avatar name={person.display_name} mediaId={person.avatar_media_id} size={32} />
                <span class="name">{person.user_id === session.me.id ? 'Toi' : memberNameIn(session.data, message.conversation_id, person.user_id, person.display_name).text}</span>
              </li>
            {/each}
          </ul>
        </section>
      {:else}
        <p class="empty">Personne d’autre n’était dans la conversation quand ce message a été envoyé.</p>
      {/each}
    </div>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(420px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  .panel:focus { outline: none; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 16px 20px 20px; display: grid; gap: 14px; }
  h3 { margin: 0 0 6px; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  ul { list-style: none; margin: 0; padding: 0; }
  li { display: flex; align-items: center; gap: 10px; min-height: 44px; padding: 0 4px; }
  .name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .empty { margin: 0; color: var(--meta); line-height: 1.45; }
</style>
