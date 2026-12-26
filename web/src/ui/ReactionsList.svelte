<script lang="ts">
  // « Réactions »: who reacted to a message with what (port of the iPhone's ReactionsSheet). Opened by a long
  // press or a right click on a chip (a click reacts like it), and by a click on a chip of a message that takes
  // no reaction. « Toutes 5 · 👍 3 · ❤️ 2 », then avatar, name and emoji per reaction, mine first: a click on
  // one of mine removes it. Follows the reactions live and closes once none is left.
  import { onMount } from 'svelte'
  import type { Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { reactionChips, reactionEntries, reactionFilters } from '../lib/logic/reactions'
  import { memberNameIn } from '../lib/logic/memberName'
  import Avatar from './Avatar.svelte'
  import { visibleReactions } from '../lib/logic/blocking'

  let { session, message, onClose }: { session: Session; message: Message; onClose: () => void } = $props()

  /** Without the reactions of the people I blocked (#3). */
  const reactions = $derived(visibleReactions(session.data.reactions[message.id] ?? [], session.blocked))
  const filters = $derived(reactionFilters(reactionChips(reactions, session.me.id)))
  /** null: « Toutes ». */
  let selected = $state<string | null>(null)
  const entries = $derived(reactionEntries(reactions, session.me.id, selected))

  // My only reaction with the filtered emoji removed: back to « Toutes »; none left: closed.
  $effect(() => {
    if (reactions.length === 0) onClose()
    else if (selected !== null && !reactions.some((r) => r.emoji === selected)) selected = null
  })

  const nameOf = (userId: string) =>
    userId === session.me.id ? 'Toi' : memberNameIn(session.data, message.conversation_id, userId, 'Ancien membre').text

  let panel: HTMLElement
  onMount(() => panel.focus())

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="reactions-title" tabindex="-1" bind:this={panel}>
    <header>
      <h2 id="reactions-title">Réactions</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="filters" role="group" aria-label="Filtrer par emoji">
      {#each filters as filter (filter.emoji ?? '')}
        <button class="filter" class:on={filter.emoji === selected} aria-pressed={filter.emoji === selected}
          onclick={() => (selected = filter.emoji)}>{filter.emoji ?? 'Toutes'} {filter.count}</button>
      {/each}
    </div>
    <ul>
      {#each entries as entry (`${entry.userId}|${entry.emoji}`)}
        {@const user = session.data.users[entry.userId]}
        <li>
          {#if entry.isMine}
            <button class="entry" onclick={() => session.toggleReaction(message.id, entry.emoji)} aria-label="Toi, {entry.emoji} : retirer">
              <Avatar name={user?.display_name ?? session.me.display_name} mediaId={user?.avatar_media_id ?? null} size={32} />
              <span class="who"><span class="name">Toi</span><span class="hint">Clique pour retirer</span></span>
              <span class="emoji">{entry.emoji}</span>
            </button>
          {:else}
            <div class="entry">
              <Avatar name={user?.display_name ?? '?'} mediaId={user?.avatar_media_id ?? null} kind={user?.kind === 'bot' ? 'bot' : 'person'} size={32} />
              <span class="who"><span class="name">{nameOf(entry.userId)}</span></span>
              <span class="emoji">{entry.emoji}</span>
            </div>
          {/if}
        </li>
      {/each}
    </ul>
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
  .filters { display: flex; gap: 6px; overflow-x: auto; padding: 10px 20px; border-bottom: 1px solid var(--border); }
  .filter { flex: none; border: 1px solid var(--border); background: var(--bg); border-radius: 16px; padding: 4px 12px; min-height: 32px; color: inherit; white-space: nowrap; }
  .filter:hover { background: var(--hover); }
  .filter.on { border-color: var(--brand); background: color-mix(in srgb, var(--brand) 12%, var(--bg)); font-weight: 600; }
  ul { list-style: none; margin: 0; padding: 8px 16px 16px; overflow-y: auto; }
  .entry { display: flex; align-items: center; gap: 10px; min-height: 48px; padding: 0 4px; width: 100%; }
  button.entry { border: 0; background: none; color: inherit; text-align: left; border-radius: 10px; font: inherit; }
  button.entry:hover { background: var(--hover); }
  .who { flex: 1; min-width: 0; display: grid; }
  .name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .hint { font-size: 0.8em; color: var(--meta); }
  .emoji { font-size: 1.4em; }
</style>
