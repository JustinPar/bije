import { createServer, type IncomingHttpHeaders } from 'node:http';
import type { AddressInfo } from 'node:net';
import type { TestContext } from 'node:test';

export interface Seen {
  method: string;
  url: string;
  headers: IncomingHttpHeaders;
  // biome-ignore lint: whatever the provider's API takes.
  body: any;
}

export interface Reply {
  status?: number;
  body: unknown;
  headers?: Record<string, string>;
  delayMs?: number;
}

/** A provider's API on 127.0.0.1: answers each request with `reply` and remembers it. Closed at the end of the test. */
export async function fakeApi(t: TestContext, reply: (seen: Seen, n: number) => Reply) {
  const requests: Seen[] = [];
  const server = createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString();
      const seen: Seen = { method: req.method ?? '', url: req.url ?? '', headers: req.headers, body: raw ? JSON.parse(raw) : undefined };
      requests.push(seen);
      const { status = 200, body, headers, delayMs = 0 } = reply(seen, requests.length);
      setTimeout(() => {
        res.writeHead(status, { 'content-type': 'application/json', ...headers });
        res.end(typeof body === 'string' ? body : JSON.stringify(body));
      }, delayMs);
    });
  });
  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  return { url: `http://127.0.0.1:${(server.address() as AddressInfo).port}`, requests };
}

// One plain answer in each provider's own shape.

export const anthropicAnswer = (content: unknown[], stop_reason = 'end_turn') => ({
  id: 'msg_1', type: 'message', role: 'assistant', model: 'claude-test', content, stop_reason, stop_sequence: null,
  usage: { input_tokens: 12, output_tokens: 5 },
});
export const openaiAnswer = (output: unknown[]) => ({
  id: 'resp_1', object: 'response', created_at: 1_790_000_000, model: 'gpt-test', status: 'completed', output,
  usage: { input_tokens: 12, output_tokens: 5, input_tokens_details: { cached_tokens: 0 }, output_tokens_details: { reasoning_tokens: 0 } },
});
export const openaiText = (text: string, annotations: unknown[] = []) => ({
  id: 'msg_1', type: 'message', role: 'assistant', status: 'completed', content: [{ type: 'output_text', text, annotations }],
});
export const googleAnswer = (text: string, more: object = {}) => ({
  candidates: [{ content: { role: 'model', parts: [{ text }] }, finishReason: 'STOP', index: 0, ...more }],
  usageMetadata: { promptTokenCount: 12, candidatesTokenCount: 5, totalTokenCount: 17 },
});
export const chatAnswer = (content: string) => ({
  id: 'chat_1', object: 'chat.completion', created: 1_790_000_000, model: 'test',
  choices: [{ index: 0, message: { role: 'assistant', content }, finish_reason: 'stop' }],
  usage: { prompt_tokens: 12, completion_tokens: 5, total_tokens: 17 },
});
export const ollamaAnswer = (message: object) => ({
  model: 'gemma', created_at: '2026-12-28T10:00:00Z', message: { role: 'assistant', content: '', ...message },
  done: true, done_reason: 'stop', prompt_eval_count: 12, eval_count: 5,
});
