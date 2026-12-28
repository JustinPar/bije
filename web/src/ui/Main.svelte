<script lang="ts">
  import { onDestroy, onMount } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import { unreadState, unreadTotal } from '../lib/logic/reads'
  import { router } from './router.svelte'
  import { TabGuard } from './tabs.svelte'
  import { messageFocus } from './focus.svelte'
  import { askNotificationPermission, closeReadNotifications, notificationPermission, notifyIncoming } from './notify'
  import { browserContainer, closeReadPushNotifications, mirrorCalendarAdded, subscribeToPush } from '../lib/push/webPush'
  import { calendarRecords } from '../lib/logic/calendarSync'
  import Avatar from './Avatar.svelte'
  import ConversationList from './ConversationList.svelte'
  import ConversationView from './ConversationView.svelte'
  import PublicGroups from './PublicGroups.svelte'
  import PublicGroupsButton from './PublicGroupsButton.svelte'
  import NewConversation from './NewConversation.svelte'
  import Settings from './Settings.svelte'
  import IconRail from './IconRail.svelte'
  import BijouxList from './BijouxList.svelte'
  import BijouView from './BijouView.svelte'
  import BijouComposer from './BijouComposer.svelte'
  import TermsSheet from './TermsSheet.svelte'
  import { needsTerms } from '../lib/logic/report'
  import { pageTitle } from '../lib/logic/serverInfo'
  import ServerBadge from './ServerBadge.svelte'

  let { session, onSignOut, onAccountDeleted }: { session: Session; onSignOut: () => void; onAccountDeleted: () => void } = $props()
  let menuOpen = $state(false)
  const termsNeeded = $derived(needsTerms(session.settings))
  let settingsOpen = $state(false)
  let publicGroupsOpen = $state(false)
  let newOpen = $state(false)
  let permission = $state(notificationPermission())

  const selectedId = $derived(router.route.name === 'conversation' && session.data.conversations[router.route.id] ? router.route.id : null)
  /** The left column follows the address: `/b…` shows the Bijoux, anything else the conversations. */
  const section = $derived(router.route.name === 'bijoux' || router.route.name === 'bijou' ? 'bijoux' : 'discussions')
  const bijouId = $derived(router.route.name === 'bijou' ? router.route.id : null)
  /** Where each section was left, to come back to it from the column of icons. */
  let lastConversation: string | null = null
  let lastBijou: string | null = null
  $effect(() => {
    if (selectedId) lastConversation = selectedId
    if (bijouId) lastBijou = bijouId
  })
  function showSection(target: 'discussions' | 'bijoux') {
    if (target === section) return
    if (target === 'bijoux') router.go(lastBijou && session.data.bijoux[lastBijou] ? `/b/${lastBijou}` : '/b')
    else router.go(lastConversation && session.data.conversations[lastConversation] ? `/c/${lastConversation}` : '/')
  }
  let creatingBijou = $state(false)
  /** With a message (a notification's click, #50, or a search result, #31), the conversation opens on it. */
  const open = (id: string, messageId: string | null = null, seq: number | null = null) => {
    messageFocus.set(id, messageId, seq)
    router.go(`/c/${id}`)
  }

  const guard = new TabGuard(() => session.start(), () => session.stop())

  /** A click on a push notification (`/sw.js`): this tab opens its conversation on its message, or its Bijou. */
  function pushClicked(event: MessageEvent) {
    const data = event.data as { type?: string; conversation_id?: string; message_id?: string | null; bijou_id?: string | null } | null
    if (data?.type === 'open' && data.bijou_id) router.go(`/b/${data.bijou_id}`)
    else if (data?.type === 'open' && data.conversation_id) open(data.conversation_id, data.message_id ?? null)
  }

  onMount(() => {
    session.onIncoming = (messages) => notifyIncoming(session, messages, open)
    guard.claim()
    // Opened by a push notification's click with the tab closed: `/c/{id}?message={id}`.
    const messageId = new URLSearchParams(location.search).get('message')
    if (messageId && router.route.name === 'conversation') {
      messageFocus.set(router.route.id, messageId)
      history.replaceState(null, '', location.pathname)
    }
    browserContainer()?.addEventListener('message', pushClicked)
    if (permission === 'granted') void subscribeToPush(session.api)
    // The service worker's copy of the Bijoux added to a calendar (#255): this account's, even after another one.
    void mirrorCalendarAdded(Object.keys(calendarRecords(session.me.id)))
  })
  onDestroy(() => {
    browserContainer()?.removeEventListener('message', pushClicked)
    guard.close()
    session.stop()
  })

  // Conversations marked « non lu » with nothing to read count 1, like the server's badge.
  const totalUnread = $derived(
    unreadTotal(Object.values(session.data.conversations).map((c) => unreadState(c.last_seq, session.data.members[c.id]?.[session.me.id]))),
  )
  $effect(() => {
    document.title = pageTitle(session.serverInfo?.name ?? null, totalUnread)
  })
  // Messages read here or on another device: their notifications go away (#82).
  const lastReadSeqs = $derived(
    Object.fromEntries(
      Object.keys(session.data.conversations).flatMap((id) => {
        const mine = session.data.members[id]?.[session.me.id]
        return mine ? [[id, mine.last_read_seq]] : []
      }),
    ) as Record<string, number>,
  )
  $effect(() => {
    const seqs = lastReadSeqs
    closeReadNotifications((id) => seqs[id])
    // Before the first sync every conversation looks unknown: its push notifications would all go.
    if (session.ready) void closeReadPushNotifications((id) => seqs[id])
  })

  // The browser keeps the sends (#70); when it cannot, leaving the page while one waits asks first.
  function beforeUnload(event: BeforeUnloadEvent) {
    if (!session.outbox.length || session.keepsSends) return
    event.preventDefault()
    event.returnValue = ''
  }

  async function enableNotifications() {
    permission = await askNotificationPermission()
    if (permission === 'granted') void subscribeToPush(session.api)
  }
