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
  import FirstAccount from './FirstAccount.svelte'
  import { firstAccountMode, type FirstAccountMode } from '../lib/logic/setup'
  import { isPhone, thisScreen } from './phone'
  import { loadPublicServer, publicServer } from './publicServer.svelte'
  import { pageTitle } from '../lib/logic/serverInfo'

  const api = new Api()
  let session: Session | null = $state(null)
  let phase: 'loading' | 'signedOut' | 'signedIn' = $state('loading')
  /** A new server (spec 2026-12-27): the sign-in screen becomes « Ce serveur est neuf » until the first account. */
  let firstAccount: FirstAccountMode = $state('none')

  function signedIn(web: WebSession) {
    firstAccount = 'none'
    // A phone created the first account: it gets the page that sends to the app, the server is no longer new.
    if (phone) return
    session?.stop()
    const next = new Session(api, web.user, web.device_id)
    // Shown at once in the header; the session reads it again when it starts.
    next.serverInfo = publicServer.info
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
    // Asked only once signed out: `/auth/setup` counts against the sign-in's rate limit.
    if (router.route.name !== 'invite') firstAccount = await firstAccountMode(() => api.authSetup())
    phase = 'signedOut'
  }

  // The server's name and logo on the screens before signing in, and as the tab's title there.
  void loadPublicServer(api)
  $effect(() => {
    if (phase !== 'signedIn') document.title = pageTitle(publicServer.info?.name ?? null, 0)
  })

  // A phone gets the page that sends to the app: the site is for computers only.
  const phone = isPhone(thisScreen())
  // Without a session, this browser's push subscription goes (#70): it may be an earlier account's.
  if (!phone) openSession(api).then(signedIn, notSignedIn)
  // The first account is created more easily from a browser, a phone's included.
  else if (router.route.name !== 'invite') firstAccountMode(() => api.authSetup()).then((mode) => (firstAccount = mode))
</script>

{#if firstAccount !== 'none' && router.route.name !== 'invite' && (phone || phase === 'signedOut')}
  <FirstAccount {api} withCode={firstAccount === 'setupCode'} onSignedIn={signedIn} />
{:else if phone}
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
