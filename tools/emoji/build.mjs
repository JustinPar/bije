// Builds emoji.json, the list behind the composer's « :nom » menu (#160), and writes the same file
// into each client. Source: emoji-picker-element-data (a dependency of the web client): Slack's codes
// (`iamcal`) and the French names and keywords (CLDR, via emojibase).
// Run from the repository root: `node tools/emoji/build.mjs` (after `npm ci` in web/).
// Spec: docs/superpowers/specs/2026-10-15-composer-autocomplete-design.md.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '../..')
const data = join(root, 'web/node_modules/emoji-picker-element-data')
const read = (path) => JSON.parse(readFileSync(join(data, path), 'utf8'))

/** Newest Unicode emoji version every client can draw. */
const MAX_VERSION = 15
/** Emojibase group of the skin tone and hair components, never offered alone. */
const COMPONENTS = 2

export const OUTPUTS = [
  'web/src/lib/logic/emoji.json',
  'ios/BijeKit/Sources/BijeKit/Resources/emoji.json',
  'android/kit/src/main/resources/emoji.json',
]

export function build() {
  const french = new Map(read('fr/emojibase/data.json').map((e) => [e.order, e]))
  const entries = read('en/iamcal/data.json')
    .filter((e) => e.shortcodes?.length && e.version <= MAX_VERSION && e.group !== COMPONENTS)
    .sort((a, b) => a.order - b.order)
    .map((e) => {
      const fr = french.get(e.order)
      const keywords = fr ? [...new Set([fr.annotation, ...(fr.tags ?? [])])] : []
      return JSON.stringify({ e: e.emoji, n: e.shortcodes, k: keywords })
    })
  // One emoji per line, for readable diffs.
  return `[\n${entries.join(',\n')}\n]\n`
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const json = build()
  for (const output of OUTPUTS) {
    mkdirSync(dirname(join(root, output)), { recursive: true })
    writeFileSync(join(root, output), json)
  }
  console.log(`${json.split('\n').length - 3} emojis written to ${OUTPUTS.length} clients`)
}
