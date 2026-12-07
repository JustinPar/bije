<script lang="ts">
  // Réglages, « Appareils » (#70): every device signed in to my account. « Révoquer » signs one out
  // for good; this browser's own ends the session here (after a confirmation).
  import { onMount } from 'svelte'
  import type { Device } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { deviceDetail, deviceTitle, sortedDevices } from '../lib/logic/devices'

  let { session }: { session: Session } = $props()

  let devices = $state<Device[] | null>(null)
  let error = $state('')
  let busy = $state<string | null>(null)
  let confirmingCurrent = $state(false)
  const now = new Date()

  async function load() {
    try {
      devices = sortedDevices(await session.devices())
      error = ''
    } catch {
      error = 'Impossible de charger les appareils.'
    }
  }

  onMount(() => void load())

  async function revoke(device: Device) {
    confirmingCurrent = false
    busy = device.id
    error = ''
    try {
      await session.revokeDevice(device)
      if (!device.current) await load()
    } catch {
      error = 'Déconnexion de l’appareil impossible. Réessaie.'
    } finally {
      busy = null
    }
  }
</script>

<section aria-labelledby="devices-title">
  <h3 id="devices-title">Appareils</h3>
  <p class="hint">Les appareils connectés à ton compte. « Révoquer » déconnecte l’appareil : il devra se reconnecter.</p>
  {#if devices === null && !error}
    <p class="loading">Chargement…</p>
  {:else if devices}
    <ul class="devices" data-testid="devices">
      {#each devices as device (device.id)}
        <li>
          <span class="icon" aria-hidden="true">
            {#if /iphone|android|téléphone/i.test(device.name ?? '')}
              <svg viewBox="0 0 24 24" width="18" height="18"><rect x="6.5" y="2.5" width="11" height="19" rx="2.5" fill="none" stroke="currentColor" stroke-width="1.8" /><path d="M10.5 18.5h3" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" /></svg>
            {:else}
              <svg viewBox="0 0 24 24" width="18" height="18"><rect x="3" y="4.5" width="18" height="12" rx="2" fill="none" stroke="currentColor" stroke-width="1.8" /><path d="M8 20h8M12 16.5V20" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" /></svg>
            {/if}
          </span>
          <span class="text">
            <span class="name">{deviceTitle(device)}{#if device.current}<span class="current">Cet appareil</span>{/if}</span>
            <span class="detail">{deviceDetail(device, now)}</span>
          </span>
          <button type="button" class="revoke" disabled={busy !== null} data-testid="device-revoke"
            onclick={() => (device.current ? (confirmingCurrent = true) : revoke(device))}>Révoquer</button>
        </li>
      {/each}
    </ul>
  {/if}
  {#if confirmingCurrent && devices}
    {@const current = devices.find((d) => d.current)}
    <div class="confirm" role="alertdialog" aria-labelledby="revoke-title">
      <p id="revoke-title" class="confirm-title">Déconnecter ce navigateur ?</p>
      <p class="confirm-message">Tu reviendras à l’écran de connexion.</p>
      <div class="actions">
        <button type="button" class="button-plain" onclick={() => (confirmingCurrent = false)}>Annuler</button>
        <button type="button" class="button-primary danger" onclick={() => current && revoke(current)}>Déconnecter</button>
      </div>
    </div>
  {/if}
  {#if error}<p class="error-text" role="alert">{error}</p>{/if}
</section>

<style>
  h3 { margin: 0 0 4px; font-size: 1em; }
  .hint { margin: 0 0 10px; color: var(--meta); font-size: 0.87em; }
  .loading { margin: 0; color: var(--meta); font-size: 0.93em; }
  .devices { list-style: none; margin: 0; padding: 0; border: 1px solid var(--border); border-radius: 12px; overflow: hidden; }
  .devices li { display: flex; align-items: center; gap: 12px; padding: 10px 12px; }
  .devices li + li { border-top: 1px solid var(--border); }
  .icon { flex: none; width: 34px; height: 34px; border-radius: 9px; display: grid; place-items: center; color: var(--brand); background: color-mix(in srgb, var(--brand) 12%, transparent); }
  .text { flex: 1; min-width: 0; display: grid; gap: 2px; }
  .name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .current { margin-left: 8px; font-size: 0.75em; font-weight: 600; padding: 1px 7px; border-radius: 999px; color: var(--brand); background: color-mix(in srgb, var(--brand) 14%, transparent); vertical-align: 1px; }
  .detail { color: var(--meta); font-size: 0.85em; }
  .revoke { flex: none; border: 0; background: none; color: var(--failure); font-weight: 500; font-size: 0.9em; padding: 6px 10px; border-radius: 8px; }
  .revoke:hover:not(:disabled) { background: color-mix(in srgb, var(--failure) 10%, transparent); }
  .revoke:disabled { opacity: 0.5; cursor: default; }
  .confirm { margin-top: 10px; padding: 14px 16px; border: 1px solid var(--border); border-radius: 12px; background: var(--bg); box-shadow: var(--shadow); }
  .confirm-title { margin: 0 0 4px; font-weight: 600; }
  .confirm-message { margin: 0 0 12px; color: var(--meta); }
  .actions { display: flex; justify-content: flex-end; gap: 8px; }
  .button-primary.danger { background: var(--failure); }
  .error-text { margin: 8px 0 0; }
</style>
