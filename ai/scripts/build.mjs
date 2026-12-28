// One file, dist/bridge.mjs, with every dependency inside: the server ships it next to its binary (`ai/`), and the
// machine only needs Node. The licences of what it contains go beside it.
import { spawnSync } from 'node:child_process';
import { readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const root = fileURLToPath(new URL('..', import.meta.url));
rmSync(`${root}dist`, { recursive: true, force: true });
const { metafile } = await build({
  absWorkingDir: root,
  entryPoints: ['src/main.ts'],
  outfile: 'dist/bridge.mjs',
  bundle: true,
  platform: 'node',
  target: 'node22.13',
  format: 'esm',
  minifySyntax: true,
  minifyWhitespace: true,
  legalComments: 'none',
  metafile: true,
  // Some dependencies are CommonJS and `require` Node's own modules.
  banner: { js: "import { createRequire as __bijeRequire } from 'node:module';const require = __bijeRequire(import.meta.url);" },
  logLevel: 'info',
});

// `node_modules/@ai-sdk/openai/dist/index.js` → `node_modules/@ai-sdk/openai/`, nested copies included.
const packages = new Set(Object.keys(metafile.inputs).flatMap((path) => path.match(/^.*node_modules\/(?:@[^/]+\/)?[^/]+\//)?.[0] ?? []));
const licences = [...packages].sort().map((dir) => {
  const { name, version, license } = JSON.parse(readFileSync(`${root}${dir}package.json`, 'utf8'));
  const file = readdirSync(root + dir).find((f) => /^licen[cs]e/i.test(f));
  return `${name} ${version} (${license})\n\n${file ? readFileSync(root + dir + file, 'utf8').trim() : ''}\n`;
});
writeFileSync(`${root}dist/LICENSES.txt`, licences.join(`\n${'-'.repeat(80)}\n\n`));

// A bundle that does not start is a failed build: here, with the rights the server gives it.
const file = `${root}dist/bridge.mjs`;
const run = spawnSync(process.execPath, ['--permission', `--allow-fs-read=${root}dist/*`, file], { input: '', encoding: 'utf8', timeout: 20_000 });
if (!run.stdout.startsWith('{"ready":true')) {
  console.error(run.stdout, run.stderr);
  throw new Error('dist/bridge.mjs does not start');
}
