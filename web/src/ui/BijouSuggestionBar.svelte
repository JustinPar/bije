<script lang="ts">
  // « Qui est chaud ? » (docs/superpowers/specs/2026-10-20-bijoux-design.md): above the composer, for the author of
  // the proposal only, « 💎 Créer un Bijou ? » with « <titre> · Justin et Gabou sont chauds », « Créer » (the form,
  // prefilled) and ✕ (« Ignorer »). The newest suggestion of the conversation.
  import type { BijouSuggestion, Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { namesLine } from '../lib/logic/bijou'
  import { memberNameIn } from '../lib/logic/memberName'

  let { session, conversationId, onCreate }: { session: Session; conversationId: Uuid; onCreate: (suggestion: BijouSuggestion) => void } = $props()

  const suggestion = $derived(session.data.bijouSuggestions.find((s) => s.conversation_id === conversationId) ?? null)
  const keen = $derived(suggestion ? namesLine(suggestion.yes_user_ids.slice(0, 3).map((id) => memberNameIn(session.data, conversationId, id).text), suggestion.yes_user_ids.length, 'isKeen') : '')
  let error = $state<string | null>(null)

  async function dismiss() {
    if (!suggestion) return
    error = null
    try {
      await session.dismissSuggestion(suggestion)
    } catch {
      error = 'Impossible d’ignorer la suggestion. Réessaie.'
    }
  }
</script>

{#if suggestion}
  <div class="suggestion" role="region" aria-label="Suggestion de Bijou" data-testid="bijou-suggestion">
    <span class="gem" aria-hidden="true">💎</span>
    <div class="text">
      <p class="ask">Créer un Bijou ?</p>
      <p class="what">{suggestion.title}{keen ? ` · ${keen}` : ''}</p>
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    </div>
    <button type="button" class="create" onclick={() => onCreate(suggestion)} data-testid="bijou-suggestion-create">Créer</button>
    <button type="button" class="dismiss" onclick={dismiss} aria-label="Ignorer" title="Ignorer" data-testid="bijou-suggestion-dismiss">
      <svg viewBox="0 0 24 24" width="14" height="14" aria-hidden="true"><path fill="currentColor" d="M18.3 5.7a1 1 0 0 0-1.4 0L12 10.6 7.1 5.7a1 1 0 0 0-1.4 1.4l4.9 4.9-4.9 4.9a1 1 0 1 0 1.4 1.4l4.9-4.9 4.9 4.9a1 1 0 0 0 1.4-1.4L13.4 12l4.9-4.9a1 1 0 0 0 0-1.4z"/></svg>
    </button>
  </div>
{/if}

<style>
  .suggestion { display: flex; align-items: center; gap: 10px; margin: 6px 16px 2px; padding: 8px 8px 8px 12px; border-radius: 14px;
    background: color-mix(in srgb, var(--brand) 9%, var(--bg)); border: 1px solid color-mix(in srgb, var(--brand) 22%, transparent); }
  .gem { font-size: 1.3em; flex: none; }
  .text { flex: 1; min-width: 0; }
  .text p { margin: 0; }
  .ask { font-weight: 700; }
  .what { font-size: 0.88em; color: var(--meta); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .create { flex: none; border: 0; border-radius: 999px; padding: 7px 16px; background: var(--brand); color: #fff; font-weight: 600; }
  .create:hover { background: color-mix(in srgb, var(--brand) 88%, #000); }
  .dismiss { flex: none; width: 30px; height: 30px; display: grid; place-items: center; border: 0; border-radius: 50%; background: none; color: var(--meta); }
  .dismiss:hover { background: var(--hover); color: var(--text); }
</style>