</script>

<svelte:window onbeforeunload={beforeUnload} onpagehide={() => { if (guard.active) session.saveNow() }} />

<div class="window">
  <!-- Until the terms are accepted (#3), everything but their sheet is inert: no Tab, no click, no focus from code. -->
  <div class="behind-terms" inert={termsNeeded} data-testid="behind-terms">
  <IconRail {section} badge={session.bijouBadge} unread={totalUnread} onSection={showSection} onSettings={() => (settingsOpen = true)} />
  <aside class="sidebar">
    {#if section === 'bijoux'}
      <BijouxList {session} selectedId={bijouId} onSelect={(id) => router.go(`/b/${id}`)} onCreate={() => (creatingBijou = true)} />
    {:else}
    <header>
      {#if session.serverInfo}
        <div class="server" data-testid="server-header">
          <ServerBadge info={session.serverInfo} size={30} />
          <h1 class="server-name" title={session.serverInfo.name}>{session.serverInfo.name}</h1>
        </div>
      {:else}
        <img class="logo" src="/bije-logo.svg" alt="Bije" />
      {/if}
      <div class="me">
        <PublicGroupsButton hasNew={session.hasNewPublicGroups} onclick={() => (publicGroupsOpen = true)} />
        <button class="new-button" onclick={() => (newOpen = true)} title="Nouvelle conversation" aria-label="Nouvelle conversation" aria-haspopup="dialog" data-testid="new-conversation-button">
          <svg viewBox="0 0 24 24" width="19" height="19" aria-hidden="true"><path d="M11 4.5H6.5a2 2 0 0 0-2 2v11a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2V13" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" /><path d="M17.6 3.4a1.9 1.9 0 0 1 2.7 2.7l-7.4 7.4-3.6.9.9-3.6z" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linejoin="round" /></svg>
        </button>
        <button class="me-button" onclick={() => (menuOpen = !menuOpen)} aria-haspopup="menu" aria-expanded={menuOpen} title="Profil">
          <Avatar name={session.me.display_name} mediaId={session.me.avatar_media_id} size={30} />
        </button>
        {#if menuOpen}
          <div class="menu" role="menu">
            <p class="menu-name">{session.me.display_name}</p>
            <button role="menuitem" onclick={() => { menuOpen = false; settingsOpen = true }}>Réglages</button>
            <button role="menuitem" onclick={() => { menuOpen = false; onSignOut() }}>Se déconnecter</button>
          </div>
        {/if}
      </div>
    </header>
    {#if permission === 'default'}
      <button class="notify-banner" onclick={enableNotifications}>🔔 Activer les notifications</button>
    {:else if permission === 'denied'}
      <p class="notify-banner muted">Notifications bloquées par le navigateur</p>
    {/if}
    {#if !session.connected && guard.active}
      <p class="offline" role="status">{session.syncError ?? 'Connexion…'}</p>
    {/if}
    <ConversationList {session} {selectedId} onSelect={(id) => open(id)} onOpenMessage={(m) => open(m.conversation_id, m.id, m.seq)} />
    {/if}
  </aside>

  <section class="content">
    {#if bijouId}
      {#key bijouId}
        <BijouView {session} id={bijouId} />
      {/key}
    {:else if selectedId}
      {#key selectedId}
        <ConversationView {session} conversationId={selectedId} />
      {/key}
    {:else}
      <div class="placeholder">{section === 'bijoux' ? 'Choisis un Bijou' : 'Choisis une conversation'}</div>
    {/if}
  </section>

  {#if settingsOpen}<Settings {session} onClose={() => (settingsOpen = false)} {onAccountDeleted} />{/if}
  {#if newOpen}
    <NewConversation {session} onOpen={(id) => { newOpen = false; open(id) }} onBrowsePublic={() => { newOpen = false; publicGroupsOpen = true }} onClose={() => (newOpen = false)} />
  {/if}
  {#if creatingBijou}
    <BijouComposer {session} mode={{ kind: 'create' }} onDone={(bijou) => { creatingBijou = false; router.go(`/b/${bijou.id}`) }} onClose={() => (creatingBijou = false)} />
  {/if}
  {#if publicGroupsOpen}
    <PublicGroups {session} onOpen={(id) => { publicGroupsOpen = false; open(id) }} onClose={() => (publicGroupsOpen = false)} />
  {/if}

  </div>

  {#if termsNeeded}<TermsSheet {session} />{/if}
  {#if !guard.active}
    <div class="other-tab" role="dialog" aria-modal="true">
      <div class="card">
        <p>Bije est ouvert dans un autre onglet.</p>
        <button class="button-primary" onclick={() => guard.claim()}>Utiliser ici</button>
      </div>
    </div>
  {/if}
</div>

<style>
  .behind-terms { display: contents; }
  .window { height: 100%; display: grid; grid-template-columns: 64px minmax(280px, 340px) 1fr; }
  .sidebar { background: var(--sidebar); border-right: 1px solid var(--border); display: flex; flex-direction: column; min-height: 0; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 12px 14px; }
  .logo { height: 26px; }
  .server { display: flex; align-items: center; gap: 10px; min-width: 0; }
  .server-name { margin: 0; font-size: 1.05em; font-weight: 700; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .me { position: relative; display: flex; align-items: center; gap: 6px; }
  .me-button { border: 0; background: none; padding: 0; border-radius: 50%; display: grid; }
  .new-button { width: 32px; height: 32px; border: 0; border-radius: 8px; background: none; color: var(--accent); display: grid; place-items: center; padding: 0; }
  .new-button:hover { background: var(--hover); }
  .menu { position: absolute; right: 0; top: 38px; z-index: 10; min-width: 200px; background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow); padding: 6px; }
  .menu-name { margin: 6px 10px 8px; font-weight: 600; }
  .menu button { width: 100%; text-align: left; border: 0; background: none; padding: 8px 10px; border-radius: 6px; }
  .menu button:hover { background: var(--hover); }
  .notify-banner { margin: 0 12px 8px; padding: 8px 10px; border: 1px dashed var(--border); border-radius: 10px; background: none; color: var(--accent); font-size: 0.9em; text-align: left; }
  .notify-banner.muted { color: var(--meta); }
  .offline { margin: 0 12px 8px; padding: 6px 10px; border-radius: 8px; background: color-mix(in srgb, var(--failure) 12%, transparent); color: var(--failure); font-size: 0.87em; }
  .content { min-width: 0; min-height: 0; display: flex; }
  .placeholder { margin: auto; color: var(--meta); }
  .other-tab { position: fixed; inset: 0; background: rgb(0 0 0 / 0.45); display: grid; place-items: center; z-index: 50; }
  .card { background: var(--bg); padding: 24px; border-radius: 14px; box-shadow: var(--shadow); display: grid; gap: 14px; text-align: center; }
  .card p { margin: 0; }
</style>

