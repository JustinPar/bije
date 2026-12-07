<script lang="ts">
  // « Déjà enregistrée »: a white download arrow on a dark translucent disc, readable on any photo. Over a picture it
  // sits in the top right corner of the nearest positioned parent; `inline` keeps it in the flow (a file row).
  let { label, inline = false }: { label: string; inline?: boolean } = $props()
</script>

<span class="saved" class:inline role="img" aria-label={label} title={label} data-testid="saved-badge">
  <svg viewBox="0 0 24 24" width="12" height="12" aria-hidden="true"><path d="M12 4v11m0 0-4.5-4.5M12 15l4.5-4.5M5 20h14" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" /></svg>
</span>

<style>
  .saved { position: absolute; top: 6px; right: 6px; width: 22px; height: 22px; border-radius: 50%; display: grid; place-items: center;
    background: rgb(0 0 0 / 0.55); color: #fff; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.35); pointer-events: none; }
  .saved.inline { position: static; flex: none; }
</style>
