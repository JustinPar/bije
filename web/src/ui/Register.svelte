<script lang="ts">
  import { Api, ApiError } from '../lib/api/client'
  import type { WebSession } from '../lib/api/types'
  import { deviceName } from '../lib/device'
  import { router } from './router.svelte'
  import AuthCard from './AuthCard.svelte'
  import { TERMS_TEXT } from '../lib/logic/report'

  let { api, code, onSignedIn }: { api: Api; code: string; onSignedIn: (session: WebSession) => void } = $props()
  let name = $state('')
  let password = $state('')
  /** « J'accepte les conditions d'utilisation » (#3): the account cannot be created without it. */
  let accepted = $state(false)
  let busy = $state(false)
  let error: string | null = $state(null)

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    busy = true
    error = null
    try {
      onSignedIn(await api.register(code, name.trim(), password, deviceName(navigator.userAgent), accepted))
    } catch (e) {
      const message = e instanceof ApiError ? e.message : ''
      error = e instanceof ApiError && e.code === 'invalid_invite' ? 'Cette invitation n’est plus valable. Demande un nouveau lien.'
        : message.includes('already taken') ? 'Ce nom est déjà pris.'
        : message.includes('password') ? 'Le mot de passe doit faire au moins 8 caractères.'
        : message.includes('display_name') ? 'Ce nom n’est pas valable (1 à 40 caractères, sans @).'
        : e instanceof ApiError && e.code === 'rate_limited' ? 'Trop d’essais. Réessaie dans un moment.'
        : 'Inscription impossible. Vérifie ta connexion internet.'
    } finally {
      busy = false
    }
  }
</script>

<AuthCard>
  <h1>Créer ton compte</h1>
  <form onsubmit={submit}>
    <label>Ton nom<input class="field" bind:value={name} maxlength="40" autocomplete="username" required /></label>
    <label>Mot de passe<input class="field" type="password" bind:value={password} minlength="8" autocomplete="new-password" required /></label>
    <label class="terms"><input type="checkbox" bind:checked={accepted} data-testid="register-terms" />
      <span>{TERMS_TEXT.checkbox} <a href={TERMS_TEXT.url} target="_blank" rel="noopener">{TERMS_TEXT.checkboxLink}</a></span></label>
    {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    <button class="button-primary" type="submit" disabled={busy || !accepted || !name.trim() || password.length < 8}>Créer mon compte</button>
  </form>
  <button class="button-plain" onclick={() => router.go('/')}>J’ai déjà un compte</button>
  <p class="legal"><a href="/confidentialite.html" target="_blank" rel="noopener">Confidentialité</a> · <a href={TERMS_TEXT.url} target="_blank" rel="noopener">Conditions d’utilisation</a></p>
</AuthCard>

<style>
  h1 { margin: 0; font-size: 1.3em; text-align: center; }
  form { display: grid; gap: 12px; }
  label { display: grid; gap: 4px; font-size: 0.93em; color: var(--meta); }
  .terms { display: flex; align-items: flex-start; gap: 8px; color: var(--text); }
  .terms input { margin: 3px 0 0; }
  .legal { margin: 0; font-size: 0.8em; text-align: center; }
  .legal a { color: var(--meta); }
</style>
