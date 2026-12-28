import { NoObjectGeneratedError, NoOutputGeneratedError } from 'ai';
import type { ErrorKind, Failure, Provider } from './protocol.ts';

/** The last refusal seen on the wire: some providers' errors lose the status or the body on the way up. */
export interface HttpFailure {
  status: number;
  body: string;
}

const QUOTA =
  /insufficient[_ ](quota|funds|credits?|balance)|credit balance|billing_(hard_limit|not_active|error)|out of credits?|more credits|credits? (are|is|have been) (depleted|exhausted)|specified api usage limits|spend(ing)? (limit|cap)|payment required/i;
const TOO_LONG =
  /context[_ ](length|window)|maximum context|prompt is too long|too many (input )?tokens|input token count|exceeds? the (maximum|model'?s).{0,40}tokens|request_too_large/i;
const BAD_KEY = /api[_ ]key[_ ](not valid|invalid)|(invalid|incorrect|missing|no)[_ ](x-)?api[_ -]key|api_key_invalid/i;
const NO_MODEL =
  /model[_ ]not[_ ]found|(unknown|invalid)[_ ]model|not a valid model|no endpoints found|model\b.{0,120}\b(not found|does not exist|is not available)|no such model/i;
/** OpenRouter's 404 for a model it knows, but not with our tools or our schema. */
const NOT_THIS_WAY = /no endpoints found (that|matching)/i;
const REFUSED = /content[_ ](policy|filter|management)|safety|flagged|moderation/i;

/** Google answers 429 both when it is too fast and when nothing is left: the quota's name tells them apart. */
function googleQuotaIsGone(body: string): boolean {
  return /PerDay|prepay|"?limit"?:\s*0\b/i.test(body);
}

export function classifyHttp(provider: Provider, status: number, body: string): ErrorKind {
  if (status === 402 || QUOTA.test(body)) return 'quota';
  if (status === 401 || BAD_KEY.test(body)) return 'auth';
  if (status === 403) return REFUSED.test(body) ? 'refused' : 'auth';
  if (status === 429) return provider === 'google' && googleQuotaIsGone(body) ? 'quota' : 'rate_limited';
  if (status === 413 || TOO_LONG.test(body)) return 'too_long';
  if (NOT_THIS_WAY.test(body)) return 'rejected';
  if (status === 404 || (status < 500 && NO_MODEL.test(body))) return 'model';
  if (status === 408 || status >= 500) return 'overloaded';
  if (REFUSED.test(body)) return 'refused';
  return 'rejected';
}

function causes(error: unknown): unknown[] {
  const chain: unknown[] = [];
  for (let e = error; e != null && chain.length < 8 && !chain.includes(e); e = (e as { cause?: unknown }).cause) chain.push(e);
  return chain;
}

/** Digs the HTTP status and the body out of an SDK error; `seen` is what the wire showed. */
function httpOf(error: unknown, seen: HttpFailure | undefined): HttpFailure | undefined {
  if (seen) return seen;
  for (const e of causes(error)) {
    const { statusCode, status_code, responseBody, message } = e as Record<string, unknown>;
    const status = typeof statusCode === 'number' ? statusCode : status_code;
    // A 200 with an unreadable body is not a refusal.
    if (typeof status === 'number' && status >= 400) return { status, body: String(responseBody || message || '') };
  }
  return undefined;
}

export function classify(provider: Provider, error: unknown, seen: HttpFailure | undefined, aborted: boolean): Failure {
  if (aborted) return { kind: 'cancelled' };
  const http = httpOf(error, seen);
  const message = error instanceof Error ? error.message : String(error);
  if (http) return { kind: classifyHttp(provider, http.status, http.body), status: http.status, detail: http.body || message };
  if (NoObjectGeneratedError.isInstance(error) || NoOutputGeneratedError.isInstance(error)) return { kind: 'malformed', detail: message };
  // An error sent with a 200 (OpenRouter does it) has only its words.
  if (QUOTA.test(message)) return { kind: 'quota', detail: message };
  if (BAD_KEY.test(message)) return { kind: 'auth', detail: message };
  const network = causes(error).some((e) => {
    const { code, name, message: m } = e as Record<string, unknown>;
    return (typeof code === 'string' && /^(E[A-Z]+|UND_ERR_|CERT_|DEPTH_|SELF_SIGNED|UNABLE_)/.test(code)) || name === 'TimeoutError' || m === 'fetch failed' || m === 'terminated';
  });
  return { kind: network ? 'unreachable' : 'malformed', detail: message };
}

/** Worth another try in a moment, by itself. */
export function isTransient(kind: ErrorKind): boolean {
  return kind === 'rate_limited' || kind === 'overloaded' || kind === 'unreachable';
}

const DETAIL_MAX = 300;

/** The provider's words for the administrator: its own `message` when the body is JSON, short, and never the key. */
export function readable(detail: string, apiKey: string | undefined): string {
  let text = detail;
  const json = detail.match(/\{[\s\S]*\}/)?.[0];
  if (json) {
    try {
      const body = JSON.parse(json);
      const found = body?.error?.message ?? body?.message ?? body?.detail ?? body?.error;
      if (typeof found === 'string' && found) text = found;
    } catch {
      // Not JSON after all: the raw text will do.
    }
  }
  if (apiKey) text = text.split(apiKey).join('…');
  // Providers echo a masked key ("sk-ab***yz"): not even that much.
  text = text.replace(/\b(sk|key|AIza|vck|xai)[-_]?[\w*.…-]{6,}/gi, '…').replace(/\s+/g, ' ').trim();
  // An emoji cut in two would make the whole line unreadable to the server.
  return (text.length > DETAIL_MAX ? `${text.slice(0, DETAIL_MAX)}…` : text).toWellFormed();
}
