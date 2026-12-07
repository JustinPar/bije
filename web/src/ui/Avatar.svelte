<script lang="ts">
  import { initials } from '../lib/logic/people'

  // `emoji`: a group's emoji without a photo (the contract's « Group emoji »), on the same tinted circle.
  let { name, mediaId = null, emoji = null, kind = 'person', size = 40 }:
    { name: string; mediaId?: string | null; emoji?: string | null; kind?: 'person' | 'group' | 'bot'; size?: number } = $props()
  let failed = $state(false)
</script>

<span class="avatar {kind}" style:width="{size}px" style:height="{size}px" style:font-size="{Math.round(size * 0.38)}px" aria-hidden="true">
  {#if kind === 'bot'}
    <svg viewBox="0 0 24 24" width="55%" height="55%"><path fill="currentColor" d="M12 2l1.9 5.6L19.5 9l-5.6 1.9L12 16.5l-1.9-5.6L4.5 9l5.6-1.4zM19 14l.9 2.6 2.6.9-2.6.9L19 21l-.9-2.6-2.6-.9 2.6-.9zM5 15l.7 1.8 1.8.7-1.8.7L5 20l-.7-1.8-1.8-.7 1.8-.7z"/></svg>
  {:else if mediaId && !failed}
    <img src="/media/{mediaId}/thumb" alt="" onerror={() => (failed = true)} />
  {:else if emoji}
    <span class="emoji" style:font-size="{Math.round(size * 0.55)}px">{emoji}</span>
  {:else if kind === 'group'}
    <svg viewBox="0 0 24 24" width="55%" height="55%"><path fill="currentColor" d="M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8zm7 0a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM9 13c-3.3 0-7 1.6-7 4v2h14v-2c0-2.4-3.7-4-7-4zm7 0c-.5 0-1 0-1.5.1 1.5.9 2.5 2.2 2.5 3.9v2h5v-2c0-2.3-3.4-4-6-4z"/></svg>
  {:else}
    {initials(name)}
  {/if}
</span>

<style>
  .avatar {
    flex: none; display: inline-grid; place-items: center; border-radius: 50%; overflow: hidden; font-weight: 600;
    color: var(--brand); background: color-mix(in srgb, var(--brand) 15%, transparent);
  }
  .avatar.bot { color: #fff; background: var(--brand-secondary); }
  img { width: 100%; height: 100%; object-fit: cover; }
  /* One line: the server accepts up to 16 characters, not only one emoji; the circle clips the rest. */
  .emoji { line-height: 1; font-weight: 400; white-space: nowrap; }
</style>
