<script lang="ts">
  // The king's crown (« Reaction stats and the conversation king »): 👑 above an avatar, as in the apps.
  import type { Snippet } from 'svelte'

  let { king, size, children }: { king: boolean; size: number; children: Snippet } = $props()
</script>

<span class="crowned" style:--size="{size}px">
  {@render children()}
  {#if king}<span class="crown" role="img" aria-label="Roi de la conversation" title="Roi de la conversation">👑</span>{/if}
</span>

<style>
  .crowned { position: relative; display: inline-flex; flex: none; }
  .crown {
    position: absolute; left: 50%; top: 0; transform: translate(-50%, -80%) rotate(-10deg);
    font-size: max(11px, calc(var(--size) * 0.4)); line-height: 1; pointer-events: none;
    filter: drop-shadow(0 1px 1px rgb(0 0 0 / 0.25));
  }
</style>
