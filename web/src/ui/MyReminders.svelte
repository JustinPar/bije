<script lang="ts">
  // Réglages, « Mes rappels » (#285): my pending reminders (/rappel, /rappelperso, /rappelatous), the only way to
  // cancel the first two, which leave no message in the conversation.
  import { onMount } from 'svelte'
  import type { Reminder } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { reminderDue } from '../lib/logic/dates'
  import { titleOf } from './rows'

  let { session }: { session: Session } = $props()

  let reminders = $state<Reminder[] | null>(null)
  let error = $state('')
  let busy = $state<string | null>(null)
  const now = new Date()

  const KIND_LABEL: Record<Reminder['kind'], string> = {
    shared: 'Pour la conversation',
    personal: 'Pour toi seul',
    quoted: 'Message cité',
  }

  async function load() {
    try {
      reminders = await session.myReminders()
      error = ''
    } catch {
      error = 'Impossible de charger les rappels.'
    }
  }

  onMount(() => void load())

  function conversationName(id: string): string {
    const conversation = session.data.conversations[id]
    return conversation ? titleOf(session.data, conversation, session.me.id) : 'Conversation'
  }

  async function cancel(reminder: Reminder) {
    busy = reminder.id
    error = ''
    try {
      await session.cancelReminder(reminder.id)
      reminders = reminders?.filter((r) => r.id !== reminder.id) ?? null
    } catch {
      error = 'Suppression du rappel impossible. Réessaie.'
    } finally {
      busy = null
    }
  }
</script>

<section aria-labelledby="reminders-title">
  <h3 id="reminders-title">Mes rappels</h3>
  <p class="hint">Tes rappels en attente (« /rappel », « /rappelperso », « /rappelatous »).</p>
  {#if reminders === null && !error}
    <p class="loading">Chargement…</p>
  {:else if reminders && reminders.length === 0}
    <p class="loading">Aucun rappel en attente.</p>
  {:else if reminders}
    <ul class="reminders" data-testid="reminders">
      {#each reminders as reminder (reminder.id)}
        <li>
          <span class="text">
            <span class="name">{reminder.text}</span>
            <span class="detail">{reminderDue(new Date(reminder.due_at), now)} · {conversationName(reminder.conversation_id)} · {KIND_LABEL[reminder.kind]}</span>
          </span>
          <button type="button" class="delete" disabled={busy !== null} data-testid="reminder-delete" onclick={() => cancel(reminder)}>Supprimer</button>
        </li>
      {/each}
    </ul>
  {/if}
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
</section>

<style>
  h3 { margin: 0 0 4px; font-size: 1em; }
  .hint { margin: 0 0 10px; color: var(--meta); font-size: 0.87em; }
  .loading { margin: 0; color: var(--meta); font-size: 0.93em; }
  .reminders { list-style: none; margin: 0; padding: 0; border: 1px solid var(--border); border-radius: 12px; overflow: hidden; }
  .reminders li { display: flex; align-items: center; gap: 12px; padding: 10px 12px; }
  .reminders li + li { border-top: 1px solid var(--border); }
  .text { flex: 1; min-width: 0; display: grid; gap: 2px; }
  .name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .detail { color: var(--meta); font-size: 0.85em; }
  .delete { flex: none; border: 0; background: none; color: var(--failure); font-weight: 500; font-size: 0.9em; padding: 6px 10px; border-radius: 8px; }
  .delete:hover:not(:disabled) { background: color-mix(in srgb, var(--failure) 10%, transparent); }
  .delete:disabled { opacity: 0.5; cursor: default; }
  .error-text { margin: 8px 0 0; }
</style>
