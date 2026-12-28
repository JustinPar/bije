import { Parser } from 'htmlparser2';

type Fetch = typeof globalThis.fetch;

/** Read from the site: the rest of a longer page is left there. */
export const PAGE_MAX_BYTES = 2_000_000;
const TEXT_MAX = 100_000;
/** Nested deeper, a page is broken or hostile: what was read before is enough. */
const DEPTH_MAX = 5_000;
/** Every other answer waits while a page is being read: a little at a time, and not for long. */
const CHUNK = 64_000;
const TIME_MAX_MS = 1_000;

const NOT_TEXT = new Set(['script', 'style', 'noscript', 'template', 'svg', 'iframe', 'object', 'select']);
const AROUND = new Set(['nav', 'footer', 'aside']);
const MAIN = new Set(['main', 'article']);
/** Shorter than this, the « main » part is not where the text is. */
const MAIN_MIN = 500;
const BREAKS: Record<string, string> = {
  br: '\n', p: '\n\n', div: '\n', section: '\n', article: '\n', main: '\n', header: '\n', ul: '\n', ol: '\n', dl: '\n', dt: '\n', dd: '\n', tr: '\n',
  table: '\n', blockquote: '\n\n', pre: '\n', figcaption: '\n', li: '\n- ', td: ' | ', th: ' | ',
  h1: '\n\n# ', h2: '\n\n## ', h3: '\n\n### ', h4: '\n\n#### ', h5: '\n\n#### ', h6: '\n\n#### ',
};

const tidy = (text: string) => text.replace(/[^\S\n]+/g, ' ').replace(/ ?\n[\n ]*/g, (gap) => (gap.indexOf('\n') === gap.lastIndexOf('\n') ? '\n' : '\n\n')).trim();

/**
 * The words of a web page, its title first; its article alone when it says where that is. One pass: the time follows the
 * size of the page. (The page tool's own converter took minutes, or all of the memory, on a large or deeply nested one.)
 */
export async function pageText(html: string): Promise<string> {
  const all: string[] = [];
  const main: string[] = [];
  let title = '';
  let size = 0;
  let depth = 0;
  let inTitle = 0;
  let skipped = 0;
  let inMain = 0;
  let mainSize = 0;
  let stopped = false;
  const stop = () => {
    stopped = true;
    parser.pause();
  };
  const add = (text: string) => {
    if (skipped || stopped) return;
    all.push(text);
    size += text.length;
    if (inMain) {
      main.push(text);
      mainSize += text.length;
    }
    if (size >= TEXT_MAX) stop();
  };
  const parser = new Parser({
    onopentagname(name) {
      depth += 1;
      if (name === 'title' && !title) inTitle += 1;
      if (NOT_TEXT.has(name) || AROUND.has(name)) skipped += 1;
      else if (MAIN.has(name)) inMain += 1;
      if (BREAKS[name]) add(BREAKS[name]);
      if (depth > DEPTH_MAX) stop();
    },
    ontext(text) {
      if (inTitle) title += text;
      else add(text);
    },
    onclosetag(name) {
      depth -= 1;
      if (name === 'title') inTitle = 0;
      if (NOT_TEXT.has(name) || AROUND.has(name)) skipped = Math.max(0, skipped - 1);
      else if (MAIN.has(name)) inMain = Math.max(0, inMain - 1);
      // The end of a cell, a row or a list item is the next one's start.
      if (BREAKS[name] && !['td', 'th', 'tr', 'li', 'br'].includes(name)) add('\n');
    },
  });
  const until = performance.now() + TIME_MAX_MS;
  for (let i = 0; i < html.length && !stopped && performance.now() < until; i += CHUNK) {
    parser.write(html.slice(i, i + CHUNK));
    await new Promise((next) => setImmediate(next));
  }
  if (!stopped) parser.end();
  const text = tidy((mainSize >= MAIN_MIN ? main : all).join(''));
  return title.trim() ? `${tidy(title)}\n\n${text}` : text;
}

const charsetIn = (text: string) => /charset\s*=\s*["']?\s*([\w.:-]+)/i.exec(text)?.[1];

function decode(body: Buffer, contentType: string): string {
  const bom = body[0] === 0xff && body[1] === 0xfe ? 'utf-16le' : body[0] === 0xfe && body[1] === 0xff ? 'utf-16be' : undefined;
  const charset = bom ?? charsetIn(contentType) ?? charsetIn(body.subarray(0, 2048).toString('latin1').match(/<meta[^>]{0,200}/gi)?.join(' ') ?? '') ?? 'utf-8';
  try {
    return new TextDecoder(charset).decode(body);
  } catch {
    return new TextDecoder().decode(body);
  }
}

async function readUpTo(response: Response, max: number): Promise<Buffer> {
  const chunks: Uint8Array[] = [];
  let size = 0;
  const reader = response.body?.getReader();
  while (reader && size < max) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
    size += value.length;
  }
  await reader?.cancel().catch(() => {});
  return Buffer.concat(chunks).subarray(0, max);
}

/** `fetch` whose web pages come back as plain text: the page tool passes that on as it is. */
export function pagesAsText(fetch: Fetch): Fetch {
  return async (input, init) => {
    const response = await fetch(input, init);
    const contentType = response.headers.get('content-type')?.toLowerCase() ?? '';
    if (!response.ok || !/^(text\/html|application\/xhtml\+xml)\b/.test(contentType.trim() || 'text/html')) return response;
    const text = await pageText(decode(await readUpTo(response, PAGE_MAX_BYTES), contentType));
    const page = new Response(text, { status: response.status, headers: { 'content-type': 'text/plain; charset=utf-8' } });
    return Object.defineProperty(page, 'url', { value: response.url });
  };
}
