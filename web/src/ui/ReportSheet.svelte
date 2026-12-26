<script lang="ts">
  // « Signaler » (#3): a reason, if I want, and « Bloquer aussi <nom> » for a person. The message goes to the server's
  // operator, who reviews it within 24 h; it stays shown here (hidden in a group once its author is blocked).
  import { onMount } from 'svelte'
  import type { Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { alsoBlockLabel, MAX_REPORT_REASON, reasonLength, REPORT_TEXT, reportError, reportReason } from '../lib/logic/report'
  import { blockError } from '../lib/logic/blocking'

  let { session, message, authorName, blockable, onDone, onClose }: {
    session: Session
    message: Message
    authorName: string
    /** The author is a person I may block: « Bloquer aussi … » is offered. */
    blockable: boolean
    /** Reported; the text to confirm with (a failed block is said there too). */
    onDone: (notice: string) => void
    onClose: () => void
  } = $props()

  let reason = $state('')
  let alsoBlock = $state(false)
  let busy = $state(false)
  let error: string | null = $state(null)
  let field: HTMLTextAreaElement
  const length = $derived(reasonLength(reason))
  const tooLong = $derived(length > MAX_REPORT_REASON)

  onMount(() => field.focus())

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    if (busy || tooLong) return
    busy = true
    error = null
    try {
      await session.reportMessage(message.id, reportReason(reason))
    } catch (e) {
      error = reportError(e)
      busy = false
      return
    }
    let notice: string = REPORT_TEXT.done
    if (alsoBlock && blockable) {
      try {
        await session.setBlocked(message.author_id, true)
      } catch (e) {
        notice = `${notice} ${blockError(e, true)}`
      }
    }
    busy = false
    onDone(notice)
  }

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape' && !busy) {
      event.preventDefault()
      onClose()
    }
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && !busy && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="report-title" data-testid="report-sheet">
    <form onsubmit={submit}>
      <h2 id="report-title">{REPORT_TEXT.title}</h2>
      <p class="intro">{REPORT_TEXT.intro}</p>
      <div class="field-head">
        <label for="report-reason">{REPORT_TEXT.reason}</label>
        <span class="counter" class:over={tooLong}>{length}/{MAX_REPORT_REASON}</span>
      </div>
      <textarea id="report-reason" class="field" rows="3" bind:this={field} bind:value={reason} placeholder={REPORT_TEXT.placeholder}
        aria-invalid={tooLong} data-testid="report-reason"></textarea>
      {#if blockable}
        <label class="check"><input type="checkbox" bind:checked={alsoBlock} data-testid="report-block" /> {alsoBlockLabel(authorName)}</label>
      {/if}
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
      <div class="buttons">
        <button type="button" class="button-plain" onclick={onClose} disabled={busy}>{REPORT_TEXT.cancel}</button>
        <button type="submit" class="button-primary" disabled={busy || tooLong} data-testid="report-send">{REPORT_TEXT.send}</button>
      </div>
    </form>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 35; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(440px, 100%); padding: 20px; }
  form { display: grid; gap: 10px; }
  h2 { margin: 0; font-size: 1.1em; }
  .intro { margin: 0; color: var(--meta); font-size: 0.93em; }
  .field-head { display: flex; justify-content: space-between; align-items: baseline; font-size: 0.93em; color: var(--meta); }
  .counter { font-variant-numeric: tabular-nums; }
  .counter.over { color: var(--failure); }
  textarea { resize: vertical; font: inherit; }
  .check { display: flex; align-items: center; gap: 8px; }
  .buttons { display: flex; justify-content: flex-end; gap: 8px; }
</style>
