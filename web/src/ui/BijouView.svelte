<script lang="ts">
  // A Bijou's page (docs/superpowers/specs/2026-10-20-bijoux-design.md, « La fiche d'un Bijou »): the banner with
  // its date pill, the name, who organizes it, when and where, « 💬 Discussion Bijou », my answer, 📅 and sharing,
  // the description, the counters and faces; an organizer also gets the « Tu es l'organisateur » callout, the 🖊 on the
  // banner (the edit form holds « Gérer les organisateurs » and « Annuler le Bijou »), « ＋ Inviter », « ↗ Partager » and
  // the read-only « Réglages du Bijou ». A Bijou gone for me (404) says so. Added with 📅 from this browser, it shows
  // a banner once it changed (« Mettre à jour dans mon agenda », by the same way) or was cancelled or declined
  // (docs/superpowers/specs/2026-10-21-bijou-calendar-sync-design.md).
  import { onMount } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import {
    BIJOU_GONE, bijouErrorMessage, calendarEvent, canInvite, canOpenDiscussion, canRespond, counterLabels, dateLine, goingFaces, googleTemplateUrl,
    countsLine, ics, isOrganizer, isOver, mapsUrl, namesLine, organizersLine, tag, tagTone, uid,
  } from '../lib/logic/bijou'
  import { bannerText, bijouState, calendarRecords, fingerprint, forgetCalendarRecord, recordCalendarAdd, updatedEvent, webBanner, CALENDAR_SYNC_TEXT, type CalendarVia } from '../lib/logic/calendarSync'
  import { mirrorCalendarAdded } from '../lib/push/webPush'
  import { router } from './router.svelte'
  import Avatar from './Avatar.svelte'
  import BijouBanner from './BijouBanner.svelte'
  import BijouResponseButton from './BijouResponseButton.svelte'
  import BijouPeople from './BijouPeople.svelte'
  import ConversationInfo from './ConversationInfo.svelte'
  import BijouComposer from './BijouComposer.svelte'
  import BijouInvite from './BijouInvite.svelte'
  import BijouShare from './BijouShare.svelte'

  let { session, id }: { session: Session; id: string } = $props()

  /** 🖊 on the banner, « ＋ Inviter », « ↗ Partager »: their dialogs over the page. */
  let dialog = $state<'edit' | 'invite' | 'share' | null>(null)
  let shared = $state<string | null>(null)
  const onEdit = () => (dialog = 'edit')
  const onInvite = () => (dialog = 'invite')
  const onShare = () => (dialog = 'share')

  const me = $derived(session.me.id)
  const bijou = $derived(session.data.bijoux[id] ?? null)
  const gone = $derived(!bijou && session.bijouUnavailable.has(id))
  let loading = $state(true)
  let loadError = $state<string | null>(null)
  let error = $state<string | null>(null)
  let now = $state(new Date())
  let showPeople = $state(false)
  let showDiscussionSettings = $state(false)
  let calendarOpen = $state(false)
  let confirmingCancel = $state(false)
  let cancelling = $state(false)
  let waitingForDiscussion = $state(false)
  let calendarRoot = $state<HTMLElement>()

  async function load() {
    loading = true
    loadError = null
    try {
      await session.refreshBijou(id)
    } catch (e) {
      // Offline: the kept copy stays on screen.
      loadError = bijouErrorMessage(e, 'Impossible de charger ce Bijou.')
    } finally {
      loading = false
    }
  }

  onMount(() => {
    void load()
    const timer = setInterval(() => (now = new Date()), 60_000)
    return () => clearInterval(timer)
  })

  const organizer = $derived(bijou ? isOrganizer(bijou, me) : false)
  const open = $derived(bijou ? canRespond(bijou, now) : false)
  const member = $derived(bijou ? !!session.data.members[bijou.conversation_id]?.[me] : false)
  const discussionEnabled = $derived(bijou ? canOpenDiscussion(bijou.my_status) || member : false)
  const past = $derived(bijou ? isOver(bijou, now) : false)
  const statusTag = $derived(bijou && !open ? tag(bijou.my_status, bijou.cancelled_at !== null, true) : null)
  const nameOf = (userId: string) => (userId === me ? session.me.display_name : session.data.users[userId]?.display_name ?? 'Quelqu’un')
  const faces = $derived(bijou ? goingFaces(bijou) : [])
  const event = $derived(bijou ? calendarEvent(bijou, location.origin) : null)

  /** What this browser added to a calendar (#255). */
  let recordsVersion = $state(0)
  const records = $derived.by(() => {
    void recordsVersion // read again after each add
    return calendarRecords(me)
  })
  const added = $derived(records[id] ?? null)
  const calendarBanner = $derived(
    bijou ? (past ? 'none' : webBanner(added, bijouState(bijou, location.origin))) : gone ? webBanner(added, null) : 'none',
  )
  /**
   * Google cannot replace an event: re-added after a change, it carries « (mis à jour) ». A re-add from the 📅 menu
   * with nothing changed keeps the plain title.
   */
  const googleUrl = $derived(
    event ? googleTemplateUrl(calendarBanner === 'changed' && added?.via === 'google' ? updatedEvent(event) : event) : null,
  )

  /** 📅 used, first add or update: remembered at the version added, and copied for the service worker. */
  function remember(via: CalendarVia) {
    calendarOpen = false
    if (!event) return
    recordCalendarAdd(me, id, fingerprint(event), via)
    recordsVersion++
    void mirrorCalendarAdded(Object.keys(calendarRecords(me)))
  }

  /** « C'est fait » on a « remove » banner: removed from the calendar, no longer followed (record and mirror dropped). */
  function dismissRemoved() {
    const left = forgetCalendarRecord(me, id)
    recordsVersion++
    void mirrorCalendarAdded(Object.keys(left))
  }

  /** Just answered: the discussion comes with the next sync, then opens. */
  async function openDiscussion() {
    if (!bijou) return
    const target = bijou.conversation_id
    if (!session.data.conversations[target]) {
      waitingForDiscussion = true
      await session.syncNow()
      waitingForDiscussion = false
    }
    if (session.data.conversations[target]) router.go(`/c/${target}`)
    else error = 'La discussion n’est pas encore arrivée. Réessaie dans un instant.'
  }

  /**
   * The `.ics` of this Bijou, downloaded as `bijou.ics` (Apple Calendar, Outlook…). Same UID each time and a SEQUENCE
   * one higher: an event added before is replaced.
   */
  function downloadIcs() {
    calendarOpen = false
    if (!bijou || !event) return
    const text = ics(event, uid(bijou.id, location.origin), new Date(), (added?.sequence ?? 0) + 1)
    remember('ics')
    const url = URL.createObjectURL(new Blob([text], { type: 'text/calendar;charset=utf-8' }))
    const link = document.createElement('a')
    link.href = url
    link.download = 'bijou.ics'
    document.body.append(link)
    link.click()
    link.remove()
    setTimeout(() => URL.revokeObjectURL(url), 1000)
  }

  async function cancel() {
    confirmingCancel = false
    if (!bijou) return
    cancelling = true
    error = null
    try {
      await session.cancelBijou(bijou.id)
      dialog = null
    } catch (e) {
      error = bijouErrorMessage(e, 'Annulation impossible. Réessaie.')
    } finally {
      cancelling = false
    }
  }

  function outside(e: PointerEvent) {
    if (calendarOpen && calendarRoot && !calendarRoot.contains(e.target as Node)) calendarOpen = false
  }

  function key(e: KeyboardEvent) {
    if (e.key !== 'Escape') return
    if (confirmingCancel) confirmingCancel = false
    else calendarOpen = false
  }
