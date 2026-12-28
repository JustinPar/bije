import { createInterface } from 'node:readline';
import { readable } from './errors.ts';
import { CallFailed, generate } from './generate.ts';
import type { Config, Request, Response } from './protocol.ts';
import { reachable } from './reachable.ts';

// stdout carries the answers, and nothing else may write there.
const send = (response: Response) => process.stdout.write(`${JSON.stringify(response)}\n`);
console.log = console.info = console.debug = (...args: unknown[]) => console.error(...args);
// The SDK prints its warnings (« temperature is not supported »…): known, and of no use in the server's journal.
(globalThis as { AI_SDK_LOG_WARNINGS?: boolean }).AI_SDK_LOG_WARNINGS = false;

// An SDK error carries the whole request: only its name and where it happened may reach the journal, never people's messages.
const crash = (error: unknown) => {
  const frames = error instanceof Error ? (error.stack ?? '').split('\n').filter((l) => /^\s+at /.test(l)).slice(0, 5) : [];
  console.error(['unexpected error', error instanceof Error ? error.name : typeof error, ...frames].join('\n'));
};
process.on('unhandledRejection', crash);
process.on('uncaughtException', (error) => {
  crash(error);
  process.exit(1);
});

const running = new Map<number, AbortController>();

async function handle(request: Request): Promise<void> {
  if (request.op === 'cancel') {
    running.get(request.id)?.abort();
    return;
  }
  const { id, config } = request;
  const controller = new AbortController();
  running.set(id, controller);
  try {
    if (request.op === 'reachable') send({ id, ok: { reachable: await reachable(config, controller.signal) } });
    else send({ id, ok: await generate(config, request.request, controller.signal) });
  } catch (error) {
    const failure = error instanceof CallFailed ? error.failure : { kind: 'malformed' as const, detail: error instanceof Error ? error.name : 'unknown' };
    const { kind, status, detail } = failure;
    const shown = request.op === 'generate' && request.withDetail && detail ? { detail: readable(detail, (config as Config).apiKey) } : {};
    send({ id, error: { kind, ...(status !== undefined ? { status } : {}), ...shown } });
  } finally {
    running.delete(id);
  }
}

createInterface({ input: process.stdin, crlfDelay: Infinity })
  .on('line', (line) => {
    let request: Request;
    try {
      request = JSON.parse(line);
    } catch {
      console.error('unreadable request');
      return;
    }
    void handle(request);
  })
  // The server is gone, or closes us: nothing left to answer to.
  .on('close', () => process.exit(0));

send({ ready: true, node: process.version });
