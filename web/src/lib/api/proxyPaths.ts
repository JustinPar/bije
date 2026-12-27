// The API's top-level paths, relayed by Vite's dev server to the Rust server (see `vite.config.ts`).
// `proxyPaths.test.ts` checks that every path `client.ts` calls is here.
// `/agenda` is the calendar feed: calendar apps fetch it from the server's PUBLIC_URL.
export const API_PATHS = [
  '/agenda',
  '/auth',
  '/bijoux',
  '/commands',
  '/conditions.html',
  '/confidentialite.html',
  '/conversations',
  '/devices',
  '/gifs',
  '/health',
  '/invites',
  '/me',
  '/media',
  '/messages',
  '/quick-reactions',
  '/reminders',
  '/search',
  '/server',
  '/settings',
  '/support.html',
  '/sync',
  '/translation',
  '/users',
]