</script>

<svelte:window onpointerdown={outside} onkeydown={key} />

<div class="page" data-testid="bijou-page">
  {#if bijou}
    <div class="scroll"><div class="column">
      <div class="banner-wrap">
        <BijouBanner banner={bijou.banner} startsAt={bijou.starts_at} seed={bijou.id} variant="hero" />
        <button type="button" class="back" onclick={() => router.go('/b')} aria-label="Retour aux Bijoux" title="Retour aux Bijoux">
          <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path d="m14.5 6-6 6 6 6" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" /></svg>
        </button>
        {#if organizer && !bijou.cancelled_at && !past}
          <button type="button" class="edit" onclick={onEdit} aria-label="Modifier le Bijou" title="Modifier le Bijou" data-testid="bijou-edit">
            <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path fill="currentColor" d="M16.9 3.3a2.5 2.5 0 0 1 3.5 3.5L8.6 18.6a2 2 0 0 1-.9.5l-3.9.9a.7.7 0 0 1-.8-.8l.9-3.9a2 2 0 0 1 .5-.9L16.9 3.3z"/></svg>
          </button>
        {/if}
      </div>
      <div class="body">
        <header>
          <h1 data-testid="bijou-title">{bijou.title}</h1>
          <p class="organizers">{organizersLine(bijou.organizer_ids.map(nameOf), bijou.visibility)}</p>
          {#if organizer}
            <p class="callout" data-testid="bijou-organizer-callout">
              <svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true"><path fill="currentColor" d="M3 8l4.5 4L12 5l4.5 7L21 8l-2 11H5L3 8z"/></svg>
              {bijou.owner_id === me ? 'Tu es l’organisateur de ce Bijou' : 'Tu es co-organisateur de ce Bijou'}
            </p>
          {/if}
          {#if bijou.cancelled_at}
            <span class="tag neutral struck" data-testid="bijou-cancelled">Annulé</span>
          {:else if statusTag}
            <span class="tag {tagTone(bijou.my_status, false)}">{statusTag}</span>
          {/if}
          <p class="line"><span class="icon" aria-hidden="true">🕘</span>{dateLine(bijou.starts_at, bijou.ends_at, now)}</p>
          {#if bijou.location?.trim()}
            <p class="line"><span class="icon" aria-hidden="true">📍</span><a href={mapsUrl(bijou.location)} target="_blank" rel="noopener" data-testid="bijou-location">{bijou.location}</a></p>
          {/if}
        </header>

        <div class="discussion">
          <button type="button" class="big" onclick={openDiscussion} disabled={!discussionEnabled || waitingForDiscussion} data-testid="bijou-discussion">
            {#if waitingForDiscussion}<span class="spinner" aria-hidden="true"></span>{/if}💬 Discussion Bijou
          </button>
          {#if !discussionEnabled && open}<p class="hint">Réponds pour rejoindre la discussion</p>{/if}
        </div>

        {#if open}
          <div class="actions" class:organizer>
            <BijouResponseButton {session} {bijou} />
            <div class="calendar" bind:this={calendarRoot}>
              <button type="button" class="small" onclick={() => (calendarOpen = !calendarOpen)} aria-haspopup="menu" aria-expanded={calendarOpen}
                aria-label="Ajouter à mon agenda" title="Ajouter à mon agenda" data-testid="bijou-calendar">
                <svg viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><path fill="currentColor" d="M7 2a1 1 0 0 1 1 1v1h8V3a1 1 0 1 1 2 0v1h1a3 3 0 0 1 3 3v12a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3V7a3 3 0 0 1 3-3h1V3a1 1 0 0 1 1-1zm13 8H4v9a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-9zm-8 1.5a1 1 0 0 1 1 1V14h1.5a1 1 0 1 1 0 2H13v1.5a1 1 0 1 1-2 0V16H9.5a1 1 0 1 1 0-2H11v-1.5a1 1 0 0 1 1-1z"/></svg>
              </button>
              {#if calendarOpen && event}
                <div class="menu" role="menu">
                  <a role="menuitem" href={googleUrl} target="_blank" rel="noopener" onclick={() => remember('google')} data-testid="bijou-calendar-google">Google Agenda</a>
                  <button type="button" role="menuitem" onclick={downloadIcs} data-testid="bijou-calendar-ics">Fichier .ics (Apple, Outlook…)</button>
                </div>
              {/if}
            </div>
            {#if organizer}
              <button type="button" class="wide" onclick={onInvite} data-testid="bijou-invite">＋ Inviter</button>
              <button type="button" class="wide" onclick={onShare} data-testid="bijou-share">↗ Partager</button>
            {:else if canInvite(bijou, me, now)}
              <button type="button" class="small" onclick={onShare} aria-label="Partager" title="Partager" data-testid="bijou-share">↗</button>
            {/if}
          </div>
        {/if}
        {#if calendarBanner !== 'none'}
          <div class="calendar-banner" class:remove={calendarBanner === 'remove'} role="status" data-testid="bijou-calendar-banner">
            <span class="calendar-icon" aria-hidden="true">📅</span>
            <p>{bannerText(calendarBanner, bijou)}</p>
            {#if calendarBanner === 'changed' && added?.via === 'google' && googleUrl}
              <a class="calendar-update" href={googleUrl} target="_blank" rel="noopener" onclick={() => remember('google')} data-testid="bijou-calendar-update">{CALENDAR_SYNC_TEXT.update}</a>
            {:else if calendarBanner === 'changed'}
              <button type="button" class="calendar-update" onclick={downloadIcs} data-testid="bijou-calendar-update">{CALENDAR_SYNC_TEXT.update}</button>
            {:else}
              <button type="button" class="calendar-done" onclick={dismissRemoved} data-testid="bijou-calendar-done">{CALENDAR_SYNC_TEXT.done}</button>
            {/if}
          </div>
        {/if}
        {#if error}<p class="error-text" role="alert">{error}</p>{/if}
        {#if shared}<p class="done" role="status">Bijou partagé dans {shared}.</p>{/if}

        {#if bijou.description?.trim()}<p class="description">{bijou.description}</p>{/if}

        <button type="button" class="counters" onclick={() => (showPeople = true)} aria-label={`Voir les réponses : ${countsLine(bijou.counts)}`} data-testid="bijou-counts">
          {#each [bijou.counts.going, bijou.counts.maybe, bijou.counts.invited] as count, i (i)}
            <span class="counter"><b>{count}</b>{counterLabels(bijou.counts)[i]}</span>
          {/each}
        </button>

        {#if faces.length}
          <div class="faces">
            <span class="stack">
              {#each faces as face (face)}<span class="ring"><Avatar name={nameOf(face)} mediaId={session.data.users[face]?.avatar_media_id ?? null} size={28} /></span>{/each}
            </span>
            <span>{namesLine(faces.map(nameOf), bijou.counts.going, 'participate')}</span>
          </div>
        {/if}

        {#if member && !organizer}
          <button type="button" class="settings-row" onclick={() => (showDiscussionSettings = true)} data-testid="bijou-discussion-settings">
            <span>Réglages de la discussion</span><span class="chevron" aria-hidden="true">›</span>
          </button>
        {/if}

        {#if organizer}
          <h2 class="label">Réglages du Bijou</h2>
          <div class="readonly" data-testid="bijou-settings">
            {#if bijou.visibility === 'public'}
              <p>🌍 Public</p>
            {:else}
              <p>🔒 Privé, sur invitation</p>
              <p>{bijou.guests_can_invite ? '👥 Les invités peuvent inviter' : '👥 Les invités ne peuvent pas inviter'}</p>
            {/if}
          </div>
        {/if}
      </div>
    </div></div>
  {:else if gone}
    <div class="empty" data-testid="bijou-gone">
      <p>{BIJOU_GONE}</p>
      {#if calendarBanner === 'remove'}
        <p data-testid="bijou-calendar-banner">{bannerText('remove', null)}</p>
        <button type="button" class="button-plain" onclick={dismissRemoved} data-testid="bijou-calendar-done">{CALENDAR_SYNC_TEXT.done}</button>
      {/if}
      <button type="button" class="button-plain" onclick={() => router.go('/b')}>Voir mes Bijoux</button>
    </div>
  {:else if loading}
    <div class="empty"><span class="spinner big-spinner" aria-label="Chargement"></span></div>
  {:else}
    <div class="empty">
      <p>{loadError ?? 'Impossible de charger ce Bijou.'}</p>
      <button type="button" class="button-plain" onclick={load}>Réessayer</button>
    </div>
  {/if}
</div>

{#if confirmingCancel}
  <div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && (confirmingCancel = false)}>
    <div class="confirm" role="alertdialog" aria-modal="true" aria-labelledby="cancel-title" aria-describedby="cancel-message">
      <p id="cancel-title" class="confirm-title">Annuler le Bijou ?</p>
      <p id="cancel-message">Les invités ne pourront plus répondre.</p>
      <div class="confirm-actions">
        <button type="button" class="button-plain" onclick={() => (confirmingCancel = false)}>Ne pas annuler</button>
        <button type="button" class="button-primary danger" onclick={cancel} data-testid="bijou-cancel-confirm">Annuler le Bijou</button>
      </div>
    </div>
  </div>
{/if}
{#if dialog === 'edit' && bijou}
  <BijouComposer {session} mode={{ kind: 'edit', bijou }} onDone={() => (dialog = null)} onClose={() => (dialog = null)}
    organizers={{
      enabled: member,
      onManage: () => { dialog = null; showDiscussionSettings = true },
      onCancel: () => (confirmingCancel = true),
      cancelling,
    }} />
{:else if dialog === 'invite' && bijou}
  <BijouInvite {session} {bijou} onClose={() => (dialog = null)} />
{:else if dialog === 'share' && bijou}
  <BijouShare {session} {bijou} onClose={() => (dialog = null)}
    onDone={(conversationId) => {
      const conversation = session.data.conversations[conversationId]
      shared = conversation?.title ?? 'la conversation'
      dialog = null
      setTimeout(() => (shared = null), 4000)
    }} />
{/if}
{#if showPeople && bijou}<BijouPeople {session} {bijou} onClose={() => (showPeople = false)} />{/if}
{#if showDiscussionSettings && bijou && session.data.conversations[bijou.conversation_id]}
  <ConversationInfo {session} conversationId={bijou.conversation_id} onClose={() => (showDiscussionSettings = false)} />
{/if}

<style>
  .page { flex: 1; min-width: 0; min-height: 0; display: flex; flex-direction: column; background: var(--bg); }
  .scroll { flex: 1; min-height: 0; overflow-y: auto; }
  .column { max-width: 720px; margin: 0 auto; padding: 16px 16px 0; }
  .banner-wrap { position: relative; }
  .banner-wrap :global(.banner) { border-radius: 16px; }
  .banner-wrap :global(.banner img) { border-radius: 16px; }
  .back { position: absolute; top: 14px; left: 14px; width: 34px; height: 34px; border-radius: 50%; border: 0; display: grid; place-items: center;
    background: rgb(0 0 0 / 0.38); color: #fff; padding: 0; }
  .back:hover { background: rgb(0 0 0 / 0.55); }
  .edit { position: absolute; top: 14px; right: 14px; width: 34px; height: 34px; border-radius: 50%; border: 0; display: grid; place-items: center;
    background: rgb(0 0 0 / 0.38); color: #fff; padding: 0; }
  .edit:hover { background: rgb(0 0 0 / 0.55); }
  .body { padding: 40px 8px 32px; display: grid; gap: 18px; }
  header { display: grid; gap: 6px; justify-items: start; }
  h1 { margin: 0; font-size: 1.65em; line-height: 1.2; overflow-wrap: anywhere; }
  .organizers { margin: 0 0 4px; color: var(--meta); font-size: 0.93em; }
  .callout { margin: 0 0 4px; display: inline-flex; align-items: center; gap: 7px; padding: 6px 12px; border-radius: 999px; font-size: 0.88em; font-weight: 600;
    color: var(--accent); background: color-mix(in srgb, var(--accent) 13%, transparent); }
  .line { margin: 0; display: flex; gap: 8px; align-items: baseline; }
  .icon { width: 1.3em; flex: none; text-align: center; }
  .line a { overflow-wrap: anywhere; }
  .tag { display: inline-block; font-size: 0.82em; font-weight: 600; padding: 2px 8px; border-radius: 6px; margin: 2px 0 4px; }
  .tag.invite { color: var(--invite-pink); background: color-mix(in srgb, var(--invite-pink) 15%, transparent); }
  .tag.going { color: var(--going-green); background: color-mix(in srgb, var(--going-green) 15%, transparent); }
  .tag.neutral { color: var(--tag-neutral); background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); }
  .tag.struck { text-decoration: line-through; }
  .discussion { display: grid; gap: 6px; }
  .big { min-height: 50px; border: 0; border-radius: 12px; background: var(--brand); color: #fff; font-weight: 700; font-size: 1.05em;
    display: inline-flex; align-items: center; justify-content: center; gap: 8px; }
  .big:hover:not(:disabled) { background: color-mix(in srgb, var(--brand) 88%, #000); }
  .big:disabled { background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); color: var(--meta); cursor: default; }
  .hint { margin: 0; text-align: center; font-size: 0.85em; color: var(--meta); }
  .actions { display: flex; gap: 8px; flex-wrap: wrap; align-items: flex-start; }
  .actions :global(.response) { flex: 1 1 180px; }
  .small, .wide { min-height: 44px; border: 0; border-radius: 12px; background: color-mix(in srgb, var(--tag-neutral) 15%, transparent); color: var(--text); font-weight: 600; }
  .small { width: 48px; display: grid; place-items: center; padding: 0; font-size: 1.1em; }
  .wide { flex: 1 1 110px; padding: 0 14px; white-space: nowrap; }
  .small:hover, .wide:hover { background: color-mix(in srgb, var(--tag-neutral) 24%, transparent); }
  .calendar { position: relative; }
  .menu { position: absolute; top: calc(100% + 6px); left: 0; z-index: 15; min-width: 240px; padding: 4px; display: grid;
    background: var(--bg); border: 1px solid var(--border); border-radius: 10px; box-shadow: var(--shadow); }
  .menu a, .menu button { display: block; text-align: left; border: 0; background: none; padding: 8px 10px; border-radius: 6px; color: var(--text); text-decoration: none; }
  .menu a:hover, .menu button:hover { background: var(--hover); }
  .calendar-banner { display: grid; grid-template-columns: auto 1fr; gap: 6px 10px; align-items: center; padding: 12px 14px; border-radius: 12px;
    background: color-mix(in srgb, var(--accent) 11%, transparent); border: 1px solid color-mix(in srgb, var(--accent) 28%, transparent); }
  .calendar-banner.remove { background: color-mix(in srgb, var(--tag-neutral) 12%, transparent); border-color: var(--border); }
  .calendar-banner p { margin: 0; font-weight: 600; line-height: 1.35; }
  .calendar-icon { font-size: 1.2em; }
  .calendar-update { grid-column: 2; justify-self: start; min-height: 38px; padding: 0 14px; border: 0; border-radius: 10px; display: inline-flex; align-items: center;
    background: var(--brand); color: #fff; font-weight: 700; text-decoration: none; }
  .calendar-update:hover { background: color-mix(in srgb, var(--brand) 88%, #000); }
  .calendar-done { grid-column: 2; justify-self: start; min-height: 34px; padding: 0 12px; border: 1px solid var(--border); border-radius: 10px;
    background: var(--bg); color: var(--text); font-weight: 600; }
  .calendar-done:hover { background: var(--hover); }
  .done { margin: 0; color: var(--going-green); font-weight: 600; font-size: 0.93em; }
  .description { margin: 0; white-space: pre-wrap; overflow-wrap: anywhere; line-height: 1.45; }
  .counters { display: flex; border: 1px solid var(--border); border-radius: 12px; background: none; padding: 0; }
  .counters:hover { background: var(--hover); }
  .counter { flex: 1; display: grid; padding: 9px 0; font-size: 0.82em; color: var(--meta); text-align: center; }
  .counter + .counter { border-left: 1px solid var(--border); }
  .counter b { font-size: 1.45em; color: var(--text); font-variant-numeric: tabular-nums; }
  .faces { display: flex; align-items: center; gap: 10px; color: var(--meta); font-size: 0.93em; }
  .stack { display: inline-flex; flex: none; }
  .ring { display: inline-grid; border-radius: 50%; padding: 2px; background: var(--bg); }
  .ring + .ring { margin-left: -10px; }
  .settings-row { display: flex; align-items: center; justify-content: space-between; width: 100%; padding: 11px 14px; border: 0; background: none; text-align: left; }
  .settings-row { border: 1px solid var(--border); border-radius: 12px; color: var(--meta); }
  .settings-row:hover { background: var(--hover); }
  .chevron { color: var(--meta); font-size: 1.3em; line-height: 1; }
  .label { margin: 6px 0 -10px; font-size: 0.75em; font-weight: 700; letter-spacing: 0.05em; text-transform: uppercase; color: var(--meta); }
  .readonly { padding: 12px 14px; border-radius: 12px; background: color-mix(in srgb, var(--tag-neutral) 10%, transparent); color: var(--meta); display: grid; gap: 4px; }
  .readonly p { margin: 0; }
  .empty { margin: auto; display: grid; gap: 10px; justify-items: center; color: var(--meta); text-align: center; padding: 24px; }
  .empty p { margin: 0; }
  .spinner { width: 14px; height: 14px; border-radius: 50%; border: 2px solid currentColor; border-right-color: transparent; animation: spin 0.8s linear infinite; }
  .big-spinner { width: 26px; height: 26px; color: var(--meta); }
  @keyframes spin { to { transform: rotate(360deg); } }
  .backdrop { position: fixed; inset: 0; z-index: 30; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .confirm { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); padding: 18px; width: min(380px, 100%); border: 1px solid var(--border); }
  .confirm p { margin: 0 0 8px; }
  .confirm-title { font-weight: 700; }
  .confirm-actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 14px; }
  .danger { background: var(--failure); }
</style>
