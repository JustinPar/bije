<script lang="ts">
  import AuthCard from './AuthCard.svelte'

  /** The invite code when the page was opened from an invite link; `bijou` when from a Bijou's link (`/b/<id>`). */
  let { code, bijou = false }: { code: string | null; bijou?: boolean } = $props()
  let copied = $state(false)
  const link = $derived(code ? `${location.origin}/invite/${code}` : '')

  async function copy() {
    try {
      await navigator.clipboard.writeText(link)
      copied = true
    } catch {
      copied = false
    }
  }
</script>

<!-- Phones get the app, not the site (see phone.ts). -->
<AuthCard>
  <div class="get-app" data-testid="get-the-app">
    <h1>Bije s'utilise avec l'app sur téléphone</h1>
    <p>Sur ordinateur, Bije marche dans le navigateur. Sur téléphone, installe l'app&nbsp;:</p>
    <ul>
      <li><strong>iPhone</strong>&nbsp;: demande à rejoindre la bêta TestFlight.</li>
      <li><strong>Android</strong>&nbsp;: demande une invitation à la bêta Android (un e-mail Google suffit).</li>
    </ul>
    <p class="muted">À demander à la personne qui t'a invité.</p>
    {#if bijou}
      <!-- The apps open this link themselves (universal and verified links); here, the phone did not hand it over. -->
      <p class="muted" data-testid="get-the-app-bijou">Ce lien ouvre un Bijou dans l'app. Si elle est déjà installée, appuie longuement sur le lien et choisis «&nbsp;Ouvrir dans Bije&nbsp;».</p>
    {/if}
    {#if code}
      <div class="invite">
        <p>Ton lien d'invitation&nbsp;:</p>
        <code>{link}</code>
        <button class="button-primary" type="button" onclick={copy}>{copied ? 'Lien copié' : 'Copier le lien'}</button>
        <p class="muted">Une fois l'app installée, rouvre ce lien ou colle-le dans le premier champ de l'app.</p>
      </div>
    {/if}
  </div>
</AuthCard>

<style>
  .get-app { display: grid; gap: 10px; text-align: left; }
  h1 { font-size: 1.15rem; margin: 0; text-align: center; }
  p, ul { margin: 0; }
  ul { padding-left: 1.2em; display: grid; gap: 4px; }
  .muted { color: var(--meta); font-size: 0.9rem; }
  .invite { display: grid; gap: 8px; margin-top: 6px; }
  code { word-break: break-all; background: var(--sidebar); padding: 8px; border-radius: 8px; font-size: 0.85rem; }
</style>
