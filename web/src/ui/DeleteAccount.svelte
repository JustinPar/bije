<script lang="ts">
  // « Supprimer mon compte » (#86): the password confirms, nothing can be undone.
  import { onMount } from 'svelte'
  import { ApiError } from '../lib/api/client'
  import type { Session } from '../lib/session.svelte'

  let { session, onCancel, onDeleted }: { session: Session; onCancel: () => void; onDeleted: () => void } = $props()
  let password = $state('')
  let busy = $state(false)
  let error: string | null = $state(null)
  let field: HTMLInputElement

  onMount(() => field.focus())

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    if (!password || busy) return
    busy = true
    error = null
    try {
      await session.deleteAccount(password)
      onDeleted()
    } catch (e) {
      error = e instanceof ApiError && e.code === 'invalid_credentials' ? 'Mot de passe incorrect.'
        : e instanceof ApiError && e.code === 'rate_limited' ? 'Trop d’essais. Réessaie dans un moment.'
        : e instanceof ApiError && e.status === 0 ? 'Suppression impossible. Vérifie ta connexion internet.'
        : 'Suppression impossible. Réessaie plus tard.'
    } finally {
      busy = false
    }
  }
</script>

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && !busy && onCancel()}>
  <div class="panel" role="alertdialog" aria-modal="true" aria-labelledby="delete-title" aria-describedby="delete-text">
    <form onsubmit={submit}>
      <h2 id="delete-title">Supprimer mon compte</h2>
      <p id="delete-text">Ton compte sera supprimé définitivement : ton nom, ta photo et tes appareils. Tu quittes tous tes groupes. Les messages déjà envoyés restent visibles des autres, sous « Compte supprimé ».</p>
      <label>Mot de passe<input class="field" type="password" bind:this={field} bind:value={password} autocomplete="current-password" /></label>
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
      <div class="buttons">
        <button type="button" class="button-plain" onclick={onCancel} disabled={busy}>Annuler</button>
        <button type="submit" class="button-danger" disabled={busy || !password}>Supprimer définitivement</button>
      </div>
    </form>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 30; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(420px, 100%); padding: 20px; }
  form { display: grid; gap: 12px; }
  h2 { margin: 0; font-size: 1.1em; }
  p { margin: 0; }
  label { display: grid; gap: 4px; font-size: 0.93em; color: var(--meta); }
  .buttons { display: flex; justify-content: flex-end; gap: 8px; }
  .button-danger { background: var(--failure); color: #fff; border: 0; border-radius: 10px; padding: 10px 16px; font-weight: 600; }
  .button-danger:disabled { opacity: 0.5; cursor: default; }
</style>
