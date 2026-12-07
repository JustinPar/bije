<script lang="ts">
  // « Classement : depuis le début » of a group (iPhone ConversationDetailsView, Android ConversationDetailsScreen):
  // loaded by ConversationInfo when the panel opens, and again when the crown moves, then passed in.
  import type { Leaderboard } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { LEADERBOARD_TEXT, personName } from '../lib/logic/reactionStats'
  import Avatar from './Avatar.svelte'
  import Crowned from './Crowned.svelte'

  /** `board`: null while loading, or offline (`offline`) before it ever loaded. */
  let { session, board, offline }: { session: Session; board: Leaderboard | null; offline: boolean } = $props()

  const max = $derived(Math.max(1, ...(board?.entries.map((e) => e.score) ?? [])))
</script>

<section data-testid="leaderboard">
  <h3>{LEADERBOARD_TEXT.title}</h3>
  {#if board}
    {#if board.entries.length === 0 || board.entries.every((e) => e.score === 0)}
      <p class="empty">{LEADERBOARD_TEXT.empty}</p>
    {:else}
      <ol>
        {#each board.entries as entry, i (entry.user_id)}
          {@const user = session.data.users[entry.user_id]}
          <li class:king={entry.user_id === board.king_user_id}>
            <span class="rank">{i + 1}</span>
            <Crowned king={entry.user_id === board.king_user_id} size={28}>
              <Avatar name={personName(user)} mediaId={user?.avatar_media_id ?? null} size={28} />
            </Crowned>
            <span class="name">{entry.user_id === session.me.id ? `${personName(user)} (toi)` : personName(user)}</span>
            <span class="bar" aria-hidden="true"><span style:width="{(entry.score / max) * 100}%"></span></span>
            <span class="score">{entry.score}</span>
          </li>
        {/each}
      </ol>
    {/if}
  {:else if offline}
    <p class="empty">{LEADERBOARD_TEXT.offline}</p>
  {:else}
    <p class="empty">Chargement…</p>
  {/if}
</section>

<style>
  section { margin-top: 14px; padding-bottom: 14px; margin-bottom: 14px; border-bottom: 1px solid var(--border); }
  h3 { margin: 0 0 8px; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  .empty { margin: 0; color: var(--meta); }
  ol { list-style: none; margin: 0; padding: 0; display: grid; gap: 2px; }
  li { display: grid; grid-template-columns: 18px auto minmax(0, 1fr) 72px 28px; align-items: center; gap: 10px; min-height: 42px; padding: 0 4px; border-radius: 8px; }
  li.king { background: color-mix(in srgb, #f5b301 10%, transparent); }
  .rank { color: var(--meta); font-size: 0.85em; font-variant-numeric: tabular-nums; text-align: center; }
  .name { font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .bar { height: 6px; border-radius: 3px; background: var(--hover); overflow: hidden; }
  .bar span { display: block; height: 100%; border-radius: 3px; background: var(--brand-secondary); }
  li.king .bar span { background: #e0a100; }
  .score { text-align: right; font-weight: 600; font-variant-numeric: tabular-nums; }
</style>
