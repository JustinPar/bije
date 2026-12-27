<script lang="ts">
  // Réglages, « Mon serveur » (spec 2026-12-27, « La pastille d'un serveur »): for the server's administrator only. Its
  // logo, name, short name and colour, seen by every member; a preview shows the badge as the apps draw it.
  import { untrack } from 'svelte'
  import type { Session } from '../lib/session.svelte'
  import type { ServerInfo } from '../lib/api/types'
  import { MY_SERVER_TEXT as T, SERVER_PALETTE, serverInfoChanges, serverNameError, serverSettingsError, serverShortNameError } from '../lib/logic/serverInfo'
  import { toSquareJpeg, UnreadableImage } from './image'
  import ServerBadge from './ServerBadge.svelte'

  let { session, info }: { session: Session; info: ServerInfo } = $props()

  let name = $state(untrack(() => info.name))
  let shortName = $state(untrack(() => info.short_name))
  let color: string | null = $state(untrack(() => info.color?.toLowerCase() ?? null))
  let busy = $state(false)
  let error = $state('')
  let picker: HTMLInputElement

  const problem = $derived(serverNameError(name) ?? serverShortNameError(shortName))
  const changes = $derived(serverInfoChanges(info, { name, short_name: shortName, color }))
  const changed = $derived(Object.keys(changes).length > 0)
  /** What the members would see: the form's values on the current icon. */
  const preview = $derived({ ...info, name: name.trim() || info.name, short_name: shortName.trim() || info.short_name, color })

  /** « Aucune » (`null`: the colour derived from the address applies), then the palette. */
  const colorOptions: { hex: string | null; name: string }[] = [{ hex: null, name: T.noColor }, ...SERVER_PALETTE]
  let palette: HTMLDivElement

  /** A radio group (WAI-ARIA): one tab stop, the checked colour; the arrows check the next or previous one. */
  function paletteKey(event: KeyboardEvent) {
    const at = colorOptions.findIndex((o) => o.hex === color)
    const last = colorOptions.length - 1
    const to = { ArrowRight: at + 1, ArrowDown: at + 1, ArrowLeft: at - 1, ArrowUp: at - 1, Home: 0, End: last }[event.key]
    if (to === undefined) return
    event.preventDefault()
    const index = to > last ? 0 : to < 0 ? last : to
    color = colorOptions[index].hex
    palette.querySelectorAll<HTMLElement>('[role="radio"]')[index]?.focus()
  }

  async function run(action: () => Promise<void>) {
    busy = true
    error = ''
    try {
      await action()
    } catch (e) {
      error = e instanceof UnreadableImage ? 'Ce format d’image n’est pas pris en charge par ton navigateur.' : serverSettingsError(e)
    } finally {
      busy = false
    }
  }

  function save(event: SubmitEvent) {
    event.preventDefault()
    if (problem) {
      error = problem
      return
    }
    void run(async () => {
      await session.updateServerInfo(changes)
      const saved = session.serverInfo ?? info
      name = saved.name
      shortName = saved.short_name
      color = saved.color?.toLowerCase() ?? null
    })
  }

  function picked() {
    const file = picker.files?.[0]
    picker.value = ''
    if (file) void run(async () => session.setServerIcon(await toSquareJpeg(file)))
  }
</script>

