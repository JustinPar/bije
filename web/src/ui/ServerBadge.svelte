<script lang="ts">
  // The server's badge (spec 2026-12-27, « La pastille d'un serveur »): its icon, else its short name's first letter on
  // its colour. Decorative: the name always stands next to it.
  import type { ServerInfo } from '../lib/api/types'
  import { serverBadge } from '../lib/logic/serverInfo'

  let { info, size = 32, address = location.origin }: { info: ServerInfo; size?: number; address?: string } = $props()
  let failedUrl: string | null = $state(null)
  const badge = $derived(serverBadge(info, address))
  const letter = $derived(serverBadge({ ...info, icon_url: null }, address))
</script>

<span class="badge" style:width="{size}px" style:height="{size}px" style:font-size="{Math.round(size * 0.48)}px" aria-hidden="true" data-testid="server-badge">
  {#if badge.kind === 'image' && failedUrl !== badge.url}
    <img src={badge.url} alt="" onerror={() => (failedUrl = badge.kind === 'image' ? badge.url : null)} />
  {:else if letter.kind === 'letter'}
    <span class="letter" style:background={letter.color}>{letter.letter}</span>
  {/if}
</span>

<style>
  .badge { flex: none; display: inline-grid; border-radius: 50%; overflow: hidden; }
  img { width: 100%; height: 100%; object-fit: cover; }
  .letter { display: grid; place-items: center; color: #fff; font-weight: 700; line-height: 1; }
</style>
