import { defineConfig } from '@playwright/test'
import { BASE } from './e2e/env'

// Needs: Postgres running, the server built (`cargo build` in server/) and the site built (`npm run build`).
export default defineConfig({
  testDir: 'e2e',
  workers: 1,
  timeout: 60_000,
  use: { baseURL: BASE, locale: 'fr-FR', timezoneId: 'Europe/Paris', trace: 'retain-on-failure' },
  webServer: { command: 'bash e2e/server.sh', url: `${BASE}/health`, reuseExistingServer: false, timeout: 60_000 },
})