<section aria-labelledby="my-server-title" data-testid="my-server">
  <h3 id="my-server-title">{T.title}</h3>
  <div class="logo">
    <ServerBadge info={preview} size={64} />
    <div class="logo-actions">
      <span class="label">{T.logo}</span>
      <div>
        <button type="button" class="button-plain" onclick={() => picker.click()} disabled={busy} data-testid="my-server-choose-photo">{T.choosePhoto}</button>
        {#if info.icon_url}
          <button type="button" class="button-plain danger" onclick={() => run(() => session.removeServerIcon())} disabled={busy} data-testid="my-server-remove-photo">{T.removePhoto}</button>
        {/if}
      </div>
    </div>
    <input bind:this={picker} type="file" accept="image/*" hidden onchange={picked} data-testid="my-server-photo-picker" />
  </div>

  <form onsubmit={save}>
    <label for="my-server-name">{T.name}</label>
    <input id="my-server-name" class="field" bind:value={name} autocomplete="off" data-testid="my-server-name" />

    <label for="my-server-short-name">{T.shortName}</label>
    <input id="my-server-short-name" class="field" bind:value={shortName} autocomplete="off" aria-describedby="my-server-short-hint" data-testid="my-server-short-name" />
    <p class="hint" id="my-server-short-hint">{T.shortNameHint}</p>

    <span class="label" id="my-server-color-label">{T.color}</span>
    <div class="palette" role="radiogroup" aria-labelledby="my-server-color-label" bind:this={palette}>
      {#each colorOptions as option (option.hex ?? 'none')}
        <button
          type="button" class="swatch" class:none={option.hex === null} role="radio" aria-checked={color === option.hex} aria-label={option.name}
          tabindex={color === option.hex ? 0 : -1} title={option.name} style:background={option.hex} onclick={() => (color = option.hex)} onkeydown={paletteKey}
          data-testid="my-server-color"
        >
          {#if color === option.hex}<svg viewBox="0 0 24 24" width="16" height="16" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5" fill="none" stroke={option.hex ? '#fff' : 'currentColor'} stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" /></svg>{/if}
        </button>
      {/each}
    </div>

    <span class="label">{T.preview}</span>
    <div class="preview" data-testid="my-server-preview">
      <span class="chip"><ServerBadge info={preview} size={20} /><span>{preview.short_name}</span></span>
      <span class="row"><ServerBadge info={preview} size={36} /><span class="row-name">{preview.name}</span></span>
    </div>

    <p class="hint">{T.visibleToAll}</p>
    {#if error}<p class="error-text" role="alert">{error}</p>{/if}
    <div class="actions">
      <button type="submit" class="button-primary" disabled={busy || !changed || problem !== null} data-testid="my-server-save">{T.save}</button>
    </div>
  </form>
</section>

<style>
  h3 { margin: 0 0 12px; font-size: 1em; }
  .logo { display: flex; align-items: center; gap: 16px; margin-bottom: 14px; }
  .logo-actions { display: grid; gap: 2px; }
  .logo-actions > div { display: flex; margin-left: -8px; }
  .danger { color: var(--failure); }
  .button-plain:disabled { opacity: 0.5; cursor: default; }
  form { display: grid; gap: 6px; }
  label, .label { font-weight: 600; font-size: 0.93em; margin-top: 8px; }
  .hint { margin: 0; color: var(--meta); font-size: 0.85em; }
  .palette { display: flex; flex-wrap: wrap; gap: 10px; }
  .swatch { width: 32px; height: 32px; border-radius: 50%; border: 0; padding: 0; display: grid; place-items: center; cursor: pointer; }
  .swatch.none { background: transparent; color: var(--text); box-shadow: inset 0 0 0 2px var(--border); background-image: linear-gradient(135deg, transparent 46%, var(--meta) 46%, var(--meta) 54%, transparent 54%); }
  .swatch[aria-checked='true'] { outline: 2px solid var(--text); outline-offset: 2px; }
  .swatch:focus-visible { outline: 2px solid var(--brand); outline-offset: 3px; }
  .preview { display: flex; align-items: center; gap: 16px; padding: 10px 12px; border: 1px solid var(--border); border-radius: 10px; }
  .chip { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px 4px 4px; border-radius: 999px; background: var(--hover); font-size: 0.9em; }
  .row { display: inline-flex; align-items: center; gap: 10px; min-width: 0; }
  .row-name { font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .error-text { margin: 4px 0 0; }
  .actions { display: flex; justify-content: flex-end; margin-top: 6px; }
</style>
