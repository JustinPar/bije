<script lang="ts">
  // « Nouveau Bijou » and « Modifier le Bijou » (docs/superpowers/specs/2026-10-20-bijoux-design.md, « Créer et
  // modifier »): banner, name, start and end, place, description, « Public », « Les invités peuvent inviter »,
  // then, when creating, the guests: the members of the conversation it comes from first, with « Inviter tous les
  // membres de <conversation> » (on, except from a suggestion, whose « chauds » are checked), and my other groups
  // above the people (#248). The form keeps its `client_id` while it is open: clicking « Créer » twice makes one Bijou.
  import { onMount, untrack } from 'svelte'
  import type { Bijou, BijouSuggestion, NewBijou, Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import {
    bijouErrorMessage, defaultStart, editChanges, formErrorMessage, fromLocalInput, localInputValue, MAX_DESCRIPTION, MAX_LOCATION, MAX_TITLE,
    optionalText, toMinute, validateBijou, type FormError,
  } from '../lib/logic/bijou'
  import { inviteGroups } from '../lib/logic/inviteGroups'
  import { directory } from '../lib/logic/newConversation'
  import { rows, titleOf } from './rows'
  import { toJpeg, UnreadableImage } from './image'
  import MemberPicker from './MemberPicker.svelte'

  type Mode = { kind: 'create'; origin?: Uuid | null; suggestion?: BijouSuggestion | null; title?: string; startsAt?: string | null } | { kind: 'edit'; bijou: Bijou }

  /** Editing only: « Gérer les organisateurs » and « Annuler le Bijou » at the bottom of the form. */
  type Organizers = { enabled: boolean; onManage: () => void; onCancel: () => void; cancelling: boolean }

  let { session, mode, onDone, onClose, organizers = null }: {
    session: Session; mode: Mode; onDone: (bijou: Bijou) => void; onClose: () => void; organizers?: Organizers | null
  } = $props()

  // The form is made once, for the mode it opened with.
  const opened = untrack(() => mode)
  const editing = opened.kind === 'edit' ? opened.bijou : null
  const suggestion = opened.kind === 'create' ? opened.suggestion ?? null : null
  const origin = opened.kind === 'create' ? opened.origin ?? suggestion?.conversation_id ?? null : null
  const clientId = crypto.randomUUID().toLowerCase()
  /** The start as the field shows it (to the minute): left alone, it is neither blamed nor sent. */
  const originalStart = editing ? toMinute(editing.starts_at) : null

  // « /bijou <titre> » (#267) opens the form with its title.
  let title = $state(editing?.title ?? suggestion?.title ?? (opened.kind === 'create' ? opened.title : undefined) ?? '')
  // A new Bijou starts at the next full hour plus one (a suggestion's own start when it is still ahead), no end.
  const opening = new Date()
  // « /bijou … samedi 21h » (#319): the start the server found in the text, when still ahead.
  const typedStart = opened.kind === 'create' && opened.startsAt && new Date(opened.startsAt) > opening ? opened.startsAt : null
  const suggestedStart = typedStart ?? (suggestion?.starts_at && new Date(suggestion.starts_at) > opening ? suggestion.starts_at : null)
  let start = $state(localInputValue(editing?.starts_at ?? suggestedStart ?? defaultStart(opening)))
  let end = $state(localInputValue(editing?.ends_at ?? null))
  let place = $state(editing?.location ?? suggestion?.location ?? '')
  let description = $state(editing?.description ?? '')
  let isPublic = $state(editing?.visibility === 'public')
  let guestsCanInvite = $state(editing?.guests_can_invite ?? false)
  let invited = $state<Uuid[]>(suggestion ? [...suggestion.yes_user_ids] : [])
  let inviteAll = $state(origin !== null && !suggestion)
  /** The banner: kept, removed, or a new JPEG (with its preview). */
  let banner = $state<{ kind: 'keep' } | { kind: 'remove' } | { kind: 'new'; jpeg: Blob; url: string }>({ kind: 'keep' })
  let tried = $state(false)
  let sending = $state(false)
  let error = $state<string | null>(null)
  let photoPicker = $state<HTMLInputElement>()
  let titleField = $state<HTMLInputElement>()

  const originConversation = $derived(origin ? session.data.conversations[origin] : null)
  const originName = $derived(originConversation ? titleOf(session.data, originConversation, session.me.id) : '')
  /** Not the people I blocked (#3): never shown among the invitees. */
  const originMembers = $derived(origin ? Object.keys(session.data.members[origin] ?? {}).filter((id) => id !== session.me.id && !session.blocked.has(id)) : [])
  /** People only: the AIs and bije_app are never invited. */
  const people = $derived(directory(Object.values(session.data.users), session.me.id, 'direct', session.blocked))
  /** My groups (#248), not the origin conversation (its switch does it), without the people the switch invites. */
  const groups = $derived(inviteGroups(rows(session.data, [], session.me.id, new Date()), session.data.members, session.data.users, session.me.id,
    [origin], inviteAll ? originMembers : [], session.blocked))
  const startsAt = $derived(fromLocalInput(start))
  const endsAt = $derived(fromLocalInput(end))
  const errors = $derived(validateBijou({
    title, startsAt, endsAt, location: place, description,
    originalStartsAt: originalStart,
  }))
  const shown = $derived(tried ? errors : [])
  const errorOf = (field: 'title' | 'start' | 'end' | 'location' | 'description'): string | null => {
    const code = shown.find((e: FormError) => e.startsWith(field === 'location' ? 'location' : field === 'description' ? 'description' : field))
    return code ? formErrorMessage(code) : null
  }
  const shownBanner = $derived(
    banner.kind === 'new' ? banner.url : banner.kind === 'keep' && editing?.banner ? `/media/${editing.banner.id}` : null,
  )

  onMount(() => {
    titleField?.focus()
    void session.refreshDirectory().catch(() => {})
    return () => {
      if (banner.kind === 'new') URL.revokeObjectURL(banner.url)
    }
  })

  async function bannerPicked() {
    const file = photoPicker?.files?.[0]
    if (photoPicker) photoPicker.value = ''
    if (!file) return
    error = null
    try {
      const jpeg = await toJpeg(file)
      if (banner.kind === 'new') URL.revokeObjectURL(banner.url)
      banner = { kind: 'new', jpeg, url: URL.createObjectURL(jpeg) }
    } catch (e) {
      error = e instanceof UnreadableImage ? 'Ce format d’image n’est pas pris en charge par ton navigateur.' : 'Photo impossible à préparer.'
    }
  }

  function removeBanner() {
    if (banner.kind === 'new') URL.revokeObjectURL(banner.url)
    banner = { kind: 'remove' }
  }

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    tried = true
    if (errors.length || sending || !startsAt) return
    sending = true
    error = null
    try {
      const visibility = isPublic ? ('public' as const) : ('private' as const)
      let bijou: Bijou
      if (editing) {
        // What changed only: a started Bijou keeps its start, an end left alone is not rewritten.
        const changes = editChanges(editing, { title, description, location: place, startsAt, endsAt, visibility, guestsCanInvite })
        bijou = await session.updateBijou(editing.id, changes, banner.kind === 'new' ? banner.jpeg : banner.kind)
      } else {
        const form: NewBijou = {
          title: title.trim(),
          description: optionalText(description),
          location: optionalText(place),
          starts_at: startsAt.toISOString(),
          ends_at: endsAt ? endsAt.toISOString() : null,
          visibility,
          guests_can_invite: !isPublic && guestsCanInvite,
          client_id: clientId,
          origin_conversation_id: origin,
          invite_user_ids: invited.filter((id) => !(inviteAll && originMembers.includes(id))),
          invite_origin_members: origin !== null && inviteAll,
          suggestion_id: suggestion?.id ?? null,
        }
        bijou = await session.createBijou(form, banner.kind === 'new' ? banner.jpeg : null)
      }
      onDone(bijou)
    } catch (e) {
      error = bijouErrorMessage(e, editing ? 'Enregistrement impossible. Réessaie.' : 'Création impossible. Réessaie.')
    } finally {
      sending = false
    }
  }

  function key(event: KeyboardEvent) {
    if (event.key === 'Escape') onClose()
  }
