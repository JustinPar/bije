<script lang="ts">
  // A row of the Bijoux tab (docs/superpowers/specs/2026-10-20-bijoux-design.md, « L'onglet Bijoux »), also the rows of
  // a conversation's « Bijoux » in its infos (spec 2026-11-20): the banner's thumbnail with its date pill, the name,
  // « Samedi, 21 h · 8 participent » and my state as a tag.
  import type { Bijou } from '../lib/api/types'
  import { rowLabel, tag, tagTone } from '../lib/logic/bijou'
  import BijouBanner from './BijouBanner.svelte'

  let { bijou, now, past, selected = false, onSelect }: {
    bijou: Bijou
    now: Date
    /** Over: the thumbnail dimmed, no « À répondre ». */
    past: boolean
    selected?: boolean
    onSelect: (id: string) => void
  } = $props()

  const cancelled = $derived(bijou.cancelled_at !== null)
  const label = $derived(tag(bijou.my_status, cancelled, past))
</script>

<button type="button" class="row" class:selected class:past onclick={() => onSelect(bijou.id)} data-testid="bijou-row">
  <BijouBanner banner={bijou.banner} startsAt={bijou.starts_at} seed={bijou.id} variant="thumb" />
  <span class="text">
    <span class="name">{bijou.title}</span>
    <span class="sub">
      <span class="when">{rowLabel(bijou.starts_at, bijou.counts.going, now)}</span>
      {#if label}<span class="tag {tagTone(bijou.my_status, cancelled)}" class:struck={cancelled}>{label}</span>{/if}
    </span>
  </span>
</button>

<style>
  .row { width: 100%; display: flex; align-items: center; gap: 12px; padding: 9px 8px 9px 12px; border: 0; border-radius: 10px; background: none; text-align: left; }
  .row:hover { background: var(--hover); }
  .row.selected { background: var(--selected); }
  .row.past :global(.banner) { opacity: 0.6; }
  .text { min-width: 0; display: grid; gap: 3px; }
  .name { font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .sub { display: flex; flex-wrap: wrap; align-items: center; gap: 3px 6px; min-width: 0; font-size: 0.85em; color: var(--meta); }
  .when { white-space: nowrap; }
  .tag { flex: none; font-size: 0.92em; font-weight: 600; padding: 1px 6px; border-radius: 6px; }
  .tag.invite { color: var(--invite-pink); background: color-mix(in srgb, var(--invite-pink) 15%, transparent); }
  .tag.going { color: var(--going-green); background: color-mix(in srgb, var(--going-green) 15%, transparent); }
  .tag.neutral { color: var(--tag-neutral); background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); }
  .tag.struck { text-decoration: line-through; }
</style>
