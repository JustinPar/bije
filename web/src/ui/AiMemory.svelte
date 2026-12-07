<script lang="ts">
  // « Ce que l'IA retient » (docs/superpowers/specs/2026-10-15-ai-memory-design.md): read-only, reloaded on ai_memory.changed.
  import type { Session } from '../lib/session.svelte'
  import type { AiMemory, Uuid } from '../lib/api/types'
  import { AI_MEMORY, backfillLabel, memoryAge, memorySections } from '../lib/logic/aiMemory'

  let { session, conversationId, onBack }: { session: Session; conversationId: Uuid; onBack: () => void } = $props()

  let memory = $state<AiMemory | null>(null)
  let unavailable = $state(false)
  let error = $state('')
  const revision = $derived(session.aiMemoryRevision[conversationId] ?? 0)
  const names = $derived(Object.fromEntries(Object.values(session.data.users).map((u) => [u.id, u.display_name])))
  const sections = $derived(memory ? memorySections(memory, names) : [])

  $effect(() => {
    void revision
    void load()
  })

  async function load() {
    try {
      const loaded = await session.aiMemory(conversationId)
      if (loaded === null) unavailable = true
      else {
        memory = loaded
        error = ''
      }
    } catch {
      error = 'Impossible de charger la mémoire. Vérifie ta connexion.'
    }
  }
</script>

<div class="memory" data-testid="ai-memory">
  <button type="button" class="button-plain back" onclick={onBack}>‹ Infos du groupe</button>
  <h3>{AI_MEMORY.row}</h3>
  {#if memory}
    {#if memory.backfill}<p class="backfill" data-testid="ai-memory-backfill">{backfillLabel(memory.backfill)}</p>{/if}
    {#if !memory.enabled}
      <p class="empty">{AI_MEMORY.disabled}</p>
    {:else}
      {#if sections.length === 0}<p class="empty">{AI_MEMORY.empty}</p>{/if}
      {#each sections as section (section.title)}
        <section>
          <h4>{section.title}</h4>
          {#each section.groups as group (group.id)}
            {#if group.subtitle}<p class="person">{group.subtitle}</p>{/if}
            <ul>
              {#each group.items as item (item.id)}
                <li>
                  <span class="text">{item.text}</span>
                  <time datetime={item.updated_at}>{memoryAge(new Date(item.updated_at), new Date())}</time>
                </li>
              {/each}
            </ul>
          {/each}
        </section>
      {/each}
      <p class="hint">{AI_MEMORY.footer}</p>
    {/if}
  {:else if unavailable}
    <p class="empty">{AI_MEMORY.unavailable}</p>
  {:else if error}
    <p class="error-text" role="alert">{error}</p>
  {/if}
</div>

<style>
  .back { margin: 0 0 8px -8px; font-weight: 500; }
  h3 { margin: 0 0 10px; font-size: 1em; }
  h4 { margin: 14px 0 6px; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  .person { margin: 8px 0 2px; font-weight: 600; }
  ul { list-style: none; margin: 0; padding: 0; }
  li { display: flex; flex-direction: column; padding: 6px 0; border-bottom: 1px solid var(--border); }
  .text { white-space: pre-wrap; line-height: 1.45; }
  time, .empty, .hint, .backfill { color: var(--meta); font-size: 0.85em; }
  .hint { margin-top: 14px; }
</style>
