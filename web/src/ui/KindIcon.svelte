<script lang="ts">
  // The sign of a conversation's kind (#15): « # » for a public group, a lock for a private one, a calendar for a
  // Bijou's discussion, nothing for a direct message. `labelled` (before a name, in a list): only a private group
  // and a Bijou's discussion show theirs, screen readers say every kind before the name (« message direct » too) and
  // the mouse shows it; otherwise the sign is decoration, the text next to it says it.
  import { KIND_LABEL, type ConversationKind } from '../lib/logic/conversationKind'

  let { kind, labelled = false }: { kind: ConversationKind; labelled?: boolean } = $props()
  const label = $derived(KIND_LABEL[kind])
</script>

<!-- On one line: no space around « # » inside a pre-wrap parent. -->
{#if kind === 'privateGroup' || kind === 'bijou' || (kind === 'publicGroup' && !labelled)}<span class="kind" aria-hidden="true" title={labelled ? label : undefined}>{#if kind === 'publicGroup'}#{:else if kind === 'bijou'}<svg viewBox="0 0 24 24" width="0.9em" height="0.9em" data-testid="kind-bijou"><path fill="currentColor" d="M7 2a1 1 0 0 1 1 1v1h8V3a1 1 0 1 1 2 0v1h1a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V7a3 3 0 0 1 3-3h1V3a1 1 0 0 1 1-1zm13 8H4v9a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-9z"/></svg>{:else}<svg viewBox="0 0 24 24" width="0.9em" height="0.9em"><path fill="currentColor" d="M18 8h-1V6A5 5 0 0 0 7 6v2H6a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V10a2 2 0 0 0-2-2zm-6 9a2 2 0 1 1 0-4 2 2 0 0 1 0 4zm3.1-9H8.9V6a3.1 3.1 0 0 1 6.2 0v2z"/></svg>{/if}</span>{/if}{#if labelled}<span class="visually-hidden">{`${label}, `}</span>{/if}

<style>
  .kind { display: inline-block; min-width: 0.75em; margin-right: 0.3em; color: var(--meta); font-weight: 600; text-align: center; }
  svg { vertical-align: -0.1em; }
</style>
