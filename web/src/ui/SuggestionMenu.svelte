<script lang="ts" generics="T">
  import type { Snippet } from 'svelte'
  import { VISIBLE_SUGGESTIONS } from '../lib/logic/mentions'

  // A menu the composer opens above itself while a trigger is typed (« @ » mentions, « : » emojis next).
  // It draws the rows and the selected one; the keys stay in the field (`suggestionMenu.ts`).
  let {
    id, items, selected, label, testid, row, rowLabel, onSelect, onPick, rowHeight = 34,
  }: {
    /** Prefix of the rows' ids, for the field's `aria-activedescendant`. */
    id: string
    items: T[]
    /** The highlighted row (Tab or Entrée would take it). */
    selected: number
    label: string
    testid?: string
    row: Snippet<[T]>
    /** The row's accessible name. */
    rowLabel: (item: T) => string
    /** The mouse moved over a row. */
    onSelect: (index: number) => void
    onPick: (item: T) => void
    /** The rows' least height in pixels (two lines for the « / » commands). */
    rowHeight?: number
  } = $props()

  let list: HTMLUListElement | undefined = $state()
  // Past VISIBLE_SUGGESTIONS rows the list scrolls: the arrows keep the selected row in sight.
  $effect(() => {
    // `?.()`: jsdom (the tests) has no scrollIntoView.
    list?.querySelector(`[id="${id}-${selected}"]`)?.scrollIntoView?.({ block: 'nearest' })
  })
</script>

<ul class="suggestions" {id} role="listbox" aria-label={label} data-testid={testid} bind:this={list}
  style="--visible-rows: {VISIBLE_SUGGESTIONS}; --row-height: {rowHeight}px">
  {#each items as item, index (index)}
    <!-- The field keeps the focus and the keys (arrows, Tab, Entrée): a row is only clicked. -->
    <!-- svelte-ignore a11y_click_events_have_key_events -->
    <li id="{id}-{index}" role="option" aria-selected={index === selected} aria-label={rowLabel(item)}
      class:selected={index === selected}
      onpointermove={() => index !== selected && onSelect(index)}
      onmousedown={(event) => event.preventDefault()}
      onclick={() => onPick(item)}>
      {@render row(item)}
    </li>
  {/each}
</ul>

<style>
  .suggestions { position: absolute; bottom: 100%; left: 52px; z-index: 4; margin: 0 0 4px; padding: 4px; list-style: none; background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow); min-width: 180px; max-width: calc(100% - 64px); max-height: calc(var(--visible-rows) * var(--row-height) + 8px); overflow-y: auto; }
  li { display: flex; min-height: var(--row-height); box-sizing: border-box; align-items: center; gap: 8px; padding: 6px 10px; border-radius: 6px; cursor: pointer; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  li.selected { background: var(--selected); }
</style>
