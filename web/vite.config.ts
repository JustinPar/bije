import { svelte } from '@sveltejs/vite-plugin-svelte'
import { defineConfig } from 'vitest/config'
import { API_PATHS } from './src/lib/api/proxyPaths.ts'

// In development the server runs on :8080 and Vite on :5173 (set the server's PUBLIC_URL to
// http://localhost:5173 so that the WebSocket's Origin check passes).
const target = process.env.BIJE_API ?? 'http://localhost:8080'

const NO_WEBSTORAGE = '--no-experimental-webstorage'

export default defineConfig({
  plugins: [svelte()],
  // Tests run Svelte's browser build, so that `$state` proxies behave as in the page.
  resolve: process.env.VITEST ? { conditions: ['browser'] } : undefined,
  server: {
    proxy: {
      // One whole segment per path: `/me` must not catch a future `/menu` of the page.
      [`^(${API_PATHS.join('|')})(/|\\?|$)`]: { target },
      '/ws': { target, ws: true },
    },
  },
  test: {
    include: ['src/**/*.test.ts'],
    environment: 'node',
    // Node 25 has its own localStorage, which hides jsdom's in the tests (#167). Older Node versions lack the flag.
    execArgv: process.allowedNodeEnvironmentFlags.has(NO_WEBSTORAGE) ? [NO_WEBSTORAGE] : [],
  },
})
