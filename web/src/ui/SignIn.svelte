<script lang="ts">
  import { Api, ApiError } from '../lib/api/client'
  import type { WebSession } from '../lib/api/types'
  import { deviceName } from '../lib/device'
  import AuthCard from './AuthCard.svelte'

  let { api, onSignedIn }: { api: Api; onSignedIn: (session: WebSession) => void } = $props()
  let name = $state('')
  let password = $state('')
  let busy = $state(false)
  let error: string | null = $state(null)

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    busy = true
    error = null
    try {
      onSignedIn(await api.login(name.trim(), password, deviceName(navigator.userAgent)))
    } catch (e) {
      error = e instanceof ApiError && e.code === 'invalid_credentials' ? 'Nom ou mot de passe incorrect.'
        : e instanceof ApiError && e.code === 'rate_limited' ? 'Trop d’essais. Réessaie dans un moment.'
        : 'Connexion impossible. Vérifie ta connexion internet.'
    } finally {
      busy = false
    }
  }
</script>

<AuthCard>
  <h1>Se connecter</h1>
  <form onsubmit={submit}>
    <label>Nom<input class="field" bind:value={name} autocomplete="username" required /></label>
    <label>Mot de passe<input class="field" type="password" bind:value={password} autocomplete="current-password" required /></label>
    {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    <button class="button-primary" type="submit" disabled={busy || !name.trim() || !password}>Se connecter</button>
  </form>
  <p class="hint">Pas encore de compte ? Ouvre le lien d’invitation qu’on t’a envoyé.</p>
  <p class="legal"><a href="/confidentialite.html" target="_blank" rel="noopener">Confidentialité</a></p>
</AuthCard>

<style>
  h1 { margin: 0; font-size: 1.3em; text-align: center; }
  form { display: grid; gap: 12px; }
  label { display: grid; gap: 4px; font-size: 0.93em; color: var(--meta); }
  .hint { margin: 0; font-size: 0.87em; color: var(--meta); text-align: center; }
  .legal { margin: 0; font-size: 0.8em; text-align: center; }
  .legal a { color: var(--meta); }
</style>
