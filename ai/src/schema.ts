/** Limits on sizes that the hosted providers' strict modes refuse; the server checks the answer anyway. */
const UNSUPPORTED = new Set(['minItems', 'maxItems', 'minimum', 'maximum', 'minLength', 'maxLength', 'pattern', 'format']);

/** The schema as strict modes want it: closed objects, no size limits. Key order is kept: the model writes in that order. */
export function strict(schema: unknown): unknown {
  if (Array.isArray(schema)) return schema.map(strict);
  if (schema === null || typeof schema !== 'object') return schema;
  const out: Record<string, unknown> = {};
  for (const [key, value] of Object.entries(schema)) {
    if (key === 'properties') {
      // Names chosen by us, not keywords: a field may be called `format`.
      out[key] = Object.fromEntries(Object.entries(value as object).map(([name, s]) => [name, strict(s)]));
    } else if (key === 'enum' || key === 'const' || key === 'required') {
      out[key] = value;
    } else if (!UNSUPPORTED.has(key)) {
      out[key] = strict(value);
    }
  }
  if (out.type === 'object' && out.additionalProperties === undefined) out.additionalProperties = false;
  return out;
}

/** The JSON inside an answer that may be wrapped in a code fence or a sentence; the text as is when there is none. */
export function bareJson(text: string): string {
  const fenced = text.match(/```(?:json)?\s*([\s\S]*?)```/i)?.[1] ?? text;
  const start = fenced.indexOf('{');
  const end = fenced.lastIndexOf('}');
  return start >= 0 && end > start ? fenced.slice(start, end + 1) : fenced.trim();
}
