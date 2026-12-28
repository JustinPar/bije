import { createAnthropic } from '@ai-sdk/anthropic';
import { createGateway } from '@ai-sdk/gateway';
import { createGoogle } from '@ai-sdk/google';
import { createMistral } from '@ai-sdk/mistral';
import { createOpenAI } from '@ai-sdk/openai';
import { createOpenAICompatible } from '@ai-sdk/openai-compatible';
import { createWebFetchTool } from '@ai-sdk/tool-web-fetch';
import { createOpenRouter } from '@openrouter/ai-sdk-provider';
import type { LanguageModel, ToolSet } from 'ai';
import { createOllama } from 'ai-sdk-ollama';
import { createGuardedFetch } from 'guarded-fetch';
import { Agent, ProxyAgent, type Dispatcher, fetch as undiciFetch } from 'undici';
import type { HttpFailure } from './errors.ts';
import { PAGE_MAX_BYTES, pagesAsText } from './page.ts';
import type { Config, Provider } from './protocol.ts';

type Fetch = typeof globalThis.fetch;
type ProviderOptions = Record<string, Record<string, string | boolean | number | null>>;

export interface Ready {
  model: LanguageModel;
  tools: ToolSet;
  providerOptions: ProviderOptions;
}

export interface Wanted {
  web: boolean;
  code: boolean;
  /** The conversation holds a link: without one, a model that can only read pages has nothing to read. */
  hasLink: boolean;
  /** Characters read from a page at once: what the model's context has room for. */
  pageLength: number;
}

/** Runs on someone's own machine: no thinking room, no retry, JSON sizes enforced by the model itself. */
export const isOllama = (provider: Provider): boolean => provider === 'ollama';

// --- Fetch ----------------------------------------------------------------------------------------------------------

/**
 * The server gives a call up by itself (`AI_TIMEOUT_SECS`): undici's own limit of five minutes would come first. Set on
 * each request, because `ProxyAgent` does not hand its own options down.
 */
export const patient = (limits = { headersTimeout: 0, bodyTimeout: 0 }): Dispatcher.DispatcherComposeInterceptor =>
  (dispatch) => (options, handler) => dispatch({ ...options, ...limits }, handler);
const routes = new Map<string | undefined, Dispatcher>();

/** `fetch` to the model, through `proxy` when set. The environment's HTTP_PROXY is ignored, as before. */
export function plainFetch(proxy: string | undefined): Fetch {
  let dispatcher = routes.get(proxy);
  if (!dispatcher) {
    // No CONNECT for plain http: Tailscale's proxy and the tests speak the classic form.
    dispatcher = (proxy ? new ProxyAgent({ uri: proxy, proxyTunnel: false }) : new Agent()).compose(patient());
    routes.set(proxy, dispatcher);
  }
  return ((url: string | URL, init?: RequestInit) => undiciFetch(url, { ...(init as object), dispatcher })) as unknown as Fetch;
}

/**
 * Keeps the last refusal: some providers' errors lose its status or its body on the way up. And stops with `signal`:
 * some providers do not pass it on, and a cancelled call would keep the model busy.
 */
export function recording(fetch: Fetch, onFailure: (failure: HttpFailure | undefined) => void, signal: AbortSignal): Fetch {
  return async (input, init) => {
    onFailure(undefined);
    const response = await fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, signal]) : signal });
    if (!response.ok) {
      const body = await response.clone().text().catch(() => '');
      onFailure({ status: response.status, body: body.slice(0, 4000) });
    }
    return response;
  };
}

/** Page reading: public addresses only, checked when connecting (no private network, no cloud metadata). */
const publicFetch = createGuardedFetch() as unknown as Fetch;
const pageFetch = pagesAsText(publicFetch);

// --- Mistral's code interpreter --------------------------------------------------------------------------------------

const MISTRAL_TEXT_CHUNKS = new Set(['text', 'thinking', 'tool_reference']);

/**
 * Mistral runs code in its Conversations API, but the AI SDK's provider only knows its web search: the tool is added
 * to the request here, and its traces (runs, files) leave the answer, which the provider could not read.
 */
export function withMistralCode(fetch: Fetch): Fetch {
  return async (input, init) => {
    if (!String(input).endsWith('/conversations') || typeof init?.body !== 'string') return fetch(input, init);
    const body = JSON.parse(init.body);
    body.tools = [...(body.tools ?? []), { type: 'code_interpreter' }];
    const response = await fetch(input, { ...init, body: JSON.stringify(body) });
    if (!response.ok) return response;
    const answer = (await response.json()) as { outputs?: Record<string, unknown>[] };
    answer.outputs = (answer.outputs ?? [])
      .filter((o) => !(o.type === 'tool.execution' && o.name === 'code_interpreter'))
      .map((o) => (Array.isArray(o.content) ? { ...o, content: o.content.filter((c) => MISTRAL_TEXT_CHUNKS.has(c.type)) } : o));
    const headers = new Headers(response.headers);
    // The body is ours now, plain and of another length.
    for (const name of ['content-length', 'content-encoding', 'transfer-encoding']) headers.delete(name);
    return new Response(JSON.stringify(answer), { status: response.status, headers });
  };
}

