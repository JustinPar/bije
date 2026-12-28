import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { test, type TestContext } from 'node:test';
import { fileURLToPath } from 'node:url';
import type { Response } from '../src/protocol.ts';
import { chatAnswer, fakeApi, ollamaAnswer } from './fake.ts';

/** The real process, spoken to as the server does. */
async function start(t: TestContext) {
  const child = spawn(process.execPath, [fileURLToPath(new URL('../src/main.ts', import.meta.url))], { stdio: ['pipe', 'pipe', 'pipe'] });
  t.after(() => child.kill());
  let stderr = '';
  child.stderr.on('data', (d) => (stderr += d));
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();
  const next = async () => JSON.parse((await lines.next()).value ?? 'null') as Extract<Response, { id: number }> & { ready?: boolean };
  const say = (request: object) => child.stdin.write(`${JSON.stringify(request)}\n`);
  assert.equal((await next()).ready, true);
  return { child, next, say, stderr: () => stderr };
}

const request = { system: 's', messages: [{ role: 'user', content: 'Salut' }], maxTokens: 10 };

test('answers each request by its id, in the order they end', async (t) => {
  const api = await fakeApi(t, (seen) => ({ body: chatAnswer(seen.body.model), delayMs: seen.body.model === 'slow' ? 300 : 0 }));
  const { next, say } = await start(t);
  const config = { provider: 'openai-compatible', baseUrl: api.url };
  say({ id: 1, op: 'generate', config: { ...config, model: 'slow' }, request });
  say({ id: 2, op: 'generate', config: { ...config, model: 'fast' }, request });
  assert.deepEqual([await next(), await next()].map((r) => [r.id, 'ok' in r && 'text' in r.ok ? r.ok.text : r]), [[2, 'fast'], [1, 'slow']]);
});

test('a failure gives its kind; the provider’s words only when asked, and never the key', async (t) => {
  const api = await fakeApi(t, () => ({ status: 401, body: { error: { message: 'Incorrect API key provided: sk-test-12345678' } } }));
  const { next, say, stderr } = await start(t);
  const config = { provider: 'openai', baseUrl: api.url, model: 'm', apiKey: 'sk-test-12345678' };
  say({ id: 1, op: 'generate', config, request });
  assert.deepEqual(await next(), { id: 1, error: { kind: 'auth', status: 401 } });
  say({ id: 2, op: 'generate', config, request, withDetail: true });
  assert.deepEqual(await next(), { id: 2, error: { kind: 'auth', status: 401, detail: 'Incorrect API key provided: …' } });
  assert.doesNotMatch(stderr(), /sk-test/);
});

test('cancel, reachable, a bad line, then the end of stdin', async (t) => {
  const api = await fakeApi(t, (seen) => ({ body: ollamaAnswer({ content: 'x' }), delayMs: seen.url === '/api/tags' ? 0 : 10_000 }));
  const { child, next, say, stderr } = await start(t);
  const config = { provider: 'ollama', baseUrl: api.url, model: 'm' };
  say({ id: 1, op: 'generate', config, request });
  say({ id: 1, op: 'cancel' });
  assert.deepEqual(await next(), { id: 1, error: { kind: 'cancelled' } });
  child.stdin.write('pas du JSON\n');
  say({ id: 2, op: 'reachable', config });
  assert.deepEqual(await next(), { id: 2, ok: { reachable: true } });
  say({ id: 3, op: 'reachable', config: { ...config, baseUrl: 'http://127.0.0.1:1' } });
  assert.deepEqual(await next(), { id: 3, ok: { reachable: false } });
  assert.match(stderr(), /unreadable request/);
  const closed = new Promise((resolve) => child.on('exit', resolve));
  child.stdin.end();
  assert.equal(await closed, 0);
});