</script>

<svelte:window onkeydown={key} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="bijou-form-title" data-testid="bijou-composer"><form onsubmit={submit} novalidate>
    <header>
      <h2 id="bijou-form-title">{editing ? 'Modifier le Bijou' : 'Nouveau Bijou'}</h2>
      <button type="button" class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      <div class="banner" style:background={shownBanner ? null : 'var(--brand-gradient)'}>
        {#if shownBanner}<img src={shownBanner} alt="" />{/if}
        <div class="banner-actions">
          <button type="button" class="chip" onclick={() => photoPicker?.click()} data-testid="bijou-banner-choose">{shownBanner ? 'Changer la photo' : '📷 Ajouter une photo'}</button>
          {#if shownBanner}<button type="button" class="chip" onclick={removeBanner} data-testid="bijou-banner-remove">Retirer</button>{/if}
        </div>
        <input bind:this={photoPicker} type="file" accept="image/*,.heic,.heif" hidden onchange={bannerPicked} data-testid="bijou-banner-picker" />
      </div>

      <label class="field-block">
        <span class="label">Nom</span>
        <input class="field" class:invalid={!!errorOf('title')} bind:this={titleField} bind:value={title} placeholder="Ex. : Les 30 ans de Rob" data-testid="bijou-title-field"
          aria-invalid={!!errorOf('title')} />
        <span class="under">
          {#if errorOf('title')}<span class="error-text" role="alert">{errorOf('title')}</span>{/if}
          <span class="counter" class:over={[...title.trim()].length > MAX_TITLE}>{[...title.trim()].length}/{MAX_TITLE}</span>
        </span>
      </label>

      <div class="row">
        <label class="field-block">
          <span class="label">Début</span>
          <input class="field" class:invalid={!!errorOf('start')} type="datetime-local" bind:value={start} data-testid="bijou-start-field" aria-invalid={!!errorOf('start')} />
          {#if errorOf('start')}<span class="error-text" role="alert">{errorOf('start')}</span>{/if}
        </label>
        <label class="field-block">
          <span class="label">Fin <span class="optional">(facultatif)</span></span>
          <input class="field" class:invalid={!!errorOf('end')} type="datetime-local" bind:value={end} data-testid="bijou-end-field" aria-invalid={!!errorOf('end')} />
          {#if errorOf('end')}<span class="error-text" role="alert">{errorOf('end')}</span>{/if}
        </label>
      </div>

      <label class="field-block">
        <span class="label">Lieu <span class="optional">(facultatif)</span></span>
        <input class="field" class:invalid={!!errorOf('location')} bind:value={place} placeholder="Ex. : Le Perchoir, Paris 11e" data-testid="bijou-location-field" />
        {#if errorOf('location')}<span class="error-text" role="alert">{errorOf('location')}</span>{:else if [...place.trim()].length > MAX_LOCATION - 20}<span class="counter">{[...place.trim()].length}/{MAX_LOCATION}</span>{/if}
      </label>

      <label class="field-block">
        <span class="label">Description <span class="optional">(facultatif)</span></span>
        <textarea class="field" class:invalid={!!errorOf('description')} bind:value={description} rows="3" placeholder="Ce qu’il faut savoir : programme, quoi apporter…" data-testid="bijou-description-field"></textarea>
        {#if errorOf('description')}<span class="error-text" role="alert">{errorOf('description')}</span>{:else if [...description.trim()].length > MAX_DESCRIPTION - 100}<span class="counter">{[...description.trim()].length}/{MAX_DESCRIPTION}</span>{/if}
      </label>

      <div class="switches">
        <label class="toggle"><input type="checkbox" bind:checked={isPublic} data-testid="bijou-public" /> Public</label>
        <p class="hint">{isPublic ? 'Tout le monde sur Bije peut le voir et répondre.' : 'Seules les personnes invitées le voient.'}</p>
        {#if !isPublic}
          <label class="toggle"><input type="checkbox" bind:checked={guestsCanInvite} data-testid="bijou-guests-invite" /> Les invités peuvent inviter</label>
        {/if}
      </div>

      {#if !editing}
        <div class="guests" class:grouped={groups.length > 0}>
          <div class="list-head">
            <h3>Invités</h3>
            {#if invited.length > 0}<span class="selected-count">{invited.length} {invited.length > 1 ? 'choisis' : 'choisi'}</span>{/if}
          </div>
          {#if origin && originName}
            <label class="toggle all"><input type="checkbox" bind:checked={inviteAll} data-testid="bijou-invite-all" /> Inviter tous les membres de {originName}</label>
          {/if}
          <MemberPicker users={people} bind:selected={invited} leading={originMembers} excluded={inviteAll ? originMembers : []} {groups} label="Invités"
            emptyText="Personne d’autre à inviter." />
        </div>
      {/if}
      {#if editing && organizers}
        <div class="manage">
          <button type="button" onclick={organizers.onManage} disabled={!organizers.enabled} data-testid="bijou-organizers">
            <span>👑 Gérer les organisateurs</span><span class="chevron" aria-hidden="true">›</span>
          </button>
          <button type="button" class="cancel" onclick={organizers.onCancel} disabled={organizers.cancelling} data-testid="bijou-cancel">Annuler le Bijou</button>
        </div>
      {/if}
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    </div>
    <footer>
      <button type="button" class="button-plain" onclick={onClose}>Annuler</button>
      <button type="submit" class="button-primary" disabled={sending} data-testid="bijou-submit">{editing ? 'Enregistrer' : 'Créer'}</button>
    </footer>
  </form></div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(520px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  form { flex: 1; min-height: 0; display: flex; flex-direction: column; }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { flex: 1; min-height: 0; overflow-y: auto; padding: 16px 20px; display: flex; flex-direction: column; gap: 14px; }
  .banner { position: relative; flex: none; height: 132px; border-radius: 12px; overflow: hidden; }
  .banner img { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
  .banner-actions { position: absolute; right: 10px; bottom: 10px; display: flex; gap: 6px; }
  .chip { border: 0; border-radius: 999px; padding: 6px 12px; background: rgb(0 0 0 / 0.5); color: #fff; font-weight: 600; font-size: 0.87em; }
  .chip:hover { background: rgb(0 0 0 / 0.65); }
  .field-block { display: grid; gap: 5px; min-width: 0; }
  .label { font-weight: 600; font-size: 0.93em; }
  .optional { font-weight: 400; color: var(--meta); }
  .field::placeholder { color: var(--meta); opacity: 0.7; }
  .field.invalid { border-color: var(--failure); }
  /* The browser's date picker follows the page's mode. */
  input[type='datetime-local'] { color-scheme: light dark; }
  textarea.field { resize: vertical; min-height: 70px; }
  .under { display: flex; justify-content: space-between; gap: 8px; }
  .counter { margin-left: auto; font-size: 0.8em; color: var(--meta); font-variant-numeric: tabular-nums; }
  .counter.over { color: var(--failure); }
  .row { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
  @media (max-width: 480px) { .row { grid-template-columns: 1fr; } }
  .switches { display: grid; gap: 6px; padding: 12px 14px; border: 1px solid var(--border); border-radius: 12px; }
  .toggle { display: flex; align-items: center; gap: 8px; font-weight: 500; cursor: pointer; width: fit-content; }
  .toggle input { width: 16px; height: 16px; margin: 0; accent-color: var(--brand); }
  .hint { margin: -2px 0 4px 24px; color: var(--meta); font-size: 0.85em; }
  .guests { display: flex; flex-direction: column; min-height: 260px; }
  /* Room for the groups and the first people under them. */
  .guests.grouped { min-height: 400px; }
  .list-head { display: flex; align-items: baseline; justify-content: space-between; margin-bottom: 6px; }
  h3 { margin: 0; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  .selected-count { color: var(--accent); font-size: 0.85em; font-weight: 600; }
  .all { margin-bottom: 8px; }
  .manage { flex: none; border: 1px solid var(--border); border-radius: 12px; overflow: hidden; }
  .manage button { display: flex; align-items: center; justify-content: space-between; width: 100%; padding: 12px 14px; border: 0; background: none; text-align: left; font-weight: 600; color: var(--accent); }
  .manage button + button { border-top: 1px solid var(--border); }
  .manage button:hover:not(:disabled) { background: var(--hover); }
  .manage button:disabled { opacity: 0.5; cursor: default; }
  .manage .cancel { color: var(--failure); }
  .chevron { color: var(--meta); font-size: 1.3em; line-height: 1; }
  footer { display: flex; justify-content: flex-end; gap: 8px; padding: 12px 20px; border-top: 1px solid var(--border); }
</style>
