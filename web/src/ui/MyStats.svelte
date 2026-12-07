<script lang="ts">
  // « Mes stats » (iPhone MyStatsView, Android MyStatsScreen): the reactions I received and gave over a period,
  // asked each time. Contract: `GET /users/me/stats`.
  import type { MyStats, StatsPeriod } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { evolution, personName, plural, starText, STATS_PERIODS, STATS_TEXT } from '../lib/logic/reactionStats'
  import { titleOf } from './rows'
  import Avatar from './Avatar.svelte'

  let { session, onBack }: { session: Session; onBack: () => void } = $props()

  let period = $state<StatsPeriod>('week')
  let stats = $state<MyStats | null>(null)
  let failure = $state<string | null>(null)
  let attempt = 0

  $effect(() => {
    void load(period)
  })

  async function load(asked: StatsPeriod) {
    const mine = ++attempt
    stats = null
    failure = null
    try {
      const loaded = await session.myStats(asked)
      if (mine !== attempt) return
      if (loaded === null) failure = STATS_TEXT.unavailable
      else stats = loaded
    } catch {
      if (mine === attempt) failure = STATS_TEXT.offline
    }
  }

  function conversationTitle(id: string, fallback: string): string {
    const conversation = session.data.conversations[id]
    return conversation ? titleOf(session.data, conversation, session.me.id) : fallback
  }

  /** Green when it went up or stayed, red when it went down, as in the apps. */
  function trend(current: number, previous: number | undefined): 'up' | 'down' {
    return previous === undefined || current >= previous ? 'up' : 'down'
  }
</script>

<div class="stats" data-testid="my-stats">
  <button type="button" class="button-plain back" onclick={onBack}>‹ Réglages</button>
  <h3>{STATS_TEXT.title}</h3>
  <div class="segmented" role="radiogroup" aria-label="Période">
    {#each STATS_PERIODS as p (p.period)}
      <button type="button" role="radio" aria-checked={period === p.period} class:on={period === p.period} onclick={() => (period = p.period)}>{p.label}</button>
    {/each}
  </div>

  {#if failure}
    <p class="empty">{failure}</p>
  {:else if !stats}
    <p class="empty">Chargement…</p>
  {:else}
    {#if stats.received === 0 && stats.given === 0}<p class="empty">{STATS_TEXT.empty}</p>{/if}
    <div class="counts">
      {#each [{ title: STATS_TEXT.received, value: stats.received, previous: stats.received_previous }, { title: STATS_TEXT.given, value: stats.given, previous: stats.given_previous }] as count (count.title)}
        {@const change = evolution(count.value, count.previous)}
        <div class="count">
          <span class="count-title">{count.title}</span>
          <span class="count-value">{count.value}</span>
          {#if change}<span class="change {trend(count.value, count.previous)}">{change}</span>{/if}
        </div>
      {/each}
    </div>

    {#if stats.star_message}
      <section>
        <h4>{STATS_TEXT.star}</h4>
        <blockquote class="star">{starText(stats.star_message.kind, stats.star_message.body)}</blockquote>
        <p class="meta">{conversationTitle(stats.star_message.conversation_id, 'Conversation')} · {plural(stats.star_message.count, 'réaction')}</p>
      </section>
    {/if}

    {#each [{ title: STATS_TEXT.fans, list: stats.fans }, { title: STATS_TEXT.favorites, list: stats.favorites }] as people (people.title)}
      {#if people.list.length}
        <section>
          <h4>{people.title}</h4>
          <ul class="people">
            {#each people.list as person (person.user_id)}
              {@const user = session.data.users[person.user_id]}
              <li>
                <Avatar name={personName(user)} mediaId={user?.avatar_media_id ?? null} size={28} />
                <span class="name">{personName(user)}</span>
                <span class="number">{person.count}</span>
              </li>
            {/each}
          </ul>
        </section>
      {/if}
    {/each}

    {#if stats.top_received_emoji || stats.top_given_emoji}
      <section>
        <h4>{STATS_TEXT.emojis}</h4>
        <ul class="people">
          {#if stats.top_received_emoji}<li><span class="name">{STATS_TEXT.topReceived}</span><span class="emoji">{stats.top_received_emoji}</span></li>{/if}
          {#if stats.top_given_emoji}<li><span class="name">{STATS_TEXT.topGiven}</span><span class="emoji">{stats.top_given_emoji}</span></li>{/if}
        </ul>
      </section>
    {/if}

    {#if stats.crowns.length}
      <section>
        <h4>{STATS_TEXT.crowns}</h4>
        <ul class="people">
          {#each stats.crowns as id (id)}<li><span class="name">{conversationTitle(id, 'Groupe')}</span></li>{/each}
        </ul>
      </section>
    {/if}
  {/if}
</div>

<style>
  .back { margin: -6px 0 6px -8px; font-weight: 500; }
  h3 { margin: 0 0 12px; font-size: 1em; }
  h4 { margin: 0 0 6px; font-size: 0.78em; font-weight: 600; text-transform: uppercase; letter-spacing: 0.04em; color: var(--meta); }
  section { margin-top: 18px; }
  .empty { margin: 14px 0 0; color: var(--meta); }
  .segmented { display: flex; gap: 2px; padding: 2px; border-radius: 9px; background: var(--hover); border: 1px solid var(--border); }
  .segmented button { flex: 1; border: 0; background: none; padding: 6px 10px; border-radius: 7px; font-weight: 500; color: var(--meta); }
  .segmented button:hover:not(.on) { color: var(--text); }
  .segmented button.on { background: var(--bg); color: var(--text); box-shadow: 0 1px 3px rgb(0 0 0 / 0.14); }
  @media (prefers-color-scheme: dark) { .segmented button.on { background: color-mix(in srgb, var(--text) 24%, var(--bg)); } }
  .counts { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; margin-top: 16px; }
  .count { display: grid; gap: 2px; padding: 12px 14px; border-radius: 12px; background: var(--sidebar); border: 1px solid var(--border); }
  .count-title { color: var(--meta); font-size: 0.85em; font-weight: 500; }
  .count-value { font-size: 1.7em; font-weight: 700; font-variant-numeric: tabular-nums; line-height: 1.15; }
  .change { font-size: 0.8em; font-weight: 500; }
  .change.up { color: #2e7d32; }
  .change.down { color: var(--failure); }
  @media (prefers-color-scheme: dark) { .change.up { color: #81c784; } }
  .star { margin: 0; padding: 10px 12px; border-left: 3px solid var(--brand); border-radius: 0 10px 10px 0; background: var(--bubble-in); white-space: pre-wrap; overflow-wrap: anywhere;
    display: -webkit-box; -webkit-line-clamp: 4; line-clamp: 4; -webkit-box-orient: vertical; overflow: hidden; }
  .meta { margin: 6px 0 0; color: var(--meta); font-size: 0.85em; }
  .people { list-style: none; margin: 0; padding: 0; }
  .people li { display: flex; align-items: center; gap: 10px; min-height: 38px; }
  .name { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .number { color: var(--meta); font-variant-numeric: tabular-nums; }
  .emoji { font-size: 1.3em; }
</style>
