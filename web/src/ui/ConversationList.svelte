<script lang="ts">
  import { onDestroy, untrack } from 'svelte'
  import type { Message } from '../lib/api/types'
  import type { Session } from '../lib/session.svelte'
  import { listTimestamp } from '../lib/logic/dates'
  import { badgeText, looksUnread, readAction, readActionError, READ_ACTION_TITLES, showsUnreadDot, type ReadAction } from '../lib/logic/reads'
  import Avatar from './Avatar.svelte'
  import ConversationMenu from './ConversationMenu.svelte'
  import KindIcon from './KindIcon.svelte'
  import { listSearch } from '../lib/logic/listSearch'
  import { avatarOf, rows, searchContext, titleOf, type Row } from './rows'
  import { lineParts, MessageSearch, resultLine, resultPrefix, SEARCH_TEXT, type MessageSearchState, type ResultLine } from '../lib/logic/messageSearch'
  import { AskAi, askShown, sourceLine, type AskState } from '../lib/logic/askAi'
  import AskAiCard from './AskAiCard.svelte'
  import { memberNameIn } from '../lib/logic/memberName'
  import { nearEnd } from './nearEnd'

  let { session, selectedId, onSelect, onOpenMessage }: {
    session: Session; selectedId: string | null; onSelect: (id: string) => void
    /** A result of « Messages » (#31): its conversation opens on it. */
    onOpenMessage: (message: Message) => void
  } = $props()
  let query = $state('')
  let now = $state(new Date())
  $effect(() => {
    const timer = setInterval(() => (now = new Date()), 60_000)
    return () => clearInterval(timer)
  })

  const all = $derived(rows(session.data, session.outbox, session.me.id, now))
  /** While the field holds text: people first, then groups with the members found (#46). */
  const found = $derived(
    query.trim()
      ? listSearch(query, all.map((row) => ({ id: row.id, kind: row.conversationKind === 'direct' ? ('direct' as const) : ('group' as const), title: row.title, row })),
          searchContext(session.data, session.me.id, session.blocked))
      : null,
  )

  // « Messages » (#31): the server searches the whole history, from 2 characters, 300 ms after the last key.
  let results = $state<MessageSearchState>({ query: '', messages: [], phase: 'idle', next: null })
  const messageSearch = new MessageSearch((q, before, signal) => session.searchMessages(q, { before, signal }), (state) => (results = state))
  // « Demander à l'IA » (spec 2026-11-06): the first row of the results, a question on all my conversations.
  let ask = $state<AskState>({ question: '', card: { kind: 'row' } })
  const asker = new AskAi((question, signal) => session.askAi(question, null, signal), (state) => (ask = state), () => (session.askSupport.ask = false))
  $effect(() => {
    const text = query
    untrack(() => {
      messageSearch.search(text)
      asker.edit(text)
    })
  })
  onDestroy(() => {
    messageSearch.stop()
    asker.stop()
  })
  /** A message as a result row, with its conversation's look; null for a conversation this browser does not know (yet). */
  function resultRow(message: Message, line: ResultLine) {
    const conversation = session.data.conversations[message.conversation_id]
    if (!conversation) return null
    const me = session.me.id
    return {
      message,
      title: titleOf(session.data, conversation, me),
      avatar: avatarOf(session.data, conversation, me),
      prefix: resultPrefix({
        isMine: message.author_id === me,
        authorName: memberNameIn(session.data, conversation.id, message.author_id).text,
        isGroup: conversation.kind === 'group',
      }),
      line,
    }
  }
  const messageRows = $derived(results.messages.flatMap((message) => resultRow(message, resultLine(results.query, message)) ?? []))
  /** The server found nothing (an older one, 404, has no section at all). */
  const noMessages = $derived(results.phase === 'idle' || results.phase === 'unavailable'
    || (results.phase === 'ready' && messageRows.length === 0 && results.next === null))
  /** « Aucun résultat pour … »: the three sections empty, the search over. */
  const nothingFound = $derived(!!found && found.directs.length + found.people.length + found.groups.length === 0 && noMessages)

  /** The row whose menu is open, and where the menu opens. */
  let menu = $state<{ id: string; x: number; y: number } | null>(null)
  /** That row as it is now; gone (I left the group meanwhile): no menu. */
  const menuRow = $derived(menu ? all.find((r) => r.id === menu?.id) ?? null : null)
  let error = $state<string | null>(null)

  function contextMenu(event: MouseEvent, row: Row) {
    event.preventDefault()
    // From the keyboard (menu key, Maj+F10) there may be no pointer position: under the row then.
    if (event.clientX || event.clientY) menu = { id: row.id, x: event.clientX, y: event.clientY }
    else openUnder(event.currentTarget as HTMLElement, row)
  }

  function openUnder(element: HTMLElement, row: Row) {
    const rect = element.getBoundingClientRect()
    menu = { id: row.id, x: rect.left, y: rect.bottom + 4 }
  }

  /**
   * What the menu offers, decided from the row as shown. Plain values: the menu closes before the item
   * runs, and a `{@const}` read after that would be computed again without a row.
   */
  function menuItems(row: Row) {
    const action = readAction(row)
    const id = row.id
    return [{ title: READ_ACTION_TITLES[action], testId: `conversation-${action}`, run: () => void perform(action, id) }]
  }

  /** A person found by the search: my direct conversation with them, created if needed, opens. */
  async function startDirect(userId: string) {
    error = null
    try {
      const id = await session.startDirect(userId)
      query = ''
      onSelect(id)
    } catch {
      error = 'La conversation n’a pas pu être ouverte.'
    }
  }

  /** « Marquer comme non lu » or « Marquer comme lu »; a refusal is said above the list. */
  async function perform(action: ReadAction, id: string) {
    error = null
    try {
      if (action === 'markUnread') await session.markUnread(id)
      else await session.markConversationRead(id)
    } catch (e) {
      error = readActionError(action, e)
    }
  }
