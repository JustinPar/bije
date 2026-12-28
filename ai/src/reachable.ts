import type { Config } from './protocol.ts';
import { plainFetch } from './providers.ts';

const TIMEOUT_MS = 2_000;

/** Whether a self-hosted model's server answers. The hosted providers are not asked: `/health` is called every minute. */
export async function reachable(config: Config, signal: AbortSignal): Promise<boolean> {
  const base = config.baseUrl?.replace(/\/+$/, '');
  if (!base) return false;
  const url = config.provider === 'ollama' ? `${base}/api/tags` : `${base}/models`;
  try {
    const response = await plainFetch(config.proxy)(url, {
      headers: config.apiKey ? { authorization: `Bearer ${config.apiKey}` } : {},
      signal: AbortSignal.any([signal, AbortSignal.timeout(TIMEOUT_MS)]),
    });
    await response.body?.cancel();
    return response.ok;
  } catch {
    return false;
  }
}
