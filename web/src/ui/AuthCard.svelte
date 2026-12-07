<script lang="ts">
  import type { Snippet } from 'svelte'
  let { children }: { children: Snippet } = $props()
</script>

<main class="auth">
  <div class="card">
    <img class="logo" src="/bije-logo.svg" alt="Bije" />
    {@render children()}
  </div>
</main>

<style>
  .auth { height: 100%; display: grid; place-items: center; background: var(--sidebar); overflow: auto; }
  .card { width: min(380px, 100% - 32px); background: var(--bg); border-radius: 16px; padding: 28px; box-shadow: var(--shadow); display: grid; gap: 14px; }
  .logo { width: 140px; justify-self: center; margin-bottom: 6px; }
</style>
