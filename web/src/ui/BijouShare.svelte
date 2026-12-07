<script lang="ts">
  // « Partager dans… » (docs/superpowers/specs/2026-10-20-bijoux-design.md): the card of a Bijou posted in one of my
  // conversations (not its own discussion), with « Inviter tous les membres de <nom> » for a private Bijou (on for
  // an organizer, off for a guest who may invite). One click on « Partager » posts one card (a `client_id` per
  // conversation while the dialog is open).
  import { untrack } from 'svelte'
  import type { Bijou, Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { bijouErrorMessage, inviteAllDefault } from '../lib/logic/bijou'
  import { fold } from '../lib/logic/listSearch'
  import { rows } from './rows'
  import Avatar from './Avatar.svelte'
  import KindIcon from './KindIcon.svelte'

  let { session, bijou, onDone, onClose }: { session: Session; bijou: Bijou; onDone: (conversationId: Uuid) => void; onClose: () => void } = $props()

  /** Read once: the switch keeps what it opened with. */
  const switchDefault = untrack(() => inviteAllDefault(bijou, session.me.id))
  let chosen = $state<Uuid | null>(null)
  let inviteAll = $state(switchDefault ?? false)
  let query = $state('')
  let sending = $state(false)
  let error = $state<string | null>(null)
  const clientIds = new Map<Uuid, string>()

  const list = $derived(
    rows(session.data, [], session.me.id, new Date())
      .filter((r) => r.id !== bijou.conversation_id && (!query.trim() || fold(r.title).includes(fold(query.trim())))),
  )
  const chosenTitle = $derived(list.find((r) => r.id === chosen)?.title ?? '')

  async function share() {
    if (!chosen || sending) return
    sending = true
    error = null
    const clientId = clientIds.get(chosen) ?? crypto.randomUUID().toLowerCase()
    clientIds.set(chosen, clientId)
    try {
      await session.shareBijou(bijou.id, chosen, switchDefault !== null && inviteAll, clientId)
      onDone(chosen)
    } catch (e) {
      error = bijouErrorMessage(e, 'Partage impossible. Réessaie.')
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
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="share-title" data-testid="bijou-share-dialog">
    <header>
      <h2 id="share-title">Partager dans…</h2>
      <button type="button" class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body">
      <input class="field search" type="search" placeholder="Rechercher une conversation" aria-label="Rechercher une conversation" bind:value={query} />
      <ul class="conversations" role="radiogroup" aria-label="Conversations">
        {#each list as row (row.id)}
          <li>
            <button type="button" class="conversation" class:on={chosen === row.id} role="radio" aria-checked={chosen === row.id}
              onclick={() => (chosen = row.id)} disabled={sending} data-testid="share-conversation">
              <Avatar name={row.title} mediaId={row.avatarMediaId} emoji={row.avatarEmoji} kind={row.kind} size={34} />
              <span class="name"><KindIcon kind={row.conversationKind} labelled />{row.title}</span>
              <span class="radio" class:on={chosen === row.id} aria-hidden="true"></span>
            </button>
          </li>
        {:else}
          <li class="empty">Aucune conversation.</li>
        {/each}
      </ul>
      {#if switchDefault !== null && chosen}
        <label class="toggle"><input type="checkbox" bind:checked={inviteAll} data-testid="share-invite-all" /> Inviter tous les membres de {chosenTitle}</label>
      {/if}
      {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    </div>
    <footer>
      <button type="button" class="button-plain" onclick={onClose}>Annuler</button>
      <button type="button" class="button-primary" onclick={share} disabled={!chosen || sending} data-testid="share-send">Partager</button>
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
  .body { flex: 1; min-height: 0; padding: 14px 20px 10px; display: flex; flex-direction: column; gap: 8px; }
  .search { padding: 7px 10px; }
  .field::placeholder { color: var(--meta); opacity: 0.7; }
  .conversations { list-style: none; margin: 0 -8px; padding: 0 4px; flex: 1; min-height: 120px; overflow-y: auto; }
  .conversation { width: 100%; display: flex; align-items: center; gap: 10px; min-height: 46px; padding: 4px; border: 0; border-radius: 8px; background: none; text-align: left; }
  .conversation:hover { background: var(--hover); }
  .conversation.on { background: var(--selected); }
  .name { flex: 1; min-width: 0; font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .radio { width: 20px; height: 20px; flex: none; border-radius: 50%; border: 1.5px solid var(--border); }
  .radio.on { border: 6px solid var(--brand); }
  .empty { padding: 20px 8px; color: var(--meta); text-align: center; }
  .toggle { display: flex; align-items: center; gap: 8px; font-weight: 500; cursor: pointer; padding: 6px 0; }
  .toggle input { width: 16px; height: 16px; margin: 0; accent-color: var(--brand); }
  footer { display: flex; justify-content: flex-end; gap: 8px; padding: 12px 20px; border-top: 1px solid var(--border); }
</style>
