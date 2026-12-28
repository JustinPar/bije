import type { Source } from './protocol.ts';

/** The parts of an AI SDK answer that matter here. */
export interface Part {
  type: string;
  text?: string;
}

/**
 * What the model says once its tools are done: before them come sentences such as « Je cherche… », which would be glued
 * to the answer. All of its text when nothing follows the tools.
 */
export function finalText(content: readonly Part[]): string {
  const lastTool = content.findLastIndex((p) => p.type === 'tool-call' || p.type === 'tool-result' || p.type === 'tool-error');
  const text = (parts: readonly Part[]) =>
    parts
      .filter((p) => p.type === 'text')
      .map((p) => p.text ?? '')
      .join('')
      .trim();
  return text(content.slice(lastTool + 1)) || text(content);
}

/** Without the reasoning some self-hosted models write before their answer, `<think>` … `</think>`. */
export function withoutThinking(text: string): string {
  const trimmed = text.trimStart();
  const end = trimmed.startsWith('<think>') ? trimmed.indexOf('</think>') : -1;
  return end < 0 ? text : trimmed.slice(end + '</think>'.length).trim();
}

const TRACKING = /^(utm_\w+|gclid|fbclid|msclkid)$/i;

/** The address without its tracking parameters; undefined when it is not a web address. */
export function cleanUrl(url: string): string | undefined {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    return undefined;
  }
  if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') return undefined;
  for (const name of [...parsed.searchParams.keys()]) if (TRACKING.test(name)) parsed.searchParams.delete(name);
  return parsed.href;
}

/** Each page once, in the order the answer uses them. */
export function uniqueSources(sources: readonly { sourceType?: string; url?: string; title?: string }[]): Source[] {
  const seen = new Map<string, Source>();
  for (const { url, title } of sources) {
    const clean = url ? cleanUrl(url) : undefined;
    if (clean && !seen.has(clean)) seen.set(clean, title ? { url: clean, title } : { url: clean });
  }
  return [...seen.values()];
}

/** « … a gagné ([lemonde.fr](https://…?utm_source=openai)). » → « … a gagné. »: the pages are listed after the answer. */
export function withoutInlineCitations(text: string, sources: readonly Source[]): string {
  const known = new Set(sources.map((s) => s.url));
  const cited = (url: string) => known.has(cleanUrl(url) ?? '');
  const link = /\[[^\]\n]*\]\((https?:\/\/[^\s)]+)\)/g;
  return text
    .replace(/[ \t]*\(((?:\[[^\]\n]*\]\(https?:\/\/[^\s)]+\)(?:[,;]\s*)?)+)\)/g, (whole, inner: string) =>
      [...inner.matchAll(link)].every((m) => cited(m[1]!)) ? '' : whole,
    )
    .trim();
}
