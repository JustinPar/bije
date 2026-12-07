<script lang="ts">
  // A searchable list of people (« Nouvelle conversation », a Bijou's guests): checked ones in `selected`, or, with
  // `onPick`, one click picks someone (a direct message). `leading` people come first (the members of the
  // conversation a Bijou is made from); `excluded` ones are not offered. `groups` (a Bijou's guests, #248): « Conversations »
  // above the people, a click checks all of a group's members, or unchecks them when they all were.
  // `self` (a direct message only): the row « Toi », the conversation with oneself, heads the people.
  import type { User, Uuid } from '../lib/api/types'
  import { isGroupPicked, toggleGroup, type InviteGroup } from '../lib/logic/inviteGroups'
  import { fold } from '../lib/logic/listSearch'
  import { memberCountText } from '../lib/logic/publicGroups'
  import { SELF_SUBTITLE, SELF_TITLE } from '../lib/logic/people'
  import Avatar from './Avatar.svelte'

  let {
    users, selected = $bindable([]), leading = [], excluded = [], groups = [], onPick, self, disabled = false, label, autofocus = false,
    emptyText = 'Personne pour l’instant. Invite quelqu’un avec la commande du serveur.',
  }: {
    users: User[]
    selected?: Uuid[]
    leading?: Uuid[]
    excluded?: Uuid[]
    groups?: InviteGroup[]
    onPick?: (id: Uuid) => void
    self?: { name: string; mediaId: Uuid | null; onPick: () => void }
    disabled?: boolean
    label: string
    autofocus?: boolean
    emptyText?: string
  } = $props()

  let query = $state('')
  let searchField = $state<HTMLInputElement>()

  const people = $derived.by(() => {
    const q = fold(query.trim())
    const hidden = new Set(excluded)
    const first = new Set(leading)
    const shown = users.filter((u) => !hidden.has(u.id) && (!q || fold(u.display_name).includes(q)))
    return [...shown.filter((u) => first.has(u.id)), ...shown.filter((u) => !first.has(u.id))]
  })
  const shownGroups = $derived.by(() => {
    const q = fold(query.trim())
    return onPick ? [] : groups.filter((g) => !q || fold(g.title).includes(q))
  })
  const showsSelf = $derived.by(() => {
    const q = fold(query.trim())
    return !!self && !!onPick && (!q || fold(SELF_TITLE).includes(q) || fold(self.name).includes(q))
  })
  const searchLabel = $derived(groups.length && !onPick ? 'Rechercher une personne ou une conversation' : 'Rechercher une personne')

  $effect(() => {
    if (autofocus) searchField?.focus()
  })

  function pick(id: Uuid) {
    if (disabled) return
    if (onPick) onPick(id)
    else selected = selected.includes(id) ? selected.filter((s) => s !== id) : [...selected, id]
  }

  function pickGroup(group: InviteGroup) {
    if (!disabled) selected = toggleGroup(selected, group.memberIds)
  }
</script>

{#snippet check(on: boolean)}
  <span class="check" class:on aria-hidden="true">
    {#if on}<svg viewBox="0 0 24 24" width="14" height="14"><path d="m5 12.5 4.5 4.5L19 7.5" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round" /></svg>{/if}
  </span>
{/snippet}

<input class="field search" type="search" placeholder={searchLabel} aria-label={searchLabel} bind:this={searchField} bind:value={query} />
<div class="lists">
  {#if shownGroups.length}
    <p class="section" aria-hidden="true">Conversations</p>
    <ul class="people" aria-label="Conversations">
      {#each shownGroups as group (group.id)}
        {@const on = isGroupPicked(selected, group.memberIds)}
        <li>
          <button type="button" class="person" role="checkbox" aria-checked={on} onclick={() => pickGroup(group)} {disabled} data-testid="invite-group">
            <Avatar name={group.title} mediaId={group.avatarMediaId} emoji={group.avatarEmoji} kind="group" size={34} />
            <span class="lines">
              <span class="name">{group.title}</span>
              <span class="count">{memberCountText(group.memberIds.length)}</span>
            </span>
            <span class="spacer"></span>
            {@render check(on)}
          </button>
        </li>
      {/each}
    </ul>
  {/if}
  <!-- A search that finds groups only says nothing about people. -->
  {#if !shownGroups.length || people.length}
    {#if shownGroups.length}<p class="section" aria-hidden="true">Personnes</p>{/if}
    <ul class="people" aria-label={label}>
      {#if showsSelf && self}
        <li>
          <button type="button" class="person" onclick={() => !disabled && self.onPick()} {disabled} data-testid="new-self">
            <Avatar name={self.name} mediaId={self.mediaId} size={34} />
            <span class="lines">
              <span class="name">{SELF_TITLE}</span>
              <span class="count">{SELF_SUBTITLE}</span>
            </span>
          </button>
        </li>
      {/if}
      {#each people as user (user.id)}
        {@const on = !onPick && selected.includes(user.id)}
        <li>
          <button type="button" class="person" class:on role={onPick ? undefined : 'checkbox'} aria-checked={onPick ? undefined : on}
            onclick={() => pick(user.id)} {disabled} data-testid="new-person">
            <Avatar name={user.display_name} mediaId={user.avatar_media_id} kind={user.kind === 'bot' ? 'bot' : 'person'} size={34} />
            <span class="name">{user.display_name}</span>
            {#if user.kind === 'bot'}<span class="tag">IA</span>{/if}
            <span class="spacer"></span>
            {#if !onPick}{@render check(on)}{/if}
          </button>
        </li>
      {:else}
        {#if !showsSelf}<li class="empty">{query.trim() ? `Personne ne s’appelle « ${query.trim()} ».` : emptyText}</li>{/if}
      {/each}
    </ul>
  {/if}
</div>

<style>
  .field::placeholder { color: var(--meta); opacity: 0.7; }
  .search { padding: 7px 10px; margin-bottom: 6px; }
  /* Only the lists scroll: what is above them stays in view. */
  .lists { margin: 0 -8px; padding: 0 4px; flex: 1; min-height: 120px; overflow-y: auto; }
  .people { list-style: none; margin: 0; padding: 0; }
  .section { margin: 8px 4px 2px; font-size: 0.8em; font-weight: 600; color: var(--meta); }
  .section:first-child { margin-top: 0; }
  .lines { display: grid; min-width: 0; }
  .count { font-size: 0.8em; color: var(--meta); }
  .person { width: 100%; display: flex; align-items: center; gap: 10px; min-height: 46px; padding: 4px; border: 0; border-radius: 8px; background: none; color: inherit; text-align: left; }
  .person:hover { background: var(--hover); }
  .person:disabled { cursor: default; opacity: 0.6; }
  .name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .tag { font-size: 0.72em; font-weight: 600; padding: 1px 6px; border-radius: 999px; color: var(--brand); background: color-mix(in srgb, var(--brand) 15%, transparent); }
  .spacer { flex: 1; }
  .check { width: 22px; height: 22px; flex: none; border-radius: 50%; border: 1.5px solid var(--border); display: grid; place-items: center; color: #fff; }
  .check.on { background: var(--brand); border-color: var(--brand); }
  .empty { padding: 20px 8px; color: var(--meta); text-align: center; font-size: 0.93em; }
</style>
