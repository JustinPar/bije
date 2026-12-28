// What the Bije server (server/src/ai/bridge.rs) and this process say to each other: one JSON object per line, requests
// on stdin, answers on stdout. No port: on a shared host, only the parent process can talk to it, and the provider key
// never shows in the arguments or the environment.

/** `ollama` and `openai-compatible` need a `baseUrl`; the others have their own address (set in tests only). */
export type Provider =
  | 'anthropic'
  | 'openai'
  | 'google'
  | 'mistral'
  | 'openrouter'
  | 'gateway'
  | 'ollama'
  | 'openai-compatible';

export interface Config {
  provider: Provider;
  model: string;
  apiKey?: string;
  baseUrl?: string;
  /** HTTP proxy to the model (`AI_PROXY`, a self-hosted model on a tailnet). Never used to read web pages. */
  proxy?: string;
  /** Ollama's context window, in tokens (`AI_NUM_CTX`). */
  numCtx?: number;
}

export interface GenerateRequest {
  system: string;
  messages: { role: 'system' | 'user' | 'assistant'; content: string }[];
  /** Room for the answer; a model that thinks gets more on top (`THINKING_ROOM`). */
  maxTokens: number;
  /** JSON schema the answer must follow. */
  format?: Record<string, unknown>;
  /** What the model may use, when its provider has it. */
  tools?: { web: boolean; code: boolean };
  /** Added to the system prompt only when the model really gets tools. */
  toolsNotice?: string;
}

export type Request =
  | { id: number; op: 'generate'; config: Config; request: GenerateRequest; withDetail?: boolean }
  | { id: number; op: 'cancel' }
  | { id: number; op: 'reachable'; config: Config };

/** Why a call failed. The server turns each one into its own sentence. */
export type ErrorKind =
  /** No credit left, or a spending limit reached: only the account's owner can fix it. */
  | 'quota'
  /** The key is wrong, revoked, or not allowed to do this. */
  | 'auth'
  /** Too many requests for now. */
  | 'rate_limited'
  /** The provider answers, but is overloaded or down (5xx). */
  | 'overloaded'
  /** No answer at all: network, DNS, TLS. */
  | 'unreachable'
  /** The provider does not know this model, or this key has no access to it. */
  | 'model'
  /** More text than the model can read. */
  | 'too_long'
  /** The provider's safety rules stopped the answer. */
  | 'refused'
  /** Any other refusal of the request (4xx). */
  | 'rejected'
  /** An answer, but unusable: empty, or not the JSON asked for. */
  | 'malformed'
  | 'cancelled';

export interface Source {
  url: string;
  title?: string;
}

export interface GenerateResult {
  text: string;
  sources: Source[];
  usage: { input: number; output: number };
  /** Tools really given to the model; fewer than asked when the model takes none. */
  tools: { web: boolean; code: boolean };
}

export interface Failure {
  kind: ErrorKind;
  status?: number;
  /** The provider's own words, without the key: only for the administrator's test, where the prompt is ours. */
  detail?: string;
}

export type Response =
  | { ready: true; node: string }
  | { id: number; ok: GenerateResult | { reachable: boolean } }
  | { id: number; error: Failure };
