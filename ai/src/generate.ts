import { APICallError, NoObjectGeneratedError, Output, generateText, isStepCount, jsonSchema, type ModelMessage } from 'ai';
import { finalText, uniqueSources, withoutInlineCitations, withoutThinking } from './answer.ts';
import { classify, isTransient, type HttpFailure } from './errors.ts';
import type { Config, Failure, GenerateRequest, GenerateResult, Source } from './protocol.ts';
import { connect, isOllama, resolveRedirect } from './providers.ts';
import { bareJson, strict } from './schema.ts';

/** On top of the answer's own limit: the hosted models think first, and that counts in their output. */
const THINKING_ROOM = 8_000;
/** Same, for a server whose context may be small. */
const COMPATIBLE_THINKING_ROOM = 4_000;
/** Calls to the model in one answer: the question, then up to three pages read. */
const MAX_STEPS = 4;
/** Pauses before the second and the third try of a passing failure. */
const RETRY_AFTER_MS = [1_000, 4_000];
const SOURCES_MAX = 3;
const PAGE_LENGTH_MAX = 12_000;
const CHARS_PER_TOKEN = 3;

export class CallFailed extends Error {
  readonly failure: Failure;
  constructor(failure: Failure) {
    super(failure.kind);
    this.failure = failure;
  }
}

const sleep = (ms: number, signal: AbortSignal) =>
  new Promise<void>((resolve) => {
    const timer = setTimeout(done, ms);
    function done() {
      clearTimeout(timer);
      signal.removeEventListener('abort', done);
      resolve();
    }
    signal.addEventListener('abort', done, { once: true });
  });

interface Shape {
  web: boolean;
  code: boolean;
  /** The provider holds the model to the schema; false: the schema is only described in the prompt. */
  enforced: boolean;
}

/** What to try next when a model refuses the request itself: it may not take our tools, or our schema. */
function simpler(shape: Shape, asked: { format: boolean }): Shape | undefined {
  if (shape.web && shape.code) return { ...shape, code: false };
  if (shape.web || shape.code) return { ...shape, web: false, code: false };
  if (asked.format && shape.enforced) return { ...shape, enforced: false };
  return undefined;
}

// What a model turned out to take, so that each call does not start with a refusal. Forgotten after a while: models change.
const LEARNED_MS = 3_600_000;
const learned = new Map<string, { shape: Shape; until: number }>();
const learnedKey = (config: Config, format: boolean) => JSON.stringify([config.provider, config.baseUrl, config.model, format]);

export function forgetLearned(): void {
  learned.clear();
}

/** Ollama silently drops the start of a conversation that outgrows its context: the pages take what the messages leave. */
function pageLength(config: Config, request: GenerateRequest): number {
  if (!config.numCtx) return PAGE_LENGTH_MAX;
  const prompt = request.system.length + request.messages.reduce((n, m) => n + m.content.length, 0);
  const room = (config.numCtx - request.maxTokens) * CHARS_PER_TOKEN - prompt;
  return Math.min(PAGE_LENGTH_MAX, Math.max(1_000, Math.floor(room / (MAX_STEPS - 1))));
}

function messagesOf(request: GenerateRequest): ModelMessage[] {
  return request.messages.map(({ role, content }) => ({ role, content }));
}

