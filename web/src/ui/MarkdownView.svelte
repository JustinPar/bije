<script lang="ts">
  import { parseMarkdown, type Span } from '../lib/logic/markdown'
  import { withMentions } from './segments'

  let { text, names }: { text: string; names: string[] } = $props()
  const doc = $derived(parseMarkdown(text))
</script>

{#snippet spans(list: Span[])}
  {#each withMentions(list, names) as part, i (i)}
    {#if part.code}<code class:mention={part.mention}>{part.text}</code>
    {:else if part.link}<a href={part.link} target="_blank" rel="noopener noreferrer" class:b={part.bold} class:i={part.italic} class:s={part.strikethrough}>{part.text}</a>
    {:else}<span class:b={part.bold} class:i={part.italic} class:s={part.strikethrough} class:mention={part.mention}>{part.text}</span>{/if}
  {/each}
{/snippet}

<div class="md">
  {#each doc.blocks as block, i (i)}
    {#if block.kind === 'paragraph'}
      <p>{@render spans(block.spans)}</p>
    {:else if block.kind === 'heading'}
      <p class="h{block.level}">{@render spans(block.spans)}</p>
    {:else if block.kind === 'quote'}
      <blockquote>{@render spans(block.spans)}</blockquote>
    {:else if block.kind === 'listItem'}
      <p class="item"><span class="marker">{block.marker}</span><span>{@render spans(block.spans)}</span></p>
    {:else if block.kind === 'codeBlock'}
      <pre><code>{block.code}</code></pre>
    {/if}
  {/each}
</div>

<style>
  .md { display: grid; gap: 4px; white-space: pre-wrap; overflow-wrap: anywhere; }
  p { margin: 0; }
  .h1 { font-size: 1.35em; font-weight: 700; }
  .h2 { font-size: 1.2em; font-weight: 700; }
  .h3 { font-size: 1.07em; font-weight: 700; }
  blockquote { margin: 0; padding-left: 8px; border-left: 3px solid currentColor; opacity: 0.85; }
  .item { display: flex; gap: 6px; }
  .marker { flex: none; }
  pre { margin: 0; padding: 8px; border-radius: 8px; background: rgb(127 127 127 / 0.15); overflow-x: auto; white-space: pre; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.92em; }
  :not(pre) > code { padding: 0 3px; border-radius: 4px; background: rgb(127 127 127 / 0.15); }
  .b { font-weight: 700; }
  .i { font-style: italic; }
  .s { text-decoration: line-through; }
  .mention { color: var(--mention-color, var(--accent)); font-weight: 600; text-decoration: var(--mention-decoration, none); }
  a { color: inherit; text-decoration: underline; }
</style>