</script>

{#snippet messageResult(result: NonNullable<ReturnType<typeof resultRow>>, testId: string)}
  <button class="row" role="option" aria-selected="false" onclick={() => onOpenMessage(result.message)} data-testid={testId}>
    <Avatar name={result.title} mediaId={result.avatar.mediaId} emoji={result.avatar.emoji} kind={result.avatar.kind} size={44} />
    <span class="text">
      <span class="top">
        <span class="title">{result.title}</span>
        <span class="date">{listTimestamp(new Date(result.message.created_at), now)}</span>
      </span>
      <span class="excerpt">{result.prefix}{#if result.line.sign}{result.line.sign}&nbsp;{/if}{#each lineParts(result.line) as part, i (i)}{#if part.bold}<strong>{part.text}</strong>{:else}{part.text}{/if}{/each}</span>
    </span>
  </button>
{/snippet}

{#snippet askSource(message: Message)}
  {@const result = resultRow(message, sourceLine(message))}
  {#if result}{@render messageResult(result, 'ask-source')}{/if}
{/snippet}

{#snippet conversationRow(row: Row, members: string[])}
  <li class:menu-open={menu?.id === row.id}>
    <button class="row" class:selected={row.id === selectedId} role="option" aria-selected={row.id === selectedId} onclick={() => onSelect(row.id)}
      oncontextmenu={(e) => contextMenu(e, row)} data-testid="conversation-row">
      <Avatar name={row.title} mediaId={row.avatarMediaId} emoji={row.avatarEmoji} kind={row.kind} size={44} />
      <span class="text">
        <span class="top">
          <span class="title"><KindIcon kind={row.conversationKind} labelled />{row.title}</span>
          <span class="date" class:unread={looksUnread(row) && !row.muted}>{listTimestamp(row.date, now)}</span>
        </span>
        {#if members.length > 0}<span class="found" data-testid="search-members">avec {members.join(', ')}</span>{/if}
        <span class="bottom">
          <span class="preview">{row.preview}</span>
          {#if row.unread > 0}
            <span class="badge" class:muted={row.muted} aria-label="{row.unread} non lus">{badgeText(row.unread)}</span>
          {:else if showsUnreadDot(row)}
            <span class="dot" class:muted={row.muted} role="img" aria-label="marquée comme non lue" data-testid="conversation-row-dot"></span>
          {/if}
        </span>
      </span>
    </button>
    <button class="more" title="Plus d’actions" aria-label="Actions pour {row.title}" aria-haspopup="menu" aria-expanded={menu?.id === row.id}
      onclick={(e) => openUnder(e.currentTarget, row)} data-testid="conversation-row-menu">⋯</button>
  </li>
{/snippet}

<div class="list">
  <!-- Registrations emit no event: the people to offer are fetched when the search starts. -->
  <input class="field search" type="search" placeholder="Rechercher" bind:value={query} aria-label="Rechercher une conversation"
    onfocus={() => void session.refreshDirectory().catch(() => {})} />
  {#if error}<p class="error-text banner" role="alert">{error} <button class="button-plain" onclick={() => (error = null)}>OK</button></p>{/if}
  <ul role="listbox" aria-label="Conversations">
    {#if found}
      {#if askShown(ask, session.askSupport, results.phase)}
        <li class="ask"><AskAiCard {ask} onAsk={() => asker.ask()} source={askSource} shown={(m) => !!session.data.conversations[m.conversation_id]} option /></li>
      {/if}
      {#if found.directs.length > 0 || found.people.length > 0}
        <li class="section" role="presentation">Personnes</li>
        {#each found.directs as direct (direct.id)}{@render conversationRow(direct.row, [])}{/each}
        {#each found.people as user (user.id)}
          <li>
            <button class="row" role="option" aria-selected="false" onclick={() => void startDirect(user.id)} data-testid="search-person">
              <Avatar name={user.display_name} mediaId={user.avatar_media_id} size={44} />
              <span class="text">
                <span class="title">{user.display_name}</span>
                <span class="preview">Démarrer une conversation</span>
              </span>
            </button>
          </li>
        {/each}
      {/if}
      {#if found.groups.length > 0}
        <li class="section" role="presentation">Groupes</li>
        {#each found.groups as group (group.conversation.id)}{@render conversationRow(group.conversation.row, group.members)}{/each}
      {/if}
      {#if nothingFound}
        <li class="empty">Aucun résultat pour « {query.trim()} »</li>
      {:else if results.phase !== 'idle' && results.phase !== 'unavailable'}
        <li class="section" role="presentation">{SEARCH_TEXT.section}</li>
        {#each messageRows as result (result.message.id)}
          <li>{@render messageResult(result, 'search-message')}</li>
        {/each}
        {#if results.phase === 'loading' && messageRows.length === 0}
          <li class="status" role="status">{SEARCH_TEXT.searching}</li>
        {:else if noMessages}
          <li class="status">{SEARCH_TEXT.none}</li>
        {:else if results.phase === 'error' || results.phase === 'rateLimited'}
          <li class="status" role="alert">
            {results.phase === 'error' ? SEARCH_TEXT.error : SEARCH_TEXT.rateLimited}
            <button class="button-plain" onclick={() => messageSearch.retry()}>{SEARCH_TEXT.retry}</button>
          </li>
        {:else if results.phase === 'ready' && results.next !== null}
          <li class="end" role="presentation" use:nearEnd={{ count: results.messages.length, onVisible: () => void messageSearch.loadMore() }}></li>
        {/if}
      {/if}
    {:else}
      {#each all as row (row.id)}
        {@render conversationRow(row, [])}
      {:else}
        <li class="empty">{session.ready ? 'Aucune conversation pour l’instant' : 'Chargement…'}</li>
      {/each}
    {/if}
  </ul>
</div>

{#if menu && menuRow}
  <ConversationMenu x={menu.x} y={menu.y} label="Actions pour {menuRow.title}" items={menuItems(menuRow)} onClose={() => (menu = null)} />
{/if}

<style>
  .list { display: flex; flex-direction: column; min-height: 0; flex: 1; }
  .search { margin: 0 12px 8px; width: auto; padding: 7px 10px; }
  .banner { margin: 0 12px 8px; }
  ul { list-style: none; margin: 0; padding: 0 6px 12px; overflow-y: auto; overflow-x: hidden; flex: 1; }
  li { position: relative; }
  .row { width: 100%; display: flex; gap: 10px; align-items: center; padding: 8px; border: 0; border-radius: 10px; background: none; text-align: left; }
  /* The whole item, « ⋯ » included: the row stays lit while the pointer is on the button. */
  li:hover .row:not(.selected) { background: var(--hover); }
  .row.selected { background: var(--selected); }
  .text { min-width: 0; flex: 1; display: grid; gap: 2px; }
  /* Grid and flex items keep their content's width unless told they may shrink (min-width: 0). */
  .top, .bottom { display: flex; gap: 8px; align-items: baseline; justify-content: space-between; min-width: 0; }
  .title { min-width: 0; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .date { color: var(--meta); font-size: 0.8em; flex: none; }
  .date.unread { color: var(--accent); }
  .preview { min-width: 0; color: var(--meta); font-size: 0.9em; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .badge { flex: none; min-width: 20px; height: 20px; padding: 0 6px; border-radius: 10px; background: var(--brand); color: #fff; font-size: 0.75em; font-weight: 700; display: grid; place-items: center; }
  .badge.muted, .dot.muted { background: var(--meta); }
  /* Where the badge would be, centred under it. */
  .dot { flex: none; align-self: center; width: 12px; height: 12px; margin-right: 4px; border-radius: 50%; background: var(--brand); }
  /* Over the time, shown on hover or keyboard focus (like the « ⋯ » of the messages). Transparent rather than
     hidden: it stays focusable, so Tab reaches it and the focus can come back to it when the menu closes. */
  .more { display: grid; opacity: 0; position: absolute; top: 7px; right: 8px; width: 30px; height: 22px; padding: 0; place-items: center; border: 1px solid var(--border); border-radius: 11px;
    background: var(--bg); color: var(--meta); font-weight: 700; line-height: 1; box-shadow: var(--shadow); }
  .more:hover { background: var(--hover); }
  li:hover .more, li:focus-within .more, li.menu-open .more { opacity: 1; }
  /* The time steps aside meanwhile (faded, not hidden: it stays in the row's name for screen readers). */
  li:hover .date, li:focus-within .date, li.menu-open .date { opacity: 0; }
  .section { padding: 12px 8px 4px; color: var(--meta); font-size: 0.8em; font-weight: 600; }
  .found { min-width: 0; font-size: 0.9em; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .empty { padding: 24px 12px; color: var(--meta); text-align: center; font-size: 0.93em; }
  /* Two lines at most, the end cut by the display. */
  .excerpt { min-width: 0; color: var(--meta); font-size: 0.9em; overflow: hidden; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; line-clamp: 2;
    overflow-wrap: anywhere; }
  .excerpt strong { color: var(--text); font-weight: 700; }
  .status { padding: 8px 12px; color: var(--meta); font-size: 0.9em; }
  .ask { padding-top: 2px; }
  .end { height: 1px; }
</style>
