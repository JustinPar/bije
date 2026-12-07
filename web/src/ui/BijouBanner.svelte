<script lang="ts">
  // A Bijou's banner: its photo, or a gradient chosen by its id (the brand's first), with the date pill
  // (« SAM » « 24 ») astride its bottom edge (`hero`, `card`) or on its corner (`thumb`, the list).
  import type { Banner } from '../lib/api/types'
  import { pill } from '../lib/logic/bijou'
  import { authorColorIndex } from '../lib/logic/people'

  let { banner, startsAt, seed, variant = 'card', showPill = true }: {
    banner: Banner | null
    startsAt: string
    seed: string
    variant?: 'hero' | 'card' | 'thumb'
    showPill?: boolean
  } = $props()

  const GRADIENTS = [
    'var(--brand-gradient)',
    'linear-gradient(135deg, #ff8a5c, #e8467c 55%, #7a3cff)',
    'linear-gradient(135deg, #40c9a2, #2a7de1)',
    'linear-gradient(135deg, #f7c948, #f0803c)',
  ]
  const gradient = $derived(GRADIENTS[authorColorIndex(seed) % GRADIENTS.length])
  const day = $derived(pill(startsAt))
  let failed = $state(false)
  const src = $derived(banner && !failed ? (variant === 'thumb' ? `/media/${banner.id}/thumb` : `/media/${banner.id}`) : null)
</script>

<div class="banner {variant}" style:background={gradient}>
  {#if src}<img {src} alt="" loading="lazy" onerror={() => (failed = true)} />{/if}
  {#if showPill}
    <span class="pill" aria-hidden="true"><span class="weekday">{day.weekday}</span><span class="day">{day.day}</span></span>
  {/if}
</div>

<style>
  .banner { position: relative; flex: none; }
  img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; border-radius: inherit; }
  .hero { height: 220px; }
  .card { height: 128px; }
  .thumb { width: 56px; height: 56px; border-radius: 12px; }
  .pill {
    position: absolute; display: grid; justify-items: center; background: var(--raised); color: var(--text);
    border-radius: 10px; box-shadow: 0 1px 4px rgb(0 0 0 / 0.28); line-height: 1; font-weight: 700;
  }
  .weekday { color: var(--invite-pink); letter-spacing: 0.04em; }
  .hero .pill { left: 24px; bottom: -26px; width: 58px; padding: 7px 0 8px; gap: 3px; }
  .hero .weekday { font-size: 12px; }
  .hero .day { font-size: 26px; }
  .card .pill { left: 12px; bottom: -20px; width: 46px; padding: 5px 0 6px; gap: 2px; }
  .card .weekday { font-size: 10px; }
  .card .day { font-size: 20px; }
  .thumb .pill { left: -5px; top: -5px; display: flex; gap: 3px; padding: 2px 5px; border-radius: 6px; font-size: 10px; }
  .thumb .weekday, .thumb .day { font-size: 10px; }
</style>
