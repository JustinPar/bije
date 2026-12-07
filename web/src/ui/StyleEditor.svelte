<script lang="ts">
  // « Style de mes bulles » (#11): colours and font of my bubbles, seen by those who show other people's
  // styles. Then « Afficher les styles des autres » (#32), my general setting, off by default and the same on
  // all my devices; each conversation can have its own choice (in its infos).
  import { untrack } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import { contrast, FONTS, fontCss, isReadable, messageStyleOf, PRESETS, sameStyle, type MessageStyle } from '../lib/logic/style'

  let { session }: { session: Session } = $props()

  const saved = $derived(messageStyleOf(session.data.users[session.me.id] ?? session.me))
  /** Starts from my saved style, or the first model. */
  let draft: MessageStyle = $state({ ...(untrack(() => saved) ?? PRESETS[0]) })
  let saving = $state(false)
  let error = $state<string | null>(null)
  let settingError = $state<string | null>(null)

  const readable = $derived(isReadable(draft))
  const ratio = $derived(contrast(draft.bubble, draft.text))
  const changed = $derived(!sameStyle(draft, saved))

  function color(field: 'bubble' | 'text', value: string) {
    draft[field] = value.toUpperCase()
  }

  async function save(style: MessageStyle | null) {
    saving = true
    error = null
    try {
      await session.saveMessageStyle(style)
      if (!style) draft = { ...PRESETS[0] }
    } catch {
      error = 'Style non enregistré.'
    } finally {
      saving = false
    }
  }

  /** Shown at once; a refused change goes back and says so. */
  async function showOthers(value: boolean) {
    settingError = null
    try {
      await session.saveSettings({ show_others_styles: value })
    } catch {
      settingError = 'Réglage non enregistré.'
    }
  }
</script>

<section>
  <h3>Style de mes bulles</h3>
  <div class="preview" aria-label="Aperçu">
    <div class="bubble" style:background={draft.bubble} style:color={draft.text} style:font-family={fontCss(draft.font)}>
      Salut ! Voici mes bulles.<span class="meta">12:34</span>
    </div>
  </div>

  <h4>Modèles</h4>
  <div class="presets">
    {#each PRESETS as preset, index (index)}
      <button class="preset" class:on={sameStyle(preset, draft)} style:background={preset.bubble} style:color={preset.text}
        style:font-family={fontCss(preset.font)} onclick={() => (draft = { ...preset })} aria-label="Modèle {index + 1}" title="Modèle {index + 1}">Aa</button>
    {/each}
  </div>

  <h4>Couleurs</h4>
  <div class="colors">
    <label>Fond <input type="color" value={draft.bubble.toLowerCase()} oninput={(e) => color('bubble', e.currentTarget.value)} /></label>
    <label>Texte <input type="color" value={draft.text.toLowerCase()} oninput={(e) => color('text', e.currentTarget.value)} /></label>
  </div>

  <h4>Police</h4>
  <div class="fonts" role="radiogroup" aria-label="Police">
    {#each FONTS as font (font.key)}
      <label class="font" style:font-family={font.css}>
        <input type="radio" name="font" value={font.key} checked={draft.font === font.key} onchange={() => (draft.font = font.key)} />
        {font.label}
      </label>
    {/each}
  </div>

  {#if !readable}
    <p class="error-text" role="alert">Contraste insuffisant ({ratio.toFixed(1)} pour 4,5 minimum) : choisis un texte plus clair ou plus foncé que le fond.</p>
  {/if}
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
  <div class="buttons">
    <button class="button-primary" onclick={() => save(draft)} disabled={!readable || !changed || saving}>Enregistrer</button>
    {#if saved}<button class="button-plain" onclick={() => save(null)} disabled={saving}>Revenir au style par défaut</button>{/if}
  </div>
  <p class="hint">Tes messages gardent ce style chez ceux qui affichent les styles des autres.</p>

  <!-- Hidden while my settings are unknown: not loaded yet, or a server older than them. -->
  {#if session.settings}
    <label class="toggle">
      <!-- A function binding: a refused change puts the box back even when it comes before a render. -->
      <input type="checkbox" bind:checked={() => session.showOthersStyles, (value) => void showOthers(value)} />
      Afficher les styles des autres
    </label>
    <p class="hint">Désactivé par défaut. Chaque conversation peut avoir son propre choix, dans ses infos.</p>
    {#if settingError}<p class="error-text" role="alert">{settingError}</p>{/if}
  {/if}
</section>

<style>
  h3 { margin: 0 0 10px; font-size: 1em; }
  h4 { margin: 14px 0 6px; font-size: 0.87em; color: var(--meta); font-weight: 600; }
  .preview { display: flex; justify-content: flex-end; padding: 14px; border-radius: 12px; background: var(--sidebar); border: 1px solid var(--border); }
  .bubble { padding: 7px 12px 5px; border-radius: var(--radius-bubble); max-width: 80%; }
  .meta { margin-left: 10px; font-size: 0.72em; opacity: 0.75; }
  .presets { display: flex; flex-wrap: wrap; gap: 8px; }
  .preset { width: 40px; height: 40px; border-radius: 50%; border: 2px solid var(--border); font-weight: 600; }
  .preset.on { outline: 3px solid var(--brand); outline-offset: 2px; }
  .colors { display: flex; gap: 20px; }
  .colors label { display: flex; align-items: center; gap: 8px; }
  .colors input { width: 44px; height: 30px; padding: 0; border: 1px solid var(--border); border-radius: 6px; background: none; }
  .fonts { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 6px; }
  .font { display: flex; align-items: center; gap: 6px; padding: 6px 8px; border: 1px solid var(--border); border-radius: 8px; cursor: pointer; }
  .buttons { display: flex; align-items: center; gap: 8px; margin-top: 14px; }
  .hint { margin: 8px 0 0; color: var(--meta); font-size: 0.87em; }
  .toggle { display: flex; align-items: center; gap: 8px; margin-top: 16px; padding-top: 14px; border-top: 1px solid var(--border); }
</style>
