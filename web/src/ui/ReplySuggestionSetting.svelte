<script lang="ts">
  // « Suggestions de réponse » (#217): only where the browser has an on-device model (Chrome's Prompt API).
  // Switching it on may download the model first.
  import { onMount } from 'svelte'
  import { availability, prepare, type ModelAvailability } from '../lib/replySuggestion/chromeModel'
  import { replySuggestionSetting } from '../lib/replySuggestion/setting.svelte'

  let model = $state<ModelAvailability>('unavailable')
  let downloading = $state(false)
  let error = $state<string | null>(null)

  onMount(() => {
    void availability().then((value) => (model = value))
  })

  async function toggle(value: boolean) {
    error = null
    if (!value) {
      replySuggestionSetting.set(false)
      return
    }
    if (model === 'available') {
      replySuggestionSetting.set(true)
      return
    }
    downloading = true
    try {
      await prepare(() => {})
      model = 'available'
      replySuggestionSetting.set(true)
    } catch {
      error = "Le modèle n'a pas pu être téléchargé."
    } finally {
      downloading = false
    }
  }
</script>

{#if model !== 'unavailable'}
  <section data-testid="settings-reply-suggestions">
    <label class="toggle">
      <input type="checkbox" disabled={downloading}
        bind:checked={() => replySuggestionSetting.enabled || downloading, (value) => void toggle(value)} />
      <span>Suggestions de réponse</span>
      <span class="badge">Expérimental</span>
    </label>
    {#if downloading}<p class="state" role="status">Téléchargement du modèle…</p>{/if}
    <p class="hint">Une réponse proposée par l'IA de cet appareil. Rien n'est envoyé au serveur. Tab pour la reprendre.</p>
    {#if error}<p class="error-text" role="alert">{error}</p>{/if}
  </section>
{/if}

<style>
  .toggle { display: flex; align-items: center; gap: 8px; font-weight: 600; }
  .badge { padding: 1px 7px; border-radius: 999px; background: color-mix(in srgb, var(--meta) 15%, transparent); color: var(--meta); font-size: 0.72em; font-weight: 600; }
  .state { margin: 6px 0 0; font-size: 0.87em; }
  .hint { margin: 6px 0 0; color: var(--meta); font-size: 0.87em; }
  .error-text { margin: 8px 0 0; }
</style>
