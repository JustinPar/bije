// The local server the end-to-end tests run against: a fresh database, the built site, port 8399.
// BIJE_E2E_PORT moves the ports, the database and the media folder, so that two runs can go side by side.
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { tmpdir } from 'node:os'

const OTHER_PORT = process.env.BIJE_E2E_PORT
export const PORT = Number(OTHER_PORT ?? 8399)
export const BASE = `http://localhost:${PORT}`
export const SERVER = fileURLToPath(new URL('../../server/target/debug/server', import.meta.url))
export const WHISPER_PORT = PORT - 1
export const KLIPY_PORT = PORT - 2
export const PUSH_PORT = PORT - 3
export const DATABASE = OTHER_PORT ? `bije_web_e2e_${OTHER_PORT}` : 'bije_web_e2e'
const MEDIA = `${tmpdir()}/bije-web-e2e-media${OTHER_PORT ? `-${OTHER_PORT}` : ''}`

export const serverEnv: Record<string, string> = {
  ...(process.env as Record<string, string>),
  DATABASE_URL: `postgres://localhost/${DATABASE}`,
  BIND_ADDR: `127.0.0.1:${PORT}`,
  PUBLIC_URL: BASE,
  WEB_DIR: fileURLToPath(new URL('../dist', import.meta.url)),
  MEDIA_DIR: MEDIA,
  AI_PROVIDER: 'none',
  // The AI process (cd ai && npm run build), for the tests that choose an AI in « Mon serveur » (server-ai.spec.ts).
  AI_DIR: fileURLToPath(new URL('../../ai/dist', import.meta.url)),
  AI_SETTINGS_KEY_PATH: `${MEDIA}/ai-settings.key`,
  WHISPER_URL: `http://127.0.0.1:${WHISPER_PORT}/inference`,
  WHISPER_TIMEOUT_SECS: '10',
  // The fake Klipy (#13); its files are on 127.0.0.1, which the anti-SSRF client allows only here.
  KLIPY_API_KEY: 'test',
  KLIPY_API_URL: `http://127.0.0.1:${KLIPY_PORT}/api/v1`,
  KLIPY_FILE_HOST: '127.0.0.1',
  KLIPY_ALLOW_PRIVATE: 'true',
  // Web Push (#70): a key made at startup, and the fake push service on 127.0.0.1 (fake-push.mjs).
  WEB_PUSH_KEY_PATH: `${MEDIA}/web-push-vapid.pem`,
  WEB_PUSH_ALLOW_ANY_ENDPOINT: 'true',
  APNS_KEY_PATH: '',
  AUTH_RATE_BURST: '1000',
  AUTH_RATE_REFILL_SECS: '1',
  RUST_LOG: 'warn',
}

/** A fresh invite link, made by the server's CLI. */
export function invite(uses = 1): string {
  return execFileSync(SERVER, ['invite', String(uses), '7'], { env: serverEnv }).toString().trim()
}
