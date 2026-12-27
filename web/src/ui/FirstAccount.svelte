<script lang="ts">
  // « Ce serveur est neuf » (spec 2026-12-27 §1): the sign-in screen of a server without any account. With a setup
  // code, the first account is created here (the code sent as `invite_code`); without, the link is in the logs.
  import { Api } from '../lib/api/client'
  import type { WebSession } from '../lib/api/types'
  import { deviceName } from '../lib/device'
  import { TERMS_TEXT } from '../lib/logic/report'
  import { SETUP_TEXT, registerError } from '../lib/logic/setup'
  import AuthCard from './AuthCard.svelte'

  let { api, withCode, onSignedIn }: { api: Api; withCode: boolean; onSignedIn: (session: WebSession) => void } = $props()
  let code = $state('')
  let name = $state('')
  let password = $state('')
  let accepted = $state(false)
  let busy = $state(false)
  let error: string | null = $state(null)

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    busy = true
    error = null
    try {
      onSignedIn(await api.register(code.trim(), name.trim(), password, deviceName(navigator.userAgent), accepted))
    } catch (e) {
      error = registerError(e, SETUP_TEXT.invalidCode)
    } finally {
      busy = false
    }
  }
</script>

<AuthCard>
  <div class="first" data-testid="first-account">
    <h1>{SETUP_TEXT.title}</h1>
    <p class="intro">{SETUP_TEXT.intro}</p>
    {#if withCode}
      <form onsubmit={submit}>
        <label>{SETUP_TEXT.codeLabel}<input class="field" bind:value={code} autocomplete="off" spellcheck="false" aria-describedby="setup-code-help" required /></label>
        <p class="help" id="setup-code-help">{SETUP_TEXT.codeHelp}</p>
        <label>Ton nom<input class="field" bind:value={name} maxlength="40" autocomplete="username" required /></label>
        <label>Mot de passe<input class="field" type="password" bind:value={password} minlength="8" autocomplete="new-password" required /></label>
        <label class="terms"><input type="checkbox" bind:checked={accepted} data-testid="first-account-terms" />
          <span>{TERMS_TEXT.checkbox} <a href={TERMS_TEXT.url} target="_blank" rel="noopener">{TERMS_TEXT.checkboxLink}</a></span></label>
        {#if error}<p class="error-text" role="alert">{error}</p>{/if}
        <button class="button-primary" type="submit" disabled={busy || !accepted || !code.trim() || !name.trim() || password.length < 8}>{SETUP_TEXT.create}</button>
      </form>
    {:else}
      <p class="intro" data-testid="first-account-logs">{SETUP_TEXT.logs}</p>
    {/if}
    <p class="legal"><a href="/confidentialite.html" target="_blank" rel="noopener">Confidentialité</a> · <a href={TERMS_TEXT.url} target="_blank" rel="noopener">{TERMS_TEXT.title}</a></p>
  </div>
</AuthCard>

<style>
  .first { display: grid; gap: 14px; }
  h1 { margin: 0; font-size: 1.3em; text-align: center; }
  .intro { margin: 0; text-align: center; }
  form { display: grid; gap: 12px; }
  label { display: grid; gap: 4px; font-size: 0.93em; color: var(--meta); }
  .help { margin: -8px 0 0; font-size: 0.8em; color: var(--meta); }
  .terms { display: flex; align-items: flex-start; gap: 8px; color: var(--text); }
  .terms input { margin: 3px 0 0; }
  .legal { margin: 0; font-size: 0.8em; text-align: center; }
  .legal a { color: var(--meta); }
</style>
