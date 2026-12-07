<script lang="ts">
  // « Sondage » of the « + » menu (docs/superpowers/specs/2026-10-17-polls-design.md): question, 2 to 10
  // answers, the creator's choices, an optional closing date.
  import { untrack } from 'svelte'
  import type { NewPoll } from '../lib/api/types'
  import { closeDateIsValid, closePresets, MAX_OPTION_CHARS, MAX_OPTIONS, MAX_QUESTION_CHARS, validatePoll } from '../lib/logic/poll'

  let { onSend, onClose, initialQuestion = '' }: {
    onSend: (poll: NewPoll) => Promise<void>; onClose: () => void
    /** « /sondage <question> » (#267): the question the form opens with. */
    initialQuestion?: string
  } = $props()

  let question = $state(untrack(() => initialQuestion))
  let options = $state(['', ''])
  let multiple = $state(false)
  let anonymous = $state(false)
  let allowAdd = $state(false)
  const presets = closePresets()
  /** An index of `presets`, or -1 for a chosen date. */
  let closing = $state(0)
  let customDate = $state('')
  let sending = $state(false)
  let error = $state<string | null>(null)

  const kept = $derived(validatePoll(question, options))
  const closesAt = $derived(closing === -1 ? (customDate ? new Date(customDate) : null) : presets[closing].at)
  const dateOk = $derived(closing !== -1 || (closesAt !== null && closeDateIsValid(closesAt)))
  const ready = $derived(kept !== null && dateOk && !sending)

  async function send(event: SubmitEvent) {
    event.preventDefault()
    if (!ready || !kept) return
    // The presets are dated now, not when the sheet opened (« Dans 1 heure » stays an hour ahead).
    const at = closing === -1 ? closesAt : (closePresets().find((p) => p.label === presets[closing].label) ?? presets[closing]).at
    if (closing === -1 && (at === null || !closeDateIsValid(at))) {
      error = 'Choisis une date entre 5 minutes et 90 jours'
      return
    }
    sending = true
    error = null
    try {
      await onSend({ question: question.trim(), options: kept, multiple, anonymous, allow_add: allowAdd, closes_at: at?.toISOString() ?? null })
      onClose()
    } catch {
      error = 'Envoi du sondage impossible'
    } finally {
      sending = false
    }
  }

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="poll-title" data-testid="poll-composer"><form onsubmit={send}>
    <header>
      <h2 id="poll-title">Sondage</h2>
      <button type="button" class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      <label class="field">Question
        <input bind:value={question} maxlength={MAX_QUESTION_CHARS} placeholder="Pose ta question" data-testid="poll-question" />
      </label>
      <fieldset>
        <legend>Réponses</legend>
        {#each options as _, i (i)}
          <div class="option">
            <input bind:value={options[i]} maxlength={MAX_OPTION_CHARS} placeholder={`Réponse ${i + 1}`} aria-label={`Réponse ${i + 1}`} />
            {#if options.length > 2}
              <button type="button" class="remove" onclick={() => (options = options.filter((__, j) => j !== i))} aria-label={`Retirer la réponse ${i + 1}`}>✕</button>
            {/if}
          </div>
        {/each}
        {#if options.length < MAX_OPTIONS}
          <button type="button" class="link" onclick={() => (options = [...options, ''])}>+ Ajouter une réponse</button>
        {/if}
      </fieldset>
      <label class="switch"><input type="checkbox" bind:checked={multiple} /> Plusieurs réponses possibles</label>
      <label class="switch"><input type="checkbox" bind:checked={anonymous} /> Vote anonyme</label>
      {#if anonymous}<p class="hint">Personne ne verra qui a voté quoi, seulement les totaux.</p>{/if}
      <label class="switch"><input type="checkbox" bind:checked={allowAdd} /> Les membres peuvent ajouter des réponses</label>
      <label class="field">Clôture
        <select bind:value={closing}>
          {#each presets as preset, i (preset.label)}<option value={i}>{preset.label}</option>{/each}
          <option value={-1}>Choisir une date…</option>
        </select>
      </label>
      {#if closing === -1}
        <input type="datetime-local" bind:value={customDate} aria-label="Date de clôture" />
        {#if customDate && !dateOk}<p class="hint error">Entre 5 minutes et 90 jours.</p>{/if}
      {/if}
      {#if error}<p class="hint error" role="alert">{error}</p>{/if}
    </div>
    <footer>
      <button type="button" onclick={onClose}>Annuler</button>
      <button type="submit" class="primary" disabled={!ready} data-testid="poll-send">Envoyer</button>
    </footer>
  </form></div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(440px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  form { display: flex; flex-direction: column; min-height: 0; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 16px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; font-size: 1.1em; }
  .body { padding: 14px 16px; overflow-y: auto; display: grid; gap: 12px; }
  .field { display: grid; gap: 4px; font-weight: 600; font-size: 0.9em; }
  .field input, .field select { font-weight: normal; }
  fieldset { border: 0; padding: 0; margin: 0; display: grid; gap: 6px; }
  legend { font-weight: 600; font-size: 0.9em; margin-bottom: 4px; }
  .option { display: flex; gap: 6px; }
  .option input { flex: 1; min-width: 0; }
  .remove { border: 0; background: none; }
  .link { border: 0; background: none; padding: 0; color: var(--accent); text-align: left; }
  .switch { display: flex; gap: 8px; align-items: center; }
  .hint { margin: -6px 0 0; font-size: 0.85em; color: var(--meta); }
  .error { color: #c62828; }
  footer { display: flex; justify-content: flex-end; gap: 8px; padding: 12px 16px; border-top: 1px solid var(--border); }
  .primary { background: var(--accent); color: #fff; border: 0; border-radius: 8px; padding: 6px 14px; }
  .primary:disabled { opacity: 0.5; }
</style>
