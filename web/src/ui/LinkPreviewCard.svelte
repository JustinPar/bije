<script lang="ts">
  import type { LinkPreview } from '../lib/api/types'
  import { isWebUrl } from '../lib/logic/linkPreview'

  let { preview }: { preview: LinkPreview } = $props()

  // The server keys are always there but may be null; the host is the last resort for a name.
  const host = $derived.by(() => {
    try {
      return new URL(preview.url).hostname.replace(/^www\./, '')
    } catch {
      return preview.url
    }
  })
  const site = $derived(preview.site_name || host)
  const title = $derived(preview.title || host)
  // The image keeps its own shape, capped in height by the style; 1.91:1 (the usual og:image) otherwise.
  const ratio = $derived(preview.image_width && preview.image_height ? `${preview.image_width} / ${preview.image_height}` : '1.91 / 1')
  // A broken image leaves the text card, never an empty frame.
  let broken = $state(false)
  $effect(() => {
    void preview.image_media_id
    broken = false
  })
</script>

<!-- Only a web link opens: never `javascript:` or another scheme from a page's tags. -->
{#if isWebUrl(preview.url)}
<a class="card" href={preview.url} target="_blank" rel="noopener noreferrer" aria-label="Lien : {title}, {site}" data-testid="link-preview">
  {#if preview.image_media_id && !broken}
    <img src="/media/{preview.image_media_id}/thumb" alt="" loading="lazy" style:aspect-ratio={ratio} onerror={() => (broken = true)} />
  {/if}
  <span class="text">
    <span class="site">{site}</span>
    <span class="title">{title}</span>
    {#if preview.description}<span class="description">{preview.description}</span>{/if}
  </span>
</a>
{/if}

<style>
  /* The bubble sets its surface (--card-surface): raised on a received bubble, darker on mine, a tint of a custom style. */
  .card {
    --tint: color-mix(in srgb, currentColor 9%, transparent);
    /* Fills the bubble without widening it (the text's length never sets the width), and widens a short
       message's bubble to a readable card; capped like the 260 pt / 300 dp of the apps. */
    display: block; contain: inline-size; min-width: min(280px, 62vw); max-width: 360px; margin: 2px -4px 0;
    border-radius: 12px; overflow: hidden; background: var(--card-surface, var(--tint));
    color: inherit; text-decoration: none; transition: background-color 120ms, background-image 120ms;
  }
  .card:hover { background-image: linear-gradient(color-mix(in srgb, currentColor 6%, transparent) 0 0); }
  .card:focus-visible { outline: 2px solid currentColor; outline-offset: 2px; }
  img { display: block; width: 100%; max-height: 180px; object-fit: cover; background: var(--tint); }
  .text { display: grid; gap: 2px; padding: 8px 10px 9px; }
  .site, .title, .description { overflow: hidden; overflow-wrap: anywhere; }
  .site { font-size: 0.78em; opacity: 0.72; white-space: nowrap; text-overflow: ellipsis; }
  .title, .description { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2; }
  .title { font-size: 0.93em; font-weight: 600; line-height: 1.3; }
  .description { font-size: 0.85em; opacity: 0.78; line-height: 1.3; }
</style>
