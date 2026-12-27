<script lang="ts">
  // Réglages → « Inviter quelqu'un » (spec 2026-12-27 §4): a link for one person or several, copied at once, then my
  // invitations still running, each with « Copier » and « Retirer » (withdrawn without a confirmation).
  import { onMount } from 'svelte'
  import { ApiError } from '../lib/api/client'
  import type { Invite } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { INVITE_CHOICES, INVITE_TEXT, inviteError, inviteLine, withInvite, withoutInvite } from '../lib/logic/invites'

  let { session, onBack }: { session: Session; onBack: () => void } = $props()

  let uses: number = $state(INVITE_CHOICES[0].uses)
  let invites = $state<Invite[] | null>(null)
  /** The server has no invitations (404): nothing to offer but the message. */
  let unsupported = $state(false)
  let busy = $state(false)
  let error = $state('')
  /** The link just made, shown and copied. */
  let created = $state<Invite | null>(null)
  /** Whose link was copied last (`code`), for « Lien copié ». */
  let copied = $state<string | null>(null)

  onMount(async () => {
    try {
      invites = await session.invites()
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) unsupported = true
      else error = inviteError(e)
    }
  })

  async function copy(invite: Invite) {
    try {
      await navigator.clipboard.writeText(invite.link)
      copied = invite.code
      error = ''
    } catch {
      copied = null
      error = INVITE_TEXT.copyFailed
    }
  }

  async function create() {
    busy = true
    error = ''
    copied = null
    try {
      const invite = await session.createInvite(uses)
      created = invite
      invites = withInvite(invites ?? [], invite)
      await copy(invite)
    } catch (e) {
      if (e instanceof ApiError && e.status === 404) unsupported = true
      else error = inviteError(e)
    } finally {
      busy = false
    }
  }

  async function revoke(invite: Invite) {
    busy = true
    error = ''
    try {
      await session.revokeInvite(invite.code)
    } catch (e) {
      // Already gone (used up, expired, withdrawn elsewhere): it leaves the list all the same.
      if (!(e instanceof ApiError && e.status === 404)) {
        error = inviteError(e)
        busy = false
        return
      }
    }
    invites = withoutInvite(invites ?? [], invite.code)
    if (created?.code === invite.code) created = null
    if (copied === invite.code) copied = null
    busy = false
  }
</script>

<div class="invite-someone" data-testid="invite-someone">
  <button type="button" class="button-plain back" onclick={onBack}>‹ Réglages</button>
  <h3 id="invite-title">{INVITE_TEXT.title}</h3>
  {#if unsupported}
    <p class="hint" data-testid="invite-unsupported">{INVITE_TEXT.unsupported}</p>
  {:else}
    <div class="segmented" role="radiogroup" aria-labelledby="invite-title">
      {#each INVITE_CHOICES as choice (choice.uses)}
        <button type="button" role="radio" aria-checked={uses === choice.uses} class:on={uses === choice.uses} onclick={() => (uses = choice.uses)}>{choice.label}</button>
      {/each}
    </div>
    <p class="hint" id="invite-help">{INVITE_TEXT.help}</p>
    <button type="button" class="button-primary" onclick={create} disabled={busy} aria-describedby="invite-help" data-testid="invite-create">{INVITE_TEXT.create}</button>
    {#if created}
      <div class="created" data-testid="invite-created">
        <code>{created.link}</code>
        <span class="copied" role="status">{copied === created.code ? INVITE_TEXT.copied : ''}</span>
      </div>
    {/if}
    {#if error}<p class="error-text" role="alert">{error}</p>{/if}

    <h4 id="invites-running">{INVITE_TEXT.running}</h4>
    {#if invites === null}
      {#if !error}<p class="hint">Chargement…</p>{/if}
    {:else if invites.length === 0}
      <p class="hint">{INVITE_TEXT.none}</p>
    {:else}
      <ul aria-labelledby="invites-running" data-testid="invites">
        {#each invites as invite (invite.code)}
          {@const line = inviteLine(invite)}
          {@const copyLabel = copied === invite.code ? INVITE_TEXT.copied : INVITE_TEXT.copy}
          <li>
            <span class="line">{line}</span>
            <button type="button" class="button-plain" onclick={() => copy(invite)} aria-label="{copyLabel} : {line}">{copyLabel}</button>
            <button type="button" class="button-plain revoke" onclick={() => revoke(invite)} disabled={busy} aria-label="{INVITE_TEXT.revoke} : {line}">{INVITE_TEXT.revoke}</button>
          </li>
        {/each}
      </ul>
    {/if}
  {/if}
</div>

<style>
  .invite-someone { display: grid; gap: 12px; }
  .back { margin: -6px 0 -6px -8px; font-weight: 500; justify-self: start; }
  h3 { margin: 0; font-size: 1em; }
  h4 { margin: 10px 0 0; font-size: 0.95em; }
  .hint { margin: 0; color: var(--meta); font-size: 0.85em; }
  .segmented { display: flex; gap: 2px; padding: 2px; border-radius: 9px; background: var(--hover); border: 1px solid var(--border); }
  .segmented button { flex: 1; border: 0; background: none; padding: 6px 10px; border-radius: 7px; font-weight: 500; color: var(--meta); }
  .segmented button.on { background: var(--bg); color: var(--text); box-shadow: 0 1px 3px rgb(0 0 0 / 0.14); }
  @media (prefers-color-scheme: dark) { .segmented button.on { background: color-mix(in srgb, var(--text) 24%, var(--bg)); } }
  .button-primary { justify-self: start; }
  .created { display: grid; gap: 4px; }
  code { word-break: break-all; background: var(--sidebar); padding: 8px; border-radius: 8px; font-size: 0.85rem; user-select: all; }
  .copied { color: var(--accent); font-size: 0.85em; min-height: 1.2em; }
  ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 6px; }
  li { display: flex; align-items: center; gap: 8px; }
  .line { flex: 1; min-width: 0; font-size: 0.93em; }
  .revoke { color: var(--failure); }
</style>
