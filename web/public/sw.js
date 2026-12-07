// Bije's service worker (#70, spec docs/superpowers/specs/2026-10-16-web-push-design.md): shows the
// server's Web Push notifications while the tab is closed, and opens the conversation on a click.
// The payload: {"type":"message","title","body","conversation_id","seq","message_id"}; a Bijou notice
// (docs/superpowers/specs/2026-10-20-bijoux-design.md) is {"type":"bijou","title","body","bijou_id","bijou_event"}
// (`bijou_event`: "changed", "cancelled", "invited", "reminder" or "uninvited") and opens the Bijou; a « Qui est chaud ? »
// suggestion is a `message` with its `conversation_id` only (opens the conversation).
// A new time or place (`bijou_event: "changed"`) of a Bijou added to a calendar from this browser (#255) gets the
// « Mettre à jour dans mon agenda » button where the browser shows buttons (Chrome, Edge); it opens the Bijou's page,
// whose banner re-adds it.

/** Written by the page (`mirrorCalendarAdded` in src/lib/push/webPush.ts). */
const CALENDAR_CACHE = 'bije-calendar'
const CALENDAR_ADDED_URL = '/__bije/calendar-added'

async function addedToCalendar(bijouId) {
  try {
    const response = await (await caches.open(CALENDAR_CACHE)).match(CALENDAR_ADDED_URL)
    const ids = response ? await response.json() : []
    return Array.isArray(ids) && ids.includes(bijouId)
  } catch {
    return false
  }
}

self.addEventListener('install', () => self.skipWaiting())
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()))

self.addEventListener('push', (event) => {
  let data = {}
  try {
    data = event.data ? event.data.json() : {}
  } catch {
    data = {}
  }
  // Browsers require a notification for every push: an unknown payload still shows one.
  const title = typeof data.title === 'string' ? data.title : 'Bije'
  const bijouId = data.type === 'bijou' && typeof data.bijou_id === 'string' ? data.bijou_id : null
  event.waitUntil((async () => {
    const calendar = bijouId && data.bijou_event === 'changed' && (await addedToCalendar(bijouId))
    await self.registration.showNotification(title, {
      body: typeof data.body === 'string' ? data.body : '',
      icon: '/bije-logo.svg',
      // The tab's own notification of the same message has this tag too: never shown twice. A Bijou's notices
      // replace one another.
      tag: data.message_id || (data.type === 'bijou' && data.bijou_id ? `bijou-${data.bijou_id}` : undefined),
      data: data.type === 'bijou' && data.bijou_id
        ? { bijou_id: data.bijou_id }
        : { conversation_id: data.conversation_id ?? null, message_id: data.message_id ?? null, seq: data.seq ?? null },
      // Ignored by the browsers without buttons (Safari, Firefox): the click on the notice opens the same page.
      ...(calendar ? { actions: [{ action: 'calendar', title: 'Mettre à jour dans mon agenda' }] } : {}),
    })
  })())
})

// The calendar button and the notice itself both open the Bijou: its page holds the « Mettre à jour » button (a
// download or a Google Calendar tab needs a click in the page).
self.addEventListener('notificationclick', (event) => {
  event.notification.close()
  const { conversation_id: conversationId, message_id: messageId, bijou_id: bijouId } = event.notification.data || {}
  event.waitUntil(
    (async () => {
      const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true })
      const tab = windows.find((client) => new URL(client.url).origin === self.location.origin)
      if (tab) {
        await tab.focus()
        if (bijouId) tab.postMessage({ type: 'open', bijou_id: bijouId })
        else if (conversationId) tab.postMessage({ type: 'open', conversation_id: conversationId, message_id: messageId })
        return
      }
      const path = bijouId ? `/b/${bijouId}` : conversationId ? `/c/${conversationId}${messageId ? `?message=${messageId}` : ''}` : '/'
      await self.clients.openWindow(path)
    })(),
  )
})

// The browser renewed the subscription: hand the new one to the server (the session cookie travels).
self.addEventListener('pushsubscriptionchange', (event) => {
  event.waitUntil(
    (async () => {
      const key = event.oldSubscription && event.oldSubscription.options.applicationServerKey
      const subscription =
        event.newSubscription || (key ? await self.registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key }) : null)
      if (!subscription) return
      await fetch('/devices/push-token', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/json', 'X-Bije-Client': 'web' },
        body: JSON.stringify({ web_push: subscription.toJSON() }),
      })
    })(),
  )
})