// --- Models and tools ------------------------------------------------------------------------------------------------

/** Searches in one answer, where the provider lets us bound them: each one is billed. */
const MAX_SEARCHES = 4;

/** Claude before 4.6, and Haiku 4.5, only take the first versions of the tools. */
const isOlderClaude = (model: string): boolean => /claude-(3|haiku-4|(opus|sonnet)-4-(0|1|5|2025))/.test(model);

export function connect(config: Config, wanted: Wanted, signal: AbortSignal, onFailure: (failure: HttpFailure | undefined) => void): Ready {
  const { provider, model, apiKey } = config;
  const fetch = recording(plainFetch(config.proxy), onFailure, signal);
  const baseURL = config.baseUrl?.replace(/\/+$/, '');
  const tools: ToolSet = {};
  const providerOptions: ProviderOptions = {};
  /** Reads the pages linked in the conversation, and only those: an address the model made up could carry messages out. */
  const readPages = () => {
    if (wanted.web && wanted.hasLink) {
      tools.read_page = createWebFetchTool({ requireUrlInUserMessage: true, maxLength: wanted.pageLength, maxBytes: PAGE_MAX_BYTES, timeout: 15_000, fetch: pageFetch });
    }
  };

  switch (provider) {
    case 'anthropic': {
      const anthropic = createAnthropic({ apiKey, baseURL, fetch });
      const older = isOlderClaude(model);
      if (wanted.code) tools.code = older ? anthropic.tools.codeExecution_20250825() : anthropic.tools.codeExecution_20260120();
      if (wanted.web) {
        // The newer search filters its results by running code: without that right, the first version.
        tools.search =
          older || !wanted.code ? anthropic.tools.webSearch_20250305({ maxUses: MAX_SEARCHES }) : anthropic.tools.webSearch_20260318({ maxUses: MAX_SEARCHES });
      }
      return { model: anthropic(model), tools, providerOptions };
    }
    case 'openai': {
      const openai = createOpenAI({ apiKey, baseURL, fetch });
      if (wanted.web) tools.search = openai.tools.webSearch({});
      if (wanted.code) tools.code = openai.tools.codeInterpreter({});
      // By default OpenAI keeps every answer for 30 days, and the SDK asks for a summary of the reasoning, which OpenAI
      // refuses to organizations it has not verified.
      providerOptions.openai = { store: false, reasoningSummary: null };
      return { model: openai(model), tools, providerOptions };
    }
    case 'google': {
      const google = createGoogle({ apiKey, baseURL, fetch });
      if (wanted.web) {
        tools.search = google.tools.googleSearch({});
        if (wanted.hasLink) tools.read_page = google.tools.urlContext({});
      }
      if (wanted.code) tools.code = google.tools.codeExecution({});
      return { model: google(model), tools, providerOptions };
    }
    case 'mistral': {
      const mistral = createMistral({ apiKey, baseURL, fetch: wanted.code ? withMistralCode(fetch) : fetch });
      if (!wanted.web && !wanted.code) return { model: mistral(model), tools, providerOptions };
      if (wanted.web) tools.search = mistral.tools.webSearch({});
      return { model: mistral.conversation(model), tools, providerOptions };
    }
    case 'openrouter': {
      const openrouter = createOpenRouter({ apiKey, baseURL, fetch, compatibility: 'strict' });
      if (wanted.web) tools.search = openrouter.tools.webSearch({ maxResults: 5 });
      return { model: openrouter.chat(model), tools, providerOptions };
    }
    case 'gateway': {
      const gateway = createGateway({ apiKey, baseURL, fetch });
      if (wanted.web) tools.search = gateway.tools.perplexitySearch({ maxResults: 5, maxTokens: 8000 });
      return { model: gateway(model), tools, providerOptions };
    }
    case 'openai-compatible': {
      const compatible = createOpenAICompatible({ name: 'compatible', apiKey, baseURL: baseURL ?? '', fetch, supportsStructuredOutputs: true });
      readPages();
      return { model: compatible(model), tools, providerOptions };
    }
    case 'ollama': {
      const ollama = createOllama({ apiKey, baseURL, fetch });
      readPages();
      const options = { num_ctx: config.numCtx ?? 16_384 };
      // `reliableToolCalling` runs the tools itself, out of our limits; `reliableObjectGeneration` asks up to five times,
      // then makes up an object that fits the schema.
      const settings = { think: false, keep_alive: '30m', options, reliableToolCalling: false, reliableObjectGeneration: false };
      return { model: ollama(model, settings), tools, providerOptions };
    }
  }
}

/** Where a Google citation really leads: its links go through a redirect of 300 characters. */
export async function resolveRedirect(url: string): Promise<string | undefined> {
  try {
    const response = await publicFetch(url, { redirect: 'manual', signal: AbortSignal.timeout(3000) });
    await response.body?.cancel();
    const to = response.headers.get('location');
    return to && /^https?:\/\//.test(to) ? to : undefined;
  } catch {
    return undefined;
  }
}
