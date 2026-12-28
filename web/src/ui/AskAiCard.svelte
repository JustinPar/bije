<script lang="ts">
  // « Demander à l'IA » (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md): the row at the top of the
  // search results, then the card in its place: the wait, the answer and its sources, or what went wrong. The place
  // draws the sources like its own results (the list's rows, or the conversation's).
  import type { Snippet } from 'svelte'
  import type { Message } from '../lib/api/types'
  import { ASK_TEXT, canRetry, failureText, searchedLine, type AskState } from '../lib/logic/askAi'
  import Sparkles from './Sparkles.svelte'

  let { ask, onAsk, source, shown = () => true, option = false, iconSize = 44 }: {
    ask: AskState
    /** The row touched, or « Réessayer ». */
    onAsk: () => void
    source: Snippet<[Message]>
    /** The sources the place can draw (the list: of a conversation this browser knows); « Sources » only with one. */
    shown?: (message: Message) => boolean
    /** In the list's listbox: the row is one of its options. */
    option?: boolean
    iconSize?: number
  } = $props()
</script>

{#if ask.card.kind === 'row'}
  <button type="button" class="ask-row" role={option ? 'option' : undefined} aria-selected={option ? false : undefined} onclick={onAsk} data-testid="ask-ai">
    <span class="icon" style:width="{iconSize}px" style:height="{iconSize}px"><Sparkles size={Math.round(iconSize * 0.45)} /></span>
    <span class="text">
      <span class="title">{ASK_TEXT.row}</span>
      <span class="question">« {ask.question} »</span>
    </span>
  </button>
{:else}
  <div class="card" data-testid="ask-card">
    {#if ask.card.kind === 'loading'}
      <p class="waiting" role="status"><span class="spinner" aria-hidden="true"></span>{ASK_TEXT.waiting}</p>
    {:else if ask.card.kind === 'failed'}
      <p class="problem" role="alert" data-testid="ask-problem">
        {failureText(ask.card.failure)}
        {#if canRetry(ask.card.failure)}<button type="button" class="button-plain" onclick={onAsk}>{ASK_TEXT.retry}</button>{/if}
      </p>
    {:else}
      {@const answer = ask.card.answer}
      {@const searched = searchedLine(answer.queries)}
      {@const sources = answer.sources.filter(shown)}
      <p class="answer" data-testid="ask-answer"><span class="answer-icon"><Sparkles size={16} /></span><span>{answer.answer}</span></p>
      {#if sources.length}
        <p class="sources-title">{ASK_TEXT.sources}</p>
        <ul class="sources">
          {#each sources as message (message.id)}<li>{@render source(message)}</li>{/each}
        </ul>
      {/if}
      {#if searched}<p class="small" data-testid="ask-searched">{searched}</p>{/if}
      {#if answer.partial}<p class="small" data-testid="ask-partial">{ASK_TEXT.partial}</p>{/if}
      <p class="small">{ASK_TEXT.privacy}</p>
    {/if}
  </div>
{/if}

<style>
  .ask-row { width: 100%; display: flex; gap: 10px; align-items: center; padding: 8px; border: 0; border-radius: 10px; background: none; color: inherit; font: inherit; text-align: left; }
  .ask-row:hover { background: var(--hover); }
  .icon { flex: none; display: grid; place-items: center; border-radius: 50%; background: color-mix(in srgb, var(--brand) 14%, transparent); color: var(--brand); }
  .text { min-width: 0; flex: 1; display: grid; gap: 2px; }
  .title { font-weight: 600; color: var(--accent); }
  .question { min-width: 0; color: var(--meta); font-size: 0.9em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .card { margin: 4px 0; padding: 12px 12px 10px; border: 1px solid color-mix(in srgb, var(--brand) 30%, var(--border)); border-radius: 12px;
    background: color-mix(in srgb, var(--brand) 5%, var(--bg)); }
  .card p { margin: 0; }
  .waiting { display: flex; align-items: center; gap: 10px; color: var(--meta); font-size: 0.93em; }
  .spinner { flex: none; width: 18px; height: 18px; border-radius: 50%; border: 2.5px solid color-mix(in srgb, var(--brand) 20%, transparent); border-top-color: var(--brand); animation: spin 0.9s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
  @media (prefers-reduced-motion: reduce) { .spinner { animation-duration: 2.5s; } }
  .problem { color: var(--meta); font-size: 0.93em; }
  .answer { display: flex; gap: 8px; align-items: flex-start; line-height: 1.45; white-space: pre-wrap; overflow-wrap: anywhere; }
  .answer-icon { flex: none; padding-top: 2px; color: var(--brand); }
  .card .sources-title { margin-top: 10px; color: var(--meta); font-size: 0.8em; font-weight: 600; }
  .sources { list-style: none; margin: 2px -6px 0; padding: 0; }
  .card .small { margin-top: 8px; color: var(--meta); font-size: 0.78em; }
  .card .small + .small { margin-top: 2px; }
</style>
