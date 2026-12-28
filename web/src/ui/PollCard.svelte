<script lang="ts">
  // A poll in its bubble (docs/superpowers/specs/2026-10-17-polls-design.md): one row per answer with its
  // bar and count, my answers checked; touching an answer votes at once (online only).
  import { memberNameIn } from '../lib/logic/memberName'
  import type { Message, Poll } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { canAddOption, closesLabel, isClosed, pollResults, toggledVotes, votersLabel } from '../lib/logic/poll'
  import Avatar from './Avatar.svelte'

  let { message, poll, session, mine }: { message: Message; poll: Poll; session: Session; mine: boolean } = $props()

  const closed = $derived(isClosed(poll))
  const results = $derived(pollResults(poll.options.map((o) => o.votes), poll.closed_at !== null))
  const myVotes = $derived(poll.my_votes ?? [])
  let busy = $state(false)
  let adding = $state(false)
  let newOption = $state('')
  /** The answer whose voters are listed (nominative polls). */
  let shownVoters = $state<string | null>(null)

  async function vote(optionId: string) {
    if (closed || busy) return
    busy = true
    try {
      await session.votePoll(message, toggledVotes(poll, myVotes, optionId))
    } finally {
      busy = false
    }
  }

  async function add() {
    if (!canAddOption(poll, newOption)) return
    busy = true
    try {
      await session.addPollOption(message, newOption.trim())
      newOption = ''
      adding = false
    } finally {
      busy = false
    }
  }

  const name = (id: string) => memberNameIn(session.data, message.conversation_id, id, 'Compte supprimé').text
</script>

<div class="poll" class:mine data-testid="poll">
  <div class="head">📊 Sondage{poll.anonymous ? ' · anonyme' : ''}{poll.multiple ? ' · plusieurs choix' : ''}</div>
  <div class="question">{poll.question}</div>
  <ul role={poll.multiple ? 'group' : 'radiogroup'} aria-label={poll.question}>
    {#each poll.options as option, i (option.id)}
      {@const chosen = myVotes.includes(option.id)}
      {@const winner = results.winners.includes(i)}
      <li>
        <button
          class="option" class:chosen class:winner disabled={closed || busy}
          role={poll.multiple ? 'checkbox' : 'radio'} aria-checked={chosen}
          aria-label={`${option.text}, ${option.votes} vote${option.votes > 1 ? 's' : ''}`}
          onclick={() => vote(option.id)}
        >
          <span class="box" class:round={!poll.multiple}>{chosen ? '✓' : ''}</span>
          <span class="text">{winner ? '🏆 ' : ''}{option.text}</span>
          <span class="count">{option.votes}</span>
          <span class="bar" style:width={`${results.widths[i] * 100}%`}></span>
        </button>
        {#if option.voters && option.voters.length > 0}
          <button class="voters" onclick={() => (shownVoters = shownVoters === option.id ? null : option.id)} aria-label={`Votants pour ${option.text}`}>
            {#each option.voters.slice(0, 5) as id (id)}
              <Avatar name={name(id)} mediaId={session.data.users[id]?.avatar_media_id ?? null} size={18} />
            {/each}
            {#if option.voters.length > 5}<span class="more">+{option.voters.length - 5}</span>{/if}
          </button>
          {#if shownVoters === option.id}
            <div class="names">{option.voters.map(name).join(', ')}</div>
          {/if}
        {/if}
      </li>
    {/each}
  </ul>
  {#if poll.allow_add && !closed}
    {#if adding}
      <form class="add" onsubmit={(e) => { e.preventDefault(); void add() }}>
        <input bind:value={newOption} maxlength="100" placeholder="Nouvelle réponse" aria-label="Nouvelle réponse" />
        <button type="submit" disabled={!canAddOption(poll, newOption) || busy}>Ajouter</button>
      </form>
    {:else}
      <button class="link" onclick={() => (adding = true)}>+ Ajouter une réponse</button>
    {/if}
  {/if}
  <div class="foot">
    {votersLabel(poll.voter_count)}{#if closed} · Terminé{:else if poll.closes_at} · {closesLabel(poll.closes_at)}{/if}
  </div>
</div>

<style>
  .poll { --tint: var(--accent); --chosen-bar: 30%; --bar: 12%; min-width: 240px; max-width: 360px; display: grid; gap: 6px; }
  /* My bubble is the accent itself in light mode, and a custom style may be close to it: its text colour stands out, in
     lighter bars so the text over them stays readable. */
  .poll.mine, :global(.bubble.styled) .poll { --tint: currentColor; --chosen-bar: 16%; --bar: 8%; }
  .head { font-size: 0.8em; opacity: 0.8; }
  .question { font-weight: 700; }
  ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 6px; }
  .option { position: relative; width: 100%; display: flex; align-items: center; gap: 8px; padding: 6px 8px; border: 1px solid color-mix(in srgb, currentColor 25%, transparent); border-radius: 8px; background: none; color: inherit; text-align: left; overflow: hidden; }
  .option:disabled { cursor: default; }
  .option:not(:disabled):hover { background: color-mix(in srgb, currentColor 8%, transparent); }
  .box { flex: none; width: 16px; height: 16px; border: 1.5px solid currentColor; border-radius: 3px; display: grid; place-items: center; font-size: 11px; line-height: 1; }
  .box.round { border-radius: 50%; }
  .chosen .box { border-color: var(--tint); color: var(--tint); font-weight: 700; box-shadow: inset 0 0 0 1px var(--tint); }
  .text { flex: 1; min-width: 0; overflow-wrap: anywhere; position: relative; z-index: 1; }
  .winner .text { font-weight: 700; }
  .count { flex: none; font-variant-numeric: tabular-nums; position: relative; z-index: 1; }
  .bar { position: absolute; left: 0; top: 0; bottom: 0; background: color-mix(in srgb, currentColor var(--bar), transparent); pointer-events: none; }
  .chosen .bar { background: color-mix(in srgb, var(--tint) var(--chosen-bar), transparent); }
  .voters { display: flex; gap: 2px; align-items: center; margin: 2px 0 0 24px; border: 0; background: none; padding: 0; color: inherit; }
  .more { font-size: 0.75em; margin-left: 4px; }
  .names { font-size: 0.8em; margin-left: 24px; opacity: 0.85; }
  .add { display: flex; gap: 6px; }
  .add input { flex: 1; min-width: 0; }
  .link { border: 0; background: none; padding: 0; color: inherit; text-decoration: underline; text-align: left; font-size: 0.9em; }
  .foot { font-size: 0.8em; opacity: 0.8; }
</style>
