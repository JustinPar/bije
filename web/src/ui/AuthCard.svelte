<script lang="ts">
  // The card of the sign-in, sign-up and « Ce serveur est neuf » screens: the server's logo and name (spec 2026-12-27)
  // once known, else Bije's logo.
  import type { Snippet } from 'svelte'
  import { publicServer } from './publicServer.svelte'
  import ServerBadge from './ServerBadge.svelte'
  let { children }: { children: Snippet } = $props()
</script>

<main class="auth">
  <div class="card">
    {#if publicServer.info}
      <div class="server" data-testid="auth-server">
        <ServerBadge info={publicServer.info} size={56} />
        <p class="server-name">{publicServer.info.name}</p>
      </div>
    {:else}
      <img class="logo" src="/bije-logo.svg" alt="Bije" />
    {/if}
    {@render children()}
  </div>
</main>

<style>
  .auth { height: 100%; display: grid; place-items: center; background: var(--sidebar); overflow: auto; }
  .card { width: min(380px, 100% - 32px); background: var(--bg); border-radius: 16px; padding: 28px; box-shadow: var(--shadow); display: grid; gap: 14px; }
  .logo { width: 140px; justify-self: center; margin-bottom: 6px; }
  .server { display: grid; justify-items: center; gap: 8px; margin-bottom: 6px; }
  .server-name { margin: 0; font-weight: 700; font-size: 1.05em; text-align: center; overflow-wrap: anywhere; }
</style>
