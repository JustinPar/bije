<script lang="ts">
  // « Groupes publics » beside the pencil (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md):
  // opens the list. A red dot, no number, while a group became public since my last visit of the list.
  let { hasNew, onclick }: { hasNew: boolean; onclick: () => void } = $props()
</script>

<button class="public-groups-button" {onclick} title="Groupes publics" aria-label={hasNew ? 'Groupes publics, nouveaux groupes' : 'Groupes publics'}
  aria-haspopup="dialog" data-testid="public-groups-button">
  <svg viewBox="0 0 24 24" width="21" height="21" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round">
    <circle cx="12" cy="8" r="3" />
    <path d="M6.5 19v-.5A4.5 4.5 0 0 1 11 14h2a4.5 4.5 0 0 1 4.5 4.5v.5" />
    <path d="M5.6 6.6a2.4 2.4 0 0 0 .4 4.7M2.5 18v-.3A3.5 3.5 0 0 1 5 14.3" />
    <path d="M18.4 6.6a2.4 2.4 0 0 1-.4 4.7M21.5 18v-.3A3.5 3.5 0 0 0 19 14.3" />
  </svg>
  {#if hasNew}<span class="dot" aria-hidden="true" data-testid="public-groups-dot"></span>{/if}
</button>

<style>
  .public-groups-button { position: relative; width: 32px; height: 32px; border: 0; border-radius: 8px; background: none; color: var(--accent); display: grid; place-items: center; padding: 0; }
  .public-groups-button:hover { background: var(--hover); }
  /* At the icon's top-trailing corner, ringed with the bar's colour so that it reads on top of the icon. */
  .dot { position: absolute; top: 3px; right: 3px; width: 9px; height: 9px; border-radius: 50%; background: var(--new-dot); box-shadow: 0 0 0 2px var(--sidebar); }
  .public-groups-button:hover .dot { box-shadow: 0 0 0 2px var(--hover); }
</style>
