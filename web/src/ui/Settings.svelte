<script lang="ts">
  // Réglages: my profile, what the apps keep under « Mes messages », my devices, the server for its administrator
  // (« Mon serveur »), then the account.
  import type { Session } from '../lib/session.svelte'
  import ProfileEditor from './ProfileEditor.svelte'
  import DevicesList from './DevicesList.svelte'
  import QuickReactionsEditor from './QuickReactionsEditor.svelte'
  import StyleEditor from './StyleEditor.svelte'
  import ReplySuggestionSetting from './ReplySuggestionSetting.svelte'
  import DeleteAccount from './DeleteAccount.svelte'
  import MyStats from './MyStats.svelte'
  import CalendarFeed from './CalendarFeed.svelte'
  import MyReminders from './MyReminders.svelte'
  import BlockedPeople from './BlockedPeople.svelte'
  import InviteSomeone from './InviteSomeone.svelte'
  import MyServer from './MyServer.svelte'
  import ServerAi from './ServerAi.svelte'
  import { INVITE_TEXT } from '../lib/logic/invites'

  let { session, onClose, onAccountDeleted }: { session: Session; onClose: () => void; onAccountDeleted: () => void } = $props()
  let deleting = $state(false)
  let viewingStats = $state(false)
  let inviting = $state(false)

  function key(event: KeyboardEvent) {
    // The emoji picker, when open above, closes first (it stops the event); then the confirmation.
    if (event.key !== 'Escape') return
    if (deleting) deleting = false
    else if (viewingStats) viewingStats = false
    else if (inviting) inviting = false
    else onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="settings-title">
    <header>
      <h2 id="settings-title">Réglages</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      {#if viewingStats}
        <MyStats {session} onBack={() => (viewingStats = false)} />
      {:else if inviting}
        <InviteSomeone {session} onBack={() => (inviting = false)} />
      {:else}
      <ProfileEditor {session} />
      <section>
        <h3>Mes stats</h3>
        <button class="row" onclick={() => (viewingStats = true)} data-testid="settings-my-stats">
          <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path fill="currentColor" d="M5 20a1 1 0 0 1-1-1v-6a1 1 0 1 1 2 0v6a1 1 0 0 1-1 1zm7 0a1 1 0 0 1-1-1V5a1 1 0 1 1 2 0v14a1 1 0 0 1-1 1zm7 0a1 1 0 0 1-1-1v-9a1 1 0 1 1 2 0v9a1 1 0 0 1-1 1z"/></svg>
          <span>Les réactions reçues et données, tes fans, tes couronnes</span>
          <span class="chevron" aria-hidden="true">›</span>
        </button>
      </section>
      <section>
        <button class="row" onclick={() => (inviting = true)} data-testid="settings-invite">
          <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path fill="currentColor" d="M10 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zm0 2c-3.3 0-7 1.6-7 4v1a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-1c0-2.4-3.7-4-7-4zm9-6a1 1 0 0 1 1 1v2h2a1 1 0 1 1 0 2h-2v2a1 1 0 1 1-2 0v-2h-2a1 1 0 1 1 0-2h2V9a1 1 0 0 1 1-1z"/></svg>
          <span>{INVITE_TEXT.title}</span>
          <span class="chevron" aria-hidden="true">›</span>
        </button>
      </section>
      <CalendarFeed {session} />
      <MyReminders {session} />
      <QuickReactionsEditor {session} />
      <StyleEditor {session} />
      <ReplySuggestionSetting />
      <DevicesList {session} />
      <BlockedPeople {session} />
      {#if session.me.server_admin && session.serverInfo}
        <MyServer {session} info={session.serverInfo} />
        <ServerAi {session} />
      {/if}
      <section>
        <h3>Compte</h3>
        <p class="links">
          <a href="/confidentialite.html" target="_blank" rel="noopener">Confidentialité</a>
          <a href="/conditions.html" target="_blank" rel="noopener">Conditions d’utilisation</a>
          <a href="/support.html" target="_blank" rel="noopener">Assistance</a>
        </p>
        <button class="danger" onclick={() => (deleting = true)}>Supprimer mon compte</button>
      </section>
      {/if}
    </div>
  </div>
</div>

{#if deleting}<DeleteAccount {session} onCancel={() => (deleting = false)} onDeleted={onAccountDeleted} />{/if}

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(520px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 18px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  h3 { margin: 0 0 10px; font-size: 1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 16px 18px 20px; display: grid; gap: 26px; }
  .row { display: flex; align-items: center; gap: 10px; width: 100%; padding: 10px 12px; border: 1px solid var(--border); border-radius: 10px; background: none; text-align: left; color: inherit; }
  .row svg { color: var(--accent); flex: none; }
  .row span:not(.chevron) { flex: 1; }
  .row:hover { background: var(--hover); }
  .chevron { color: var(--meta); font-size: 1.3em; line-height: 1; }
  .links { display: flex; gap: 18px; margin: 0 0 12px; }
  .danger { border: 1px solid var(--failure); background: none; color: var(--failure); border-radius: 10px; padding: 8px 14px; }
  .danger:hover { background: color-mix(in srgb, var(--failure) 10%, transparent); }
</style>
