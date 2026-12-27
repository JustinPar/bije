<script lang="ts">
  // The menu of a message (#23), opened by a right click, a long press or the « ⋯ » button:
  // the quick reactions and « + », then Répondre, Copier, Traduire (or Masquer la traduction), Qui a lu, Voir qui a réagi, Enregistrer la photo (or le fichier),
  // Modifier, Supprimer, then Signaler and Bloquer (or Débloquer) its author (#3).
  import { onMount } from 'svelte'
  import type { MenuActions } from '../lib/logic/menu'
  import { TRANSLATION_TEXT } from '../lib/logic/privateTranslation'
  import { REPORT_TEXT } from '../lib/logic/report'

  let {
    x, y, actions, quick, mine, gif = false, hasReactions = false, onReact, onMore, onReply, onCopy, onReadBy, onReactions, onSave, onSaveFile, onEdit, onDelete, onClosePoll, onTranslate, onTranslateTo, onHideTranslation, block = null, onReport = () => {}, onBlock = () => {}, onClose,
  }: {
    x: number
    y: number
    actions: MenuActions
    quick: string[]
    /** The quick emojis I already put on this message: highlighted, a click removes them. */
    mine: Set<string>
    /** The message is a GIF (#13): « Enregistrer le GIF ». */
    gif?: boolean
    /** The message has reactions: « Voir qui a réagi » (also a long press or a right click on its chips). */
    hasReactions?: boolean
    onReact: (emoji: string) => void
    onMore: () => void
    onReply: () => void
    onCopy: () => void
    onReadBy: () => void
    onReactions: () => void
    onSave: () => void
    onSaveFile: () => void
    onEdit: () => void
    /** « Terminer le sondage ». */
    onClosePoll: () => void
    /** « 🌐 Traduire »: into the browser's language, for me alone. */
    onTranslate: () => void
    /** « 🌐 Traduire en… »: the language chosen from the server's list. */
    onTranslateTo: () => void
    /** « Masquer la traduction ». */
    onHideTranslation: () => void
    onDelete: () => void
    /** « Bloquer Max » or « Débloquer Max »: the author is a person I may block; null otherwise. */
    block?: string | null
    onReport?: () => void
    onBlock?: () => void
    onClose: () => void
  } = $props()

  let menu: HTMLElement
  let left = $state(0)
  let top = $state(0)

  onMount(() => {
    // Kept inside the window: opened near the right or bottom edge, it opens towards the left or top.
    const { width, height } = menu.getBoundingClientRect()
    left = Math.max(8, Math.min(x, window.innerWidth - width - 8))
    top = Math.max(8, Math.min(y, window.innerHeight - height - 8))
    // The menu itself takes the focus (no item looks chosen); the arrows then walk the items.
    menu.focus()
  })

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') {
      event.preventDefault()
      onClose()
      return
    }
    if (event.key !== 'ArrowDown' && event.key !== 'ArrowUp') return
    event.preventDefault()
    const items = [...menu.querySelectorAll<HTMLElement>('[role="menuitem"]')]
    const index = items.indexOf(document.activeElement as HTMLElement)
    const down = event.key === 'ArrowDown'
    const next = index < 0 ? (down ? 0 : items.length - 1) : down ? index + 1 : index - 1
    items[(next + items.length) % items.length]?.focus()
  }

  function run(action: () => void) {
    onClose()
    action()
  }
</script>

<svelte:window onkeydown={key} onresize={onClose} onblur={onClose} />

<div class="backdrop" role="presentation" onclick={onClose} oncontextmenu={(e) => { e.preventDefault(); onClose() }}></div>
<div class="menu" role="menu" tabindex="-1" aria-label="Actions sur le message" bind:this={menu} style:left="{left}px" style:top="{top}px">
  {#if actions.react}
    <div class="reactions" role="group" aria-label="Réagir">
      {#each quick as emoji (emoji)}
        <button role="menuitem" class:on={mine.has(emoji)} onclick={() => run(() => onReact(emoji))} title={mine.has(emoji) ? `Retirer ${emoji}` : `Réagir ${emoji}`} aria-label={mine.has(emoji) ? `Retirer ${emoji}` : `Réagir ${emoji}`}>{emoji}</button>
      {/each}
      <button role="menuitem" class="more" onclick={() => run(onMore)} title="Autre emoji" aria-label="Autre emoji">+</button>
    </div>
  {/if}
  <div class="items">
    {#if actions.reply}<button role="menuitem" onclick={() => run(onReply)}>Répondre</button>{/if}
    {#if actions.copy}<button role="menuitem" onclick={() => run(onCopy)}>Copier</button>{/if}
    {#if actions.translate}
      <button role="menuitem" onclick={() => run(onTranslate)}>{TRANSLATION_TEXT.translate}</button>
      <button role="menuitem" onclick={() => run(onTranslateTo)}>{TRANSLATION_TEXT.translateTo}</button>
    {/if}
    {#if actions.hideTranslation}<button role="menuitem" onclick={() => run(onHideTranslation)}>{TRANSLATION_TEXT.hide}</button>{/if}
    {#if actions.readBy}<button role="menuitem" onclick={() => run(onReadBy)}>Qui a lu</button>{/if}
    {#if hasReactions}<button role="menuitem" onclick={() => run(onReactions)}>Voir qui a réagi</button>{/if}
    {#if actions.save}<button role="menuitem" onclick={() => run(onSave)}>{gif ? 'Enregistrer le GIF' : 'Enregistrer la photo'}</button>{/if}
    {#if actions.saveFile}<button role="menuitem" onclick={() => run(onSaveFile)}>Enregistrer le fichier</button>{/if}
    {#if actions.closePoll}<button role="menuitem" onclick={() => run(onClosePoll)}>Terminer le sondage</button>{/if}
    {#if actions.edit}<button role="menuitem" onclick={() => run(onEdit)}>Modifier</button>{/if}
    {#if actions.delete}<button role="menuitem" class="danger" onclick={() => run(onDelete)}>Supprimer</button>{/if}
    {#if actions.report}<button role="menuitem" class="danger" onclick={() => run(onReport)} data-testid="menu-report">{REPORT_TEXT.menu}</button>{/if}
    {#if block}<button role="menuitem" class="danger" onclick={() => run(onBlock)} data-testid="menu-block">{block}</button>{/if}
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 30; }
  .menu:focus { outline: none; }
  .menu { position: fixed; z-index: 31; min-width: 220px; background: var(--bg); border: 1px solid var(--border); border-radius: 12px; box-shadow: var(--shadow); padding: 6px; display: grid; gap: 4px; }
  .reactions { display: flex; gap: 2px; padding-bottom: 6px; border-bottom: 1px solid var(--border); }
  .reactions button { border: 0; background: none; border-radius: 50%; width: 34px; height: 34px; font-size: 1.25em; display: grid; place-items: center; }
  .reactions button:hover, .reactions button:focus-visible { background: var(--hover); outline: none; }
  .reactions button.on { background: color-mix(in srgb, var(--brand) 18%, var(--bg)); }
  .reactions .more { color: var(--meta); font-size: 1.4em; border: 1px solid var(--border); }
  .items { display: grid; }
  .items button { text-align: left; border: 0; background: none; padding: 8px 10px; border-radius: 6px; }
  .items button:hover, .items button:focus-visible { background: var(--hover); outline: none; }
  .danger { color: var(--failure); }
</style>
