<script lang="ts">
  // « Ce que tu as raté » (iPhone SummarySheet, Android SummarySheet): the AI summary of my unread messages,
  // for me only. Nothing is read or posted; closing releases the conversation's read hold (SummaryGate).
  import type { SummaryResp, Uuid } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { SUMMARY_TEXT, summaryCount, summaryProblem, summaryWaiting, type SummaryProblem } from '../lib/logic/summary'
  import MarkdownView from './MarkdownView.svelte'
  import Sparkles from './Sparkles.svelte'

  let { session, conversationId, unread, names, onClose }: { session: Session; conversationId: Uuid; unread: number; names: string[]; onClose: () => void } = $props()

  let result = $state<SummaryResp | null>(null)
  let problem = $state<SummaryProblem | null>(null)
  /** Only the last request's answer counts (« Réessayer » while one was late). */
  let attempt = 0

  async function load() {
    const mine = ++attempt
    result = null
    problem = null
    try {
      const answer = await session.summarize(conversationId)
      if (mine === attempt) result = answer
    } catch (e) {
      if (mine === attempt) problem = summaryProblem(e)
    }
  }
  void load()
</script>

<svelte:window onkeydown={(e) => e.key === 'Escape' && onClose()} />

<div class="backdrop" role="presentation" onclick={(e) => e.target === e.currentTarget && onClose()}>
  <div class="panel" role="dialog" aria-modal="true" aria-labelledby="summary-title" data-testid="summary">
    <header>
      <h2 id="summary-title">{SUMMARY_TEXT.title}</h2>
      <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
    </header>
    <div class="body" aria-live="polite">
      {#if result}
        <p class="count"><Sparkles size={14} />{summaryCount(result.unread_count)}</p>
        <div class="summary"><MarkdownView text={result.summary} {names} /></div>
        <p class="footnote">{SUMMARY_TEXT.footnote}</p>
      {:else if problem}
        <div class="state">
          <p class="state-title">{problem.title}</p>
          <p class="state-message">{problem.message}</p>
          {#if problem.retry}<button type="button" class="button-plain" onclick={load}>{SUMMARY_TEXT.retry}</button>{/if}
        </div>
      {:else}
        <div class="state">
          <span class="spinner" aria-hidden="true"></span>
          <p class="state-title">{summaryWaiting(unread)}</p>
          <p class="state-message">{SUMMARY_TEXT.waitingSubtitle}</p>
        </div>
      {/if}
    </div>
  </div>
</div>

<style>
  .backdrop { position: fixed; inset: 0; z-index: 20; background: rgb(0 0 0 / 0.35); display: grid; place-items: center; padding: 16px; }
  .panel { background: var(--bg); border-radius: 14px; box-shadow: var(--shadow); width: min(520px, 100%); max-height: calc(100vh - 32px); display: flex; flex-direction: column; border: 1px solid var(--border); }
  header { display: flex; align-items: center; justify-content: space-between; padding: 14px 20px; border-bottom: 1px solid var(--border); }
  h2 { margin: 0; font-size: 1.1em; }
  .close { border: 0; background: none; color: var(--meta); font-size: 1.1em; border-radius: 8px; padding: 4px 8px; }
  .close:hover { background: var(--hover); }
  .body { overflow-y: auto; padding: 18px 20px 20px; }
  .count { display: inline-flex; align-items: center; gap: 6px; margin: 0 0 12px; color: var(--accent); font-size: 0.85em; font-weight: 600; }
  .summary { line-height: 1.5; }
  .summary :global(p) { margin: 0 0 10px; }
  .footnote { margin: 14px 0 0; padding-top: 12px; border-top: 1px solid var(--border); color: var(--meta); font-size: 0.85em; }
  .state { display: grid; justify-items: center; gap: 6px; padding: 18px 8px 10px; text-align: center; }
  .state p { margin: 0; }
  .state-title { font-weight: 600; }
  .state-message { color: var(--meta); font-size: 0.93em; }
  .state .button-plain { margin-top: 6px; font-weight: 500; }
  .spinner { width: 26px; height: 26px; margin-bottom: 8px; border-radius: 50%; border: 3px solid color-mix(in srgb, var(--brand) 20%, transparent); border-top-color: var(--brand); animation: spin 0.9s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  @media (prefers-reduced-motion: reduce) { .spinner { animation-duration: 2.5s; } }
</style>
