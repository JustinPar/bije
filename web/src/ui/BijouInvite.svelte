<script lang="ts">
  // « ＋ Inviter » of a Bijou's page: people with no answer yet (the AIs are never invited), checked, then
  // « Inviter », or all the members of one of my groups at once (#248). Each one gets the invitation notification.
  import { onMount } from 'svelte'
  import type { Bijou, Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { bijouErrorMessage } from '../lib/logic/bijou'
  import { inviteGroups } from '../lib/logic/inviteGroups'
  import { directory } from '../lib/logic/newConversation'
  import { rows } from './rows'
  import MemberPicker from './MemberPicker.svelte'

  let { session, bijou, onClose }: { session: Session; bijou: Bijou; onClose: () => void } = $props()

  let selected = $state<Uuid[]>([])
  let sending = $state(false)
  let error = $state<string | null>(null)
  const people = $derived(directory(Object.values(session.data.users), session.me.id, 'direct', session.blocked))
  const answered = $derived(bijou.responses.map((r) => r.user_id))
  /** My groups but the Bijou's discussion, with the people who have not answered yet. */
  const groups = $derived(inviteGroups(rows(session.data, [], session.me.id, new Date()), session.data.members, session.data.users, session.me.id,
    [bijou.conversation_id], answered, session.blocked))

  onMount(() => void session.refreshDirectory().catch(() => {}))

  async function invite() {
    if (!selected.length || sending) return
    sending = true
    error = null
    try {
      await session.inviteToBijou(bijou.id, selected)
      onClose()
    } catch (e) {
      error = bijouErrorMessage(e, 'Invitation impossible. Réessaie.')
    } finally {
      sending = false
    }
  }
</script>

<svelte:window onkeydown={(e) => e.key === 'Escape' && onClose()} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="invite-title" data-testid="bijou-invite-dialog">
    <header>
      <h2 id="invite-title">Inviter au Bijou</h2>
      <button type="button" class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      <MemberPicker users={people} bind:selected excluded={answered} {groups} label="Personnes à inviter" autofocus emptyText="Tout le monde est déjà invité." />
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    </div>
    <footer>
      <button type="button" class="button-plain" onclick={onClose}>Annuler</button>
      <button type="button" class="button-primary" onclick={invite} disabled={!selected.length || sending} data-testid="invite-send">
        {selected.length > 1 ? `Inviter ${selected.length} personnes` : 'Inviter'}
      </button>
    </footer>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 25; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(440px, 100%); height: min(560px, calc(100vh - 32px)); display: flex; flex-direction: column; border: 1px solid var(--border); }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { flex: 1; min-height: 0; padding: 14px 20px 10px; display: flex; flex-direction: column; }
  footer { display: flex; justify-content: flex-end; gap: 8px; padding: 12px 20px; border-top: 1px solid var(--border); }
</style>
