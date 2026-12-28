<script lang="ts">
  // « L'IA du serveur » (docs/superpowers/specs/2026-12-28-ai-providers-design.md): for the server's administrator, the
  // provider, its model and its key. Saving tries them first; a failed try can be saved all the same (a provider that is
  // down now, credit to come).
  import { onMount } from 'svelte'
  import type { AiSettings } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import {
    SERVER_AI_TEXT as T, aiFailureText, aiTestLine, aiUsageLine, keepsKey, providerOf, serverAiChanged, serverAiError, serverAiForm, serverAiProblem, serverAiRequest,
    withProvider, type AiTestLine, type ServerAiForm,
  } from '../lib/logic/serverAi'

  let { session }: { session: Session } = $props()

  /** null: not read yet, or an older server: nothing shown. */
  let settings = $state<AiSettings | null>(null)
  let form = $state<ServerAiForm>({ provider: 'none', model: '', base_url: '', api_key: '', web: true, code: true })
  let busy = $state(false)
  let trying = $state(false)
  let error = $state('')
  let saved = $state(false)
  let result = $state<AiTestLine | null>(null)
  /** The try before saving failed: « Enregistrer quand même ». */
  let refused = $state(false)
  let resetting = $state(false)

  const provider = $derived(settings && providerOf(settings, form.provider))
  const changed = $derived(!!settings && serverAiChanged(form, settings))
  const usage = $derived(settings && aiUsageLine(settings.usage))

  onMount(() => {
    session.serverAi().then(show, (e) => (error = serverAiError(e)))
  })

  function show(next: AiSettings | null) {
    settings = next
    if (next) form = serverAiForm(next)
  }

  function edited() {
    error = ''
    saved = false
    result = null
    refused = false
  }

  function choose(id: string) {
    if (settings) form = withProvider(form, settings, id)
    edited()
  }

  /** Runs `action` once what the form lacks is said. */
  async function run(action: (current: AiSettings) => Promise<void>) {
    if (!settings || busy) return
    const problem = serverAiProblem(form, settings)
    edited()
    if (problem) {
      error = problem
      return
    }
    busy = true
    try {
      await action(settings)
    } catch (e) {
      error = serverAiError(e)
    } finally {
      busy = false
      trying = false
    }
  }

  async function answers(current: AiSettings): Promise<boolean> {
    if (form.provider === 'none') return true
    trying = true
    const line = aiTestLine(await session.testServerAi(serverAiRequest(form, current)), { web: form.web, code: form.code && !!provider?.code })
    trying = false
    result = line
    return line.ok
  }

  async function store(current: AiSettings) {
    const next = await session.setServerAi(serverAiRequest(form, current))
    show(next)
    saved = true
  }

  function save(event: SubmitEvent) {
    event.preventDefault()
    void run(async (current) => {
      if (await answers(current)) await store(current)
      else refused = true
    })
  }

  function reset() {
    resetting = false
    if (busy) return
    edited()
    busy = true
    session.setServerAi(null).then(
      (next) => { show(next); saved = true },
      (e) => (error = serverAiError(e)),
    ).finally(() => (busy = false))
  }
</script>

