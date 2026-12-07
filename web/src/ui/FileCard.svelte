<script lang="ts">
  import type { MessageFile } from '../lib/api/types'
  import { fileDetails, shortFileName } from '../lib/logic/file'

  // The card of a file message: a document icon, the name (two lines at most), « PDF · 1,2 Mo ». Sent, it
  // is a link that downloads the file under its name (`GET /media/{id}`, the session cookie goes with it);
  // still in the outbox (no media id yet), it only shows. `onDownload`: the link was clicked (« Déjà enregistré »).
  let { mediaId, file, onDownload }: { mediaId: string | null; file: MessageFile; onDownload?: () => void } = $props()

  const details = $derived(fileDetails(file.name, file.size))
</script>

{#snippet content()}
  <svg class="doc" viewBox="0 0 24 24" width="30" height="30" aria-hidden="true"><path fill="currentColor" d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8l-6-6zm2 16H8v-2h8v2zm0-4H8v-2h8v2zm-3-5V3.5L18.5 9H13z"/></svg>
  <span class="text">
    <span class="name">{shortFileName(file.name)}</span>
    <span class="details">{details}</span>
  </span>
{/snippet}

{#if mediaId}
  <a class="file" href="/media/{mediaId}" download={file.name} title="Télécharger {file.name}" aria-label="{file.name}, {details}" onclick={() => onDownload?.()} data-testid="file-card">
    {@render content()}
  </a>
{:else}
  <div class="file" title={file.name} data-testid="file-card">{@render content()}</div>
{/if}

<style>
  /* On the surface the bubble sets (--card-surface), like the link card. */
  .file {
    --tint: color-mix(in srgb, currentColor 9%, transparent);
    display: flex; align-items: center; gap: 10px; min-width: min(220px, 60vw); max-width: 300px; margin: 2px -4px 0;
    padding: 8px 10px; border-radius: 12px; background: var(--card-surface, var(--tint)); color: inherit; text-decoration: none;
  }
  a.file { transition: background-color 120ms, background-image 120ms; }
  a.file:hover { background-image: linear-gradient(color-mix(in srgb, currentColor 6%, transparent) 0 0); }
  a.file:focus-visible { outline: 2px solid currentColor; outline-offset: 2px; }
  .doc { flex: none; opacity: 0.85; }
  .text { display: grid; gap: 2px; min-width: 0; }
  .name {
    font-size: 0.93em; font-weight: 600; line-height: 1.3; overflow: hidden; overflow-wrap: anywhere;
    display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2;
  }
  .details { font-size: 0.8em; opacity: 0.75; }
</style>
