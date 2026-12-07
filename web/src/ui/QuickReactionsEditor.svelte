<script lang="ts">
  // The emojis of a message's menu, for one level (QuickReactionsView): my general list (Réglages), my own
  // list for a conversation, or the group's list for everyone (admins, in the conversation's info, #70).
  // The list shown is the level's own, or, while it has none, the one that applies instead: editing it
  // creates the level's list. Each change is saved at once; a list never goes empty, the reset removes it.
  import type { Session } from '../lib/session.svelte'
  import type { Uuid } from '../lib/api/types'
  import { addingQuickReaction, MAX_QUICK_REACTIONS, quickEditState, quickWording, sanitizedQuickReactions, type QuickScope } from '../lib/logic/quick'
  import EmojiPicker from './EmojiPicker.svelte'

  let { session, scope = 'mine', conversationId = null }: { session: Session; scope?: QuickScope; conversationId?: Uuid | null } = $props()

  const edit = $derived(
    quickEditState(scope, {
      mineInConversation: session.quick?.conversations.find((c) => c.conversation_id === conversationId)?.emojis ?? null,
      group: conversationId ? session.data.conversations[conversationId]?.quick_reactions ?? null : null,
      mine: session.quick?.global ?? null,
    }),
  )
  const wording = $derived(quickWording(scope, edit))
  const list = $derived(edit.shown.emojis)
  let picking = $state(false)
  let error = $state('')

  async function store(next: string[] | null) {
    error = ''
    try {
      await session.saveQuickReactionsFor(scope, conversationId ?? '', next)
    } catch {
      error = 'Réactions rapides non enregistrées. Réessaie.'
    }
  }

  function save(next: string[]) {
    const clean = sanitizedQuickReactions(next)
    if (clean.length) void store(clean)
  }

  function move(index: number, by: number) {
    const next = [...list]
    const [emoji] = next.splice(index, 1)
    next.splice(index + by, 0, emoji)
    save(next)
  }
</script>

<section data-testid="quick-reactions-{scope}">
  {#if scope === 'mine'}
    <h3>{wording.title}</h3>
    <p class="hint">Proposées dans le menu d’un message et au survol. {MAX_QUICK_REACTIONS} au maximum.</p>
  {:else}
    <p class="state" data-testid="quick-reactions-state">{wording.header}</p>
  {/if}
  <ul class="list" aria-label={wording.title}>
    {#each list as emoji, index (emoji)}
      <li>
        <span class="emoji">{emoji}</span>
        <span class="tools">
          <button onclick={() => move(index, -1)} disabled={index === 0} aria-label="Avancer {emoji}" title="Avancer">←</button>
          <button onclick={() => move(index, 1)} disabled={index === list.length - 1} aria-label="Reculer {emoji}" title="Reculer">→</button>
          <button onclick={() => save(list.filter((e) => e !== emoji))} disabled={list.length === 1} aria-label="Retirer {emoji}" title="Retirer">✕</button>
        </span>
      </li>
    {/each}
  </ul>
  <div class="buttons">
    <button class="button-plain" onclick={() => (picking = true)} disabled={list.length >= MAX_QUICK_REACTIONS} data-testid="quick-reactions-add">Ajouter un emoji</button>
    {#if edit.own}
      <button class="button-plain" class:danger={scope === 'group'} onclick={() => store(null)} data-testid="quick-reactions-reset">{wording.reset}</button>
    {/if}
  </div>
  {#if scope !== 'mine'}<p class="hint after">{wording.explanation}</p>{/if}
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
</section>

{#if picking}
  <EmojiPicker onClose={() => (picking = false)} onPick={(emoji) => { picking = false; save(addingQuickReaction(emoji, list)) }} />
{/if}

<style>
  h3 { margin: 0 0 4px; font-size: 1em; }
  .hint { margin: 0 0 10px; color: var(--meta); font-size: 0.87em; }
  .hint.after { margin: 10px 0 0; }
  .state { margin: 0 0 10px; font-weight: 500; }
  .list { list-style: none; margin: 0; padding: 0; display: flex; flex-wrap: wrap; gap: 8px; }
  .list li { display: grid; justify-items: center; gap: 2px; padding: 6px 4px 4px; border: 1px solid var(--border); border-radius: 10px; min-width: 76px; }
  .emoji { font-size: 1.6em; line-height: 1.2; }
  .tools { display: flex; }
  .tools button { border: 0; background: none; color: var(--meta); padding: 2px 5px; border-radius: 6px; font-size: 0.85em; }
  .tools button:hover:not(:disabled) { background: var(--hover); color: var(--text); }
  .tools button:disabled { opacity: 0.3; cursor: default; }
  .buttons { display: flex; flex-wrap: wrap; gap: 4px; margin-top: 8px; margin-left: -8px; }
  .button-plain:disabled { opacity: 0.4; cursor: default; }
  .button-plain.danger { color: var(--failure); }
  .error-text { margin: 8px 0 0; }
</style>
