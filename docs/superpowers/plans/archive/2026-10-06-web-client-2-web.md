# Client web, partie 2 : le site — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The v1 web client of the spec (socle), served by the server of part 1, deployed with it, and the rules and docs that make the web a client like the others.

**Architecture:** Svelte 5 + Vite + TypeScript in `web/`. Pure, unit-tested modules under `web/src/lib/` (API client, sync data and loop, live socket, outbox, presentation logic ported from BijeKit), one Svelte `$state` session object that wires them, and Svelte components under `web/src/ui/`. The server serves `web/dist` (part 1, `WEB_DIR`).

**Tech Stack:** Svelte 5, Vite 8, TypeScript, Vitest (unit), Playwright (end-to-end against a local server).

**Spec:** `docs/superpowers/specs/2026-10-06-web-client-design.md`. Rules to port: `docs/superpowers/research/2026-10-06-bijekit-logic-for-web.md` (the reference for every presentation behaviour below; its test cases are ported). Part 1: `docs/superpowers/plans/archive/2026-10-06-web-client-1-server.md` (PR #69).

The user waived the review of this plan (2026-10-06): it is the record of the work, executed natively.

## Global Constraints

- Desktop only, 1024 px wide and more. French UI strings, French typography in visible text (non-breaking space before `: ; ! ? %` where the iPhone uses it; the BijeKit strings are copied as they are).
- Same origin as the API; cookie session; `X-Bije-Client: web` on every non-GET request (`web/src/lib/api/client.ts`).
- No local storage of data: a reload resyncs. Only per-browser conveniences may use `localStorage` (none needed in v1).
- Behaviour copied from BijeKit as written in the research doc; graphemes (`Intl.Segmenter`) for character limits; `fr-FR` dates.
- Tests: `cd web && npm test` (Vitest), `npm run check` (svelte-check), `npm run build`; `npm run e2e` (Playwright, needs Postgres and the server built).
- Code and identifiers in English, docs in French.

## Review Focus

- A reload while sends are waiting: the outbox is in memory, so they are lost; the composer must not clear a draft before the send is queued, and a waiting send must be visible. Pinned in Task 4 (outbox) and Task 8 (UI).
- An event for a conversation not yet known (joined while the tab was open): full resync from 0, never a crash. Task 2.
- A second tab: only one live connection; the other tab says so and can take over. Task 10.
- The cookie dies (logout from the iPhone's device list): every API answer 401 → back to the sign-in screen. Task 7.
- An image that is not JPEG/PNG (HEIC from an iPhone export, WebP): converted in the browser before upload, or a clear error. Task 9.

---

### Task 1: Project scaffold — DONE (commit with Task 2)
`web/` from `npm create vite@latest -- --template svelte-ts`, Vitest, Playwright, dev proxy to `:8080` (`vite.config.ts`), `.gitignore`.

### Task 2: API types, client, sync data and loop
- `web/src/lib/api/types.ts`, `client.ts` (`Api`, `ApiError`).
- `web/src/lib/sync/data.ts`: `Data`, `emptyData`, `applySnapshot` (keeps older history of conversations still present), `applyEvent(data, event, me)` → new messages of others, `addHistory`, `messagesOf`; `UnknownConversation` error for an event on a conversation neither known nor created in the batch; `message.updated` and `reaction.set` only for known messages.
- `web/src/lib/sync/syncer.ts`: `Syncer.sync()` coalescing, `has_more` loop, `sync_reset` → cursor 0 (at most 2 per call), unknown conversation → redo from 0.
- Tests: every fixture of `contract/fixtures` used by the web decodes and applies (`sync_snapshot`, `sync_events`, `messages_page`, `web_session`, `ws_frames`, `upload`, `quick_reactions`), plus the cases of research §7.

### Task 3: Live socket
`web/src/lib/live/socket.ts`: `LiveSocket` (ping 30 s, reconnect 1, 2, 4… 30 s, reset on success, `typing`), `liveUrl`. Tests with a fake socket and fake timers.

### Task 4: Outbox
`web/src/lib/outbox/outbox.ts`: `Outbox(api, deliver)`, `items`, `sendText`, `sendPhoto(conversation, jpeg, caption, replyTo)`, `flush()`, `retry`, `discard`. Research §8: order kept, upload once, definitive (4xx except 401/408/429) → `failed` and continue, other errors stop the drain, no timer. Tests port `OutboxTests`.

### Task 5: Presentation logic
`web/src/lib/logic/`: `markdown.ts` (blocks, inline spans, `hasFormatting`, `plainText`), `mentions.ts` (`mentionRanges`, composer `query`/`suggestions`/`complete`), `layout.ts` (runs, day separators), `text.ts` (typing line, previews, list preview, member count), `dates.ts` (time, day, list timestamp, muted until; time zone parameter), `reads.ts` (receipt, unread count, unread divider), `alert.ts` (local notification content), `people.ts` (title, initials, author colour, bot), `quick.ts` (resolve). Tests: the cases of the research doc.

### Task 6: Session object
`web/src/lib/session.svelte.ts`: `$state` holder: signed-in user, `Data`, outbox items, presence (online set), typing (expires after 5 s), quick reactions; methods `start()`, `stop()`, `send…`, `react`, `markRead`, `loadOlder`; syncs on connect and on poke; flushes the outbox after each sync; on 401 anywhere → signed out.

### Task 7: Sign-in, registration, app shell
`web/src/ui/`: `App.svelte` (asks `/auth/web/session`, then sign-in or main), `SignIn.svelte`, `Register.svelte` (`/invite/{code}`), `Main.svelte` (two columns), routing on `location.pathname` (`/`, `/c/{id}`, `/invite/{code}`) with `history.pushState`. Device name: « Navigateur (<browser> sur <OS>) ». Logout in a profile menu.

### Task 8: Conversation list and conversation view (text)
List: title, avatar, preview, list timestamp, unread badge (99+), search by name, sorted by last activity. Conversation: header (avatar, title, members or « en ligne »), bubbles with runs, day separators, Markdown and mentions, unread divider, « Lu / Lu par n », pending and failed sends (Réessayer, Supprimer), composer (Entrée envoie, Maj+Entrée saut de ligne, mentions suggestions), typing line, loading older history at the top.

### Task 9: Photos, replies, reactions
Photos: thumbnail (`/media/{id}/thumb`), full screen on click, send from file picker, drag and drop, paste; conversion to JPEG through a canvas (max 2048 px, quality 0.9), refusal message otherwise. Replies: « Répondre » on a message, quote in the composer and in the bubble, click on the quote scrolls to the original (loading history if needed). Reactions: hover bar with the resolved quick reactions, toggle mine, chips with counts, who reacted on hover.

### Task 10: Read state, notifications, title, tabs
`PUT …/read` when the conversation is on screen and the tab visible. Notifications (spec §7): button « Activer les notifications », alert content from `alert.ts`, click focuses the tab on the conversation. Tab title `(n) Bije`. One active tab (`BroadcastChannel('bije')`): the others show « Bije est ouvert dans un autre onglet » + « Utiliser ici ».

### Task 11: End-to-end tests
`web/e2e/`: Playwright starts the server (`cargo run` with a fresh database, `WEB_DIR=web/dist`, `PUBLIC_URL=http://localhost:<port>`), creates an invite through the CLI, and covers: registration by invite, sign-in, sending a text, receiving one in real time from a second browser context, a photo, a reaction, a reply, older history, notification content with the tab hidden (Notification API stubbed).

### Task 12: Deployment
`deploy/build.sh` builds `web/` (`npm ci && npm run build`) and copies `web/dist` to `deploy/dist/web`; `deploy/package.sh` puts it in the archive as `web/`; `deploy/tests/package_test.sh` updated; `.github/workflows/server.yml` triggers on `web/**`, sets up Node, runs `npm ci && npm test && npm run build` before the build; `deploy/verify.sh` checks that `/` with `Accept: text/html` returns the page.

### Task 13: Rules, docs, issue
`CLAUDE.md`, `docs/superpowers/specs/2026-10-03-client-parity-design.md`, `docs/superpowers/specs/2026-09-30-bijsender-design.md`, `README.md` (clients, Tests section with the web commands), `contract/README.md` (the web decodes the fixtures), `docs/fonctionnalites.md` (Web column: ✅ for the socle, the rest → the single catch-up issue). Open the catch-up issue « Web : rattrapage des fonctionnalités » (checklist of the missing rows) and cite it in the table and the PR.
