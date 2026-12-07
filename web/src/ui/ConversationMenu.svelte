<script lang="ts">
  // The menu of a conversation of the list, opened by a right click (or the menu key) on the row or by
  // its « ⋯ » button: « Marquer comme non lu » or « Marquer comme lu », the swipe of the phones.
  // Same look and keys as MessageMenu; closed, the focus goes back to what opened it.
  import { onMount } from 'svelte'

  let { x, y, label, items, onClose }: {
    x: number
    y: number
    /** For screen readers: « Actions pour Famille ». */
    label: string
    items: { title: string; testId: string; run: () => void }[]
    onClose: () => void
  } = $props()

  let menu: HTMLElement
  let left = $state(0)
  let top = $state(0)

  onMount(() => {
    const active = document.activeElement
    const opener = active instanceof HTMLElement && active !== document.body ? active : null
    const element = menu
    // Kept inside the window: opened near the right or bottom edge, it opens towards the left or top.
    const { width, height } = element.getBoundingClientRect()
    left = Math.max(8, Math.min(x, window.innerWidth - width - 8))
    top = Math.max(8, Math.min(y, window.innerHeight - height - 8))
    // The first item takes the focus: Entrée runs it, the arrows walk the others.
    element.querySelector<HTMLElement>('[role="menuitem"]')?.focus()
    return () => {
      const now = document.activeElement
      if (!now || now === document.body || element.contains(now)) opener?.focus({ preventScroll: true })
    }
  })

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.preventDefault()
      onClose()
      return
    }
    // Tab leaves the menu: the focus goes back to the row first, then moves on from there.
    if (event.key === 'Tab') {
      onClose()
      return
    }
    if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return
    event.preventDefault()
    const all = [...menu.querySelectorAll<HTMLElement>('[role="menuitem"]')]
    const index = all.indexOf(document.activeElement as HTMLElement)
    const down = event.key === 'ArrowDown'
    const next = index < 0 ? (down ? 0 : all.length - 1) : down ? index + 1 : index - 1
    all[(next + all.length) % all.length]?.focus()
  }

  function run(action: () => void) {
    onClose()
    action()
  }
</script>

<svelte:window onkeydown={key} onresize={onClose} onblur={onClose} />

<div class="backdrop" role="presentation" onclick={onClose} oncontextmenu={(e) => { e.preventDefault(); onClose() }}></div>
<div class="menu" role="menu" tabindex="-1" aria-label={label} bind:this={menu} style:left="{left}px" style:top="{top}px">
  {#each items as item (item.testId)}
    <button role="menuitem" onclick={() => run(item.run)} data-testid={item.testId}>{item.title}</button>
  {/each}
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 30; }
  .menu:focus { outline: none; }
  .menu { position: fixed; z-index: 31; min-width: 220px; background: var(--bg); border: 1px solid var(--border); border-radius: 12px; box-shadow: var(--shadow); padding: 6px; display: grid; }
  .menu button { text-align: left; border: 0; background: none; padding: 8px 10px; border-radius: 6px; }
  .menu button:hover, .menu button:focus-visible { background: var(--hover); outline: none; }
</style>
