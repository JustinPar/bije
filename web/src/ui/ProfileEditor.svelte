<script lang="ts">
  // Réglages, « Profil »: my photo and my name, seen by everyone (#70). The photo becomes a JPEG here,
  // the server crops its square thumbnail; a click on it shows it large (#28).
  import { untrack } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import { displayNameError, profileError } from '../lib/logic/profile'
  import Avatar from './Avatar.svelte'
  import PhotoViewer from './PhotoViewer.svelte'
  import { toJpeg, UnreadableImage } from './image'

  let { session }: { session: Session } = $props()

  let name = $state(untrack(() => session.me.display_name))
  let busy = $state(false)
  let error = $state('')
  let viewing = $state(false)
  let picker: HTMLInputElement
  const changed = $derived(name.trim() !== '' && name.trim() !== session.me.display_name)

  async function run(action: () => Promise<void>) {
    busy = true
    error = ''
    try {
      await action()
    } catch (e) {
      error = e instanceof UnreadableImage ? 'Ce format d’image n’est pas pris en charge par ton navigateur.' : profileError(e)
    } finally {
      busy = false
    }
  }

  function saveName(event: SubmitEvent) {
    event.preventDefault()
    const problem = displayNameError(name)
    if (problem) {
      error = problem
      return
    }
    void run(async () => {
      await session.updateDisplayName(name)
      name = session.me.display_name
    })
  }

  function picked() {
    const file = picker.files?.[0]
    picker.value = ''
    if (file) void run(async () => session.setAvatar(await toJpeg(file)))
  }
</script>

<section aria-labelledby="profile-title">
  <h3 id="profile-title">Profil</h3>
  <div class="identity">
    {#if session.me.avatar_media_id}
      <button type="button" class="photo" onclick={() => (viewing = true)} aria-label="Voir ma photo en grand" data-testid="profile-photo">
        <Avatar name={session.me.display_name} mediaId={session.me.avatar_media_id} size={64} />
      </button>
    {:else}
      <Avatar name={session.me.display_name} size={64} />
    {/if}
    <div class="photo-actions">
      <button type="button" class="button-plain" onclick={() => picker.click()} disabled={busy} data-testid="profile-change-photo">Changer la photo</button>
      {#if session.me.avatar_media_id}
        <button type="button" class="button-plain danger" onclick={() => run(() => session.removeAvatar())} disabled={busy} data-testid="profile-remove-photo">Retirer la photo</button>
      {/if}
    </div>
    <input bind:this={picker} type="file" accept="image/*" hidden onchange={picked} data-testid="profile-photo-picker" />
  </div>
  <form class="name" onsubmit={saveName}>
    <label for="profile-name">Ton nom</label>
    <div class="name-row">
      <input id="profile-name" class="field" bind:value={name} maxlength="40" autocomplete="username" data-testid="profile-name" />
      {#if changed}<button type="submit" class="button-primary" disabled={busy} data-testid="profile-save">Enregistrer</button>{/if}
    </div>
    <p class="hint">Tout le monde le voit, dans les conversations et les mentions.</p>
  </form>
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
</section>

{#if viewing && session.me.avatar_media_id}
  <PhotoViewer mediaId={session.me.avatar_media_id} date={new Date()} label="Photo de profil de {session.me.display_name}" onClose={() => (viewing = false)} />
{/if}

<style>
  h3 { margin: 0 0 12px; font-size: 1em; }
  .identity { display: flex; align-items: center; gap: 16px; }
  .photo { border: 0; padding: 0; background: none; border-radius: 50%; display: grid; }
  .photo:hover { filter: brightness(0.92); }
  .photo-actions { display: flex; flex-direction: column; align-items: flex-start; margin-left: -8px; }
  .danger { color: var(--failure); }
  .button-plain:disabled { opacity: 0.5; cursor: default; }
  .name { margin-top: 16px; }
  label { display: block; margin-bottom: 6px; font-weight: 600; font-size: 0.93em; }
  .name-row { display: flex; gap: 8px; }
  .name-row .button-primary { flex: none; }
  .hint { margin: 6px 0 0; color: var(--meta); font-size: 0.85em; }
  .error-text { margin: 10px 0 0; }
</style>
