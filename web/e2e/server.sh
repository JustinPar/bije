#!/usr/bin/env bash
# Started by Playwright (playwright.config.ts): a fresh database, then the server with the built site.
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/opt/postgresql@16/bin:$PATH"
# Same names as env.ts (BIJE_E2E_PORT: a second run beside the first).
suffix="${BIJE_E2E_PORT:+_$BIJE_E2E_PORT}"
dropdb --if-exists "bije_web_e2e$suffix"
createdb "bije_web_e2e$suffix"
rm -rf "${TMPDIR:-/tmp}/bije-web-e2e-media${BIJE_E2E_PORT:+-$BIJE_E2E_PORT}"
exec node --experimental-strip-types -e "
import('./env.ts').then(({ SERVER, serverEnv, WHISPER_PORT, KLIPY_PORT, PUSH_PORT }) => {
  const { spawn } = require('node:child_process')
  const whisper = spawn('node', ['fake-whisper.mjs', String(WHISPER_PORT)], { stdio: 'inherit' })
  const klipy = spawn('node', ['fake-klipy.mjs', String(KLIPY_PORT)], { stdio: 'inherit' })
  const push = spawn('node', ['fake-push.mjs', String(PUSH_PORT)], { stdio: 'inherit' })
  const child = spawn(SERVER, [], { env: serverEnv, stdio: 'inherit' })
  for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => { whisper.kill(signal); klipy.kill(signal); push.kill(signal); child.kill(signal) })
  child.on('exit', (code) => { whisper.kill(); klipy.kill(); push.kill(); process.exit(code ?? 0) })
})"
