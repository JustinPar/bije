import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Agent, ProxyAgent, fetch } from 'undici';
import { patient } from '../src/providers.ts';
import { fakeApi } from './fake.ts';

test('the time limits set on each request count through a proxy as well', async (t) => {
  // A short limit proves that ours is the one in force; the real one is none.
  const slow = await fakeApi(t, () => ({ body: 'ok', delayMs: 2_500 }));
  const limits = patient({ headersTimeout: 500, bodyTimeout: 0 });
  const direct = new Agent().compose(limits);
  const proxied = new ProxyAgent({ uri: slow.url, proxyTunnel: false }).compose(limits);
  const code = (promise: Promise<unknown>) => promise.then(() => 'answered', (e) => e.cause?.code);
  const [a, b] = await Promise.all([code(fetch(slow.url, { dispatcher: direct })), code(fetch('http://ollama.invalid/', { dispatcher: proxied }))]);
  assert.deepEqual([a, b], ['UND_ERR_HEADERS_TIMEOUT', 'UND_ERR_HEADERS_TIMEOUT']);
});
