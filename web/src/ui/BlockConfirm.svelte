<script lang="ts">
  // « Bloquer <nom> ? » (#3): blocking from the menu of a message or the infos is confirmed first. Escape or the
  // backdrop cancels; the focus goes to « Annuler ».
  import { onMount } from 'svelte'
  import { blockConfirmation } from '../lib/logic/blocking'

  let { name, onConfirm, onCancel }: { name: string; onConfirm: () => void; onCancel: () => void } = $props()
  const box = $derived(blockConfirmation(name))
  let cancelButton: HTMLButtonElement

  onMount(() => cancelButton.focus())

  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    event.preventDefault()
    event.stopPropagation()
    onCancel()
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions (Escape on the dialog itself; the buttons are the actions) -->
<div class="confirm-backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onCancel()} onkeydown={key}>
  <div class="confirm" role="alertdialog" aria-modal="true" aria-labelledby="block-confirm-title" aria-describedby="block-confirm-message" data-testid="block-confirm">
    <p id="block-confirm-title" class="confirm-title">{box.title}</p>
    <p id="block-confirm-message">{box.message}</p>
    <div class="confirm-actions">
      <button type="button" class="button-plain" bind:this={cancelButton} onclick={onCancel}>{box.cancel}</button>
      <button type="button" class="button-primary danger" onclick={onConfirm} data-testid="block-confirm-ok">{box.confirm}</button>
    </div>
  </div>
</div>

<style>
  .confirm-backdrop { position: fixed; inset: 0; z-index: 40; background: rgb(0 0 0 / 0.2); display: grid; place-items: center; padding: 16px; }
  .confirm { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); padding: 18px; width: min(380px, 100%); border: 1px solid var(--border); }
  .confirm p { margin: 0 0 8px; }
  .confirm-title { font-weight: 700; }
  .confirm-actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 14px; }
  .danger { background: var(--failure); }
</style>
