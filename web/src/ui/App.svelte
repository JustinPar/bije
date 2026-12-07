<script lang="ts">
  import { Api } from '../lib/api/client'
  import { browserCache, keptSessionAfter } from '../lib/store/cache'
  import { Session } from '../lib/session.svelte'
  import { openSession } from '../lib/push/webPush'
  import type { WebSession } from '../lib/api/types'
  import { router } from './router.svelte'
  import SignIn from './SignIn.svelte'
  import Register from './Register.svelte'
  import Main from './Main.svelte'
  import GetTheApp from './GetTheApp.svelte'
  import { isPhone, thisScreen } from './phone'

  const api = new Api()
  let session: Session | null = $state(null)
  let phase: 'loading' | 'signedOut' | 'signedIn' = $state('loading')

  function signedIn(web: WebSession) {
    session?.stop()
    const next = new Session(api, web.user, web.device_id)
    next.onSignedOut = () => {
      session = null
      phase = 'signedOut'
    }
    session = next
    phase = 'signedIn'
    if (router.route.name === 'invite') router.go('/', true)
  }

  async function signOut() {
    await session?.signOut()
    signedOut()
  }

  /** After a sign-out or the deletion of the account (#86): back to the sign-in screen. */
  function signedOut() {
    session = null
    phase = 'signedOut'
    router.go('/')
  }

  /** No session from the server: a 401 signs out, anything else opens the copy the browser kept (#70). */
  async function notSignedIn(error: unknown) {
    const kept = await keptSessionAfter(error, browserCache())
    if (kept) return signedIn({ user: kept.me, device_id: kept.deviceId })
    phase = 'signedOut'
  }

  // A phone gets the page that sends to the app: the site is for computers only.
  const phone = isPhone(thisScreen())
  // Without a session, this browser's push subscription goes (#70): it may be an earlier account's.
  if (!phone) openSession(api).then(signedIn, notSignedIn)
</script>

{#if phone}
  <GetTheApp code={router.route.name === 'invite' ? router.route.code : null} bijou={router.route.name === 'bijou'} />
{:else if phase === 'loading'}
  <div class="splash"><img src="/bije-logo.svg" alt="Bije" /></div>
{:else if phase === 'signedOut'}
  {#if router.route.name === 'invite'}
    <Register {api} code={router.route.code} onSignedIn={signedIn} />
  {:else}
    <SignIn {api} onSignedIn={signedIn} />
  {/if}
{:else if session}
  <Main {session} onSignOut={signOut} onAccountDeleted={signedOut} />
{/if}

<style>
  .splash { height: 100%; display: grid; place-items: center; }
  .splash img { width: 160px; opacity: 0.8; }
</style>
