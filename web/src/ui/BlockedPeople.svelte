<script lang="ts">
  // Réglages → « Personnes bloquées » (#3): the people I blocked, oldest first, each with « Débloquer ».
  import type { Session } from '../lib/session.svelte'
  import { BLOCK_TEXT, blockError } from '../lib/logic/blocking'
  import { TERMS_TEXT } from '../lib/logic/report'
  import Avatar from './Avatar.svelte'

  let { session }: { session: Session } = $props()
  let busy = $state<string | null>(null)
  let error = $state('')
  const people = $derived([...session.blocked].map((id) => ({ id, user: session.data.users[id] })))

  async function unblock(id: string) {
    busy = id
    error = ''
    try {
      await session.setBlocked(id, false)
    } catch (e) {
      error = blockError(e, false)
    } finally {
      busy = null
    }
  }
</script>

<section data-testid="blocked-people">
  <h3>{BLOCK_TEXT.blockedPeople}</h3>
  {#if people.length === 0}
    <p class="hint">{BLOCK_TEXT.noneBlocked}</p>
  {:else}
    <ul>
      {#each people as person (person.id)}
        {@const name = person.user?.display_name ?? BLOCK_TEXT.unknownPerson}
        <li>
          <Avatar {name} mediaId={person.user?.avatar_media_id ?? null} size={30} />
          <span class="name">{name}</span>
          <button type="button" class="button-plain" onclick={() => unblock(person.id)} disabled={busy !== null} data-testid="unblock-{person.id}">{BLOCK_TEXT.unblock}</button>
        </li>
      {/each}
    </ul>
  {/if}
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
  <p class="hint">{BLOCK_TEXT.blockedHint} <a href={TERMS_TEXT.url} target="_blank" rel="noopener">{TERMS_TEXT.title}</a></p>
</section>

<style>
  h3 { margin: 0 0 10px; font-size: 1em; }
  ul { list-style: none; margin: 0 0 8px; padding: 0; display: grid; gap: 6px; }
  li { display: flex; align-items: center; gap: 10px; }
  .name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .hint { margin: 0; color: var(--meta); font-size: 0.85em; }
</style>