{#if settings || error}
  <section aria-labelledby="server-ai-title" data-testid="server-ai">
    <h3 id="server-ai-title">{T.title}</h3>
    {#if settings}
      <p class="hint">{T.intro}{#if !settings.saved}{' '}{T.fromEnv}{/if}</p>
      {#if settings.last_failure && !changed && !result}
        <p class="error-text" data-testid="server-ai-failure">Dernier appel en échec : {aiFailureText(settings.last_failure.kind)}</p>
      {/if}
      <form onsubmit={save}>
        <!-- Nothing changes while a try or a save runs: what was tried is what is saved. -->
        <fieldset disabled={busy}>
          <label for="server-ai-provider">{T.provider}</label>
          <select id="server-ai-provider" class="field" value={form.provider} onchange={(e) => choose(e.currentTarget.value)} data-testid="server-ai-provider">
            {#each settings.providers as p (p.id)}<option value={p.id}>{p.name}</option>{/each}
            <option value="none">{T.none}</option>
          </select>

          {#if provider}
            {#if provider.needs_url}
              <label for="server-ai-url">{T.address}</label>
              <input id="server-ai-url" class="field" type="url" bind:value={form.base_url} oninput={edited} autocomplete="off" spellcheck="false"
                placeholder={provider.id === 'ollama' ? 'http://localhost:11434' : 'https://api.exemple.org/v1'} data-testid="server-ai-url" />
            {/if}

            <label for="server-ai-model">{T.model}</label>
            <input id="server-ai-model" class="field" bind:value={form.model} oninput={edited} list="server-ai-models" autocomplete="off" autocapitalize="off" spellcheck="false"
              data-testid="server-ai-model" />
            <datalist id="server-ai-models">{#each provider.models as model (model)}<option value={model}></option>{/each}</datalist>

            <label for="server-ai-key">{provider.needs_key ? T.key : T.keyOptional}</label>
            <input id="server-ai-key" class="field" type="password" bind:value={form.api_key} oninput={edited} autocomplete="new-password" aria-describedby="server-ai-key-hint"
              placeholder={keepsKey(form, settings) ? T.keySaved : ''} data-testid="server-ai-key" />
            <p class="hint" id="server-ai-key-hint">{settings.key_lost && form.provider === settings.provider ? T.keyLost : T.keyHint}</p>

            <label class="toggle"><input type="checkbox" bind:checked={form.web} onchange={edited} data-testid="server-ai-web" />{T.search}</label>
            <p class="hint">{provider.web === 'search' ? T.searchHint : T.pagesHint}</p>
            {#if provider.code}
              <label class="toggle"><input type="checkbox" bind:checked={form.code} onchange={edited} data-testid="server-ai-code" />{T.code}</label>
              <p class="hint">{T.codeHint}</p>
            {/if}
            {#if provider.needs_key || form.provider === 'openai-compatible' || settings.service}
              <p class="note" data-testid="server-ai-note">
                Avec un service extérieur, l’IA ne lit que les groupes dont un admin l’a autorisée (infos du groupe), jamais les discussions à deux.
                En changer demande un nouvel accord dans chaque groupe.
              </p>
            {/if}
          {/if}
        </fieldset>

        {#if trying}<p class="hint" role="status">{T.busy}</p>{/if}
        {#if result}
          <div role="status" data-testid="server-ai-result">
            <p class:ok={result.ok} class:error-text={!result.ok}>{result.text}</p>
            {#if result.detail}<p class="detail">{result.detail}</p>{/if}
          </div>
        {/if}
        {#if saved}<p class="ok" role="status" data-testid="server-ai-saved">{T.saved}</p>{/if}
        {#if error}<p class="error-text" role="alert">{error}</p>{/if}
        {#if usage}<p class="hint" data-testid="server-ai-usage">{usage}</p>{/if}

        <div class="actions">
          {#if settings.saved && !resetting}
            <button type="button" class="button-plain reset" onclick={() => (resetting = true)} disabled={busy} data-testid="server-ai-reset">{T.reset}</button>
          {/if}
          {#if provider}<button type="button" class="button-plain" onclick={() => run(async (current) => { await answers(current) })} disabled={busy} data-testid="server-ai-test">{T.test}</button>{/if}
          {#if refused}
            <button type="button" class="button-primary" onclick={() => run(store)} disabled={busy} data-testid="server-ai-save-anyway">{T.saveAnyway}</button>
          {:else}
            <button type="submit" class="button-primary" disabled={busy || !changed} data-testid="server-ai-save">{T.save}</button>
          {/if}
        </div>
      </form>
      {#if resetting}
        <div class="confirm" role="alertdialog" aria-labelledby="server-ai-reset-title" aria-describedby="server-ai-reset-message">
          <p id="server-ai-reset-title" class="confirm-title">{T.resetTitle}</p>
          <p id="server-ai-reset-message" class="hint">{T.resetMessage}</p>
          <div class="actions">
            <button type="button" class="button-plain" onclick={() => (resetting = false)}>Annuler</button>
            <button type="button" class="button-primary" onclick={reset} data-testid="server-ai-reset-confirm">Revenir</button>
          </div>
        </div>
      {/if}
    {:else}
      <p class="error-text" role="alert">{error}</p>
    {/if}
  </section>
{/if}

<style>
  h3 { margin: 0 0 6px; font-size: 1em; }
  form { margin-top: 6px; }
  fieldset { display: grid; gap: 6px; margin: 0; padding: 0; border: 0; min-width: 0; }
  label { font-weight: 600; font-size: 0.93em; margin-top: 8px; }
  .toggle { display: flex; align-items: center; gap: 8px; }
  p { margin: 0; }
  .hint { color: var(--meta); font-size: 0.85em; }
  .note { margin-top: 8px; padding: 10px 12px; border: 1px solid var(--border); border-radius: 10px; font-size: 0.87em; }
  form > p, form > div { margin-top: 10px; }
  .ok { font-weight: 600; font-size: 0.93em; }
  .detail { margin-top: 4px; color: var(--meta); font-size: 0.85em; overflow-wrap: anywhere; }
  .actions { display: flex; flex-wrap: wrap; justify-content: flex-end; gap: 8px; }
  .reset { margin-right: auto; margin-left: -8px; }
  .button-plain:disabled { opacity: 0.5; cursor: default; }
  .confirm { margin-top: 12px; padding: 12px; border: 1px solid var(--border); border-radius: 10px; display: grid; gap: 8px; }
  .confirm-title { font-weight: 600; }
</style>