async function once(config: Config, request: GenerateRequest, shape: Shape, signal: AbortSignal, onFailure: (f: HttpFailure | undefined) => void): Promise<GenerateResult> {
  const messages = messagesOf(request);
  const hasLink = request.messages.some((m) => m.role === 'user' && /https?:\/\//i.test(m.content));
  const { model, tools, providerOptions } = connect(config, { web: shape.web, code: shape.code, hasLink, pageLength: pageLength(config, request) }, signal, onFailure);
  const ollama = isOllama(config.provider);
  const toolNames = Object.keys(tools);
  // Mistral's code interpreter never shows among the tools.
  const code = shape.code && (toolNames.includes('code') || config.provider === 'mistral');
  const web = toolNames.some((name) => name !== 'code');

  let instructions = request.system;
  if (request.toolsNotice && (web || code)) instructions += `\n${request.toolsNotice}`;
  const schema = request.format && (ollama ? request.format : (strict(request.format) as Record<string, unknown>));
  if (schema && !shape.enforced) instructions += `\nRéponds seulement avec un objet JSON conforme à ce schéma, sans rien autour :\n${JSON.stringify(schema)}`;

  const room = ollama ? 0 : config.provider === 'openai-compatible' ? COMPATIBLE_THINKING_ROOM : THINKING_ROOM;
  let result;
  try {
    result = await generateText({
      model,
      instructions,
      messages,
      tools,
      providerOptions,
      maxOutputTokens: request.maxTokens + room,
      // The answers are short chat messages: thinking long would only cost time and money. `think: false` for Ollama; an
      // OpenAI-compatible server may not know the word, and refuse it.
      ...(ollama || config.provider === 'openai-compatible' ? {} : { reasoning: toolNames.length || code ? ('low' as const) : ('none' as const) }),
      ...(schema && shape.enforced ? { output: Output.object({ schema: jsonSchema(schema) }) } : {}),
      stopWhen: isStepCount(MAX_STEPS),
      // The last call must answer, not read one more page. Ollama knows no `toolChoice`: the tools themselves go.
      prepareStep: ({ stepNumber }) => (toolNames.length && stepNumber === MAX_STEPS - 1 ? (ollama ? { activeTools: [] } : { toolChoice: 'none' as const }) : {}),
      maxRetries: 0,
      abortSignal: signal,
    });
  } catch (error) {
    // The server reads the JSON itself, and has its own words for a bad one.
    if (NoObjectGeneratedError.isInstance(error) && error.finishReason !== 'content-filter' && error.text) {
      const { inputTokens, outputTokens } = error.usage ?? {};
      return { text: bareJson(withoutThinking(error.text)), sources: [], usage: { input: inputTokens ?? 0, output: outputTokens ?? 0 }, tools: { web, code } };
    }
    throw error;
  }
  if (result.finishReason === 'content-filter') throw new CallFailed({ kind: 'refused' });

  const usage = { input: result.totalUsage.inputTokens ?? 0, output: result.totalUsage.outputTokens ?? 0 };
  const steps = result.steps;
  const found = uniqueSources(steps.flatMap((s) => s.sources) as { url?: string; title?: string }[]);
  let text = withoutThinking(finalText(steps.at(-1)?.content ?? []));
  if (request.format) text = bareJson(text);
  else text = withoutInlineCitations(text, found);
  if (!text) throw new CallFailed({ kind: 'malformed', detail: `empty answer (${result.finishReason})` });
  return { text, sources: await presentable(config, found.slice(0, SOURCES_MAX)), usage, tools: { web, code } };
}

async function presentable(config: Config, sources: Source[]): Promise<Source[]> {
  if (config.provider !== 'google') return sources;
  const resolved = await Promise.all(sources.map(async (s) => ({ ...s, url: (await resolveRedirect(s.url)) ?? '' })));
  return uniqueSources(resolved);
}

/** How long the provider asks to wait, when it says so. */
function retryAfterMs(error: unknown): number | undefined {
  if (!APICallError.isInstance(error)) return undefined;
  const value = error.responseHeaders?.['retry-after']?.trim();
  if (!value) return undefined;
  const seconds = Number(value);
  if (Number.isFinite(seconds)) return seconds >= 0 ? seconds * 1000 : undefined;
  // HTTP dates start with a weekday. Date.parse alone also accepts strings like "1/2".
  if (!/^(Mon|Tue|Wed|Thu|Fri|Sat|Sun)/i.test(value)) return undefined;
  const until = Date.parse(value);
  return Number.isFinite(until) ? Math.max(0, until - Date.now()) : undefined;
}

/** One answer, whatever it takes: another try after a passing failure, a simpler request when the model refuses ours. */
export async function generate(config: Config, request: GenerateRequest, signal: AbortSignal, pauses: readonly number[] = RETRY_AFTER_MS): Promise<GenerateResult> {
  const asked = { format: request.format !== undefined };
  const full: Shape = { web: request.tools?.web ?? false, code: request.tools?.code ?? false, enforced: true };
  const key = learnedKey(config, asked.format);
  const known = learned.get(key);
  let shape = known && known.until > Date.now() ? { web: full.web && known.shape.web, code: full.code && known.shape.code, enforced: known.shape.enforced } : full;
  // A model on one's own machine: when it fails, trying again only makes the next person wait.
  let triesLeft = isOllama(config.provider) ? 0 : pauses.length;
  let simplified = false;
  let first: Failure | undefined;

  for (;;) {
    let seen: HttpFailure | undefined;
    try {
      const result = await once(config, request, shape, signal, (failure) => (seen = failure));
      if (simplified) learned.set(key, { shape, until: Date.now() + LEARNED_MS });
      return result;
    } catch (error) {
      const failure = error instanceof CallFailed ? error.failure : classify(config.provider, error, seen, signal.aborted);
      if (failure.kind === 'rejected') {
        first ??= failure;
        const next = simpler(shape, asked);
        if (next) {
          shape = next;
          simplified = true;
          continue;
        }
        // Simpler did not help: the first refusal is the one that explains.
        throw new CallFailed(first);
      }
      if (!isTransient(failure.kind) || triesLeft === 0) throw new CallFailed(failure);
      const pause = pauses[pauses.length - triesLeft]!;
      const wait = retryAfterMs(error) ?? pause * (0.75 + Math.random() / 2);
      // Someone is waiting for this answer: beyond a few seconds, better say so.
      if (wait > 10_000) throw new CallFailed(failure);
      triesLeft -= 1;
      await sleep(wait, signal);
      if (signal.aborted) throw new CallFailed({ kind: 'cancelled' });
    }
  }
}
