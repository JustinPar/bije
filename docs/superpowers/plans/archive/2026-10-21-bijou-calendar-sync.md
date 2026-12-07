# Bijou : l'événement ajouté à l'agenda suit le Bijou — Implementation Plan

> **For agentic workers:** fast mode (see memory « bije-fast-mode »): one implementer per client in parallel, in the
> same worktree, each committing only its own directory; TDD for the pure logic, one smoke check of the UI, full
> suites once at the end; one review per client, then one whole-branch review. Steps use `- [ ]`.

**Goal:** a Bijou added with 📅 stays in step with the Bijou in the user's calendar (updated, removed), and the web
offers « Mettre à jour dans mon agenda ».

**Architecture:** clients only, server unchanged. A pure decision function in each kit (BijeKit, `web/src/lib/logic`,
Android `kit`) says what to do with a linked calendar event, driven by shared cases. Each native app keeps a
device-local link table (Bijou id → calendar event id + fingerprint) and reconciles it whenever Bijoux change in the
local cache and at launch. The web keeps « added » records in `localStorage` and shows a banner / notification action.

**Tech Stack:** EventKit (iOS 17+/macOS 14+, full access), Android `CalendarContract` (READ/WRITE_CALENDAR), Svelte +
Web Push.

**Spec:** `docs/superpowers/specs/2026-10-21-bijou-calendar-sync-design.md` (issue #255).

## Global Constraints

- Only 📅 adds an event; never on « Je participe ».
- Full calendar access asked on the first 📅, preceded by « Pour mettre l'événement à jour tout seul si le Bijou
  change ». Refused: today's behaviour (frozen copy) plus « Sans accès à l'agenda, l'événement ne suivra pas les
  changements du Bijou. ».
- Texts: « Ajouté à ton agenda », 📅 state « Dans mon agenda », action « Retirer de mon agenda », web banner « Ce
  Bijou a changé depuis que tu l'as ajouté à ton agenda » + button « Mettre à jour dans mon agenda », cancelled
  banners « Ce Bijou est annulé : retire-le de ton agenda » / « Tu as répondu « Non » : retire-le
  de ton agenda », Google re-add title suffix « (mis à jour) ».
- Tracked fields = today's 📅 event (`calendarEvent`: « 💎 » title, start, end or start + 2 h, location, notes with
  the Bijou link, URL). Banner and settings changes never touch the calendar.
- Delete when: cancelled, my answer « Non », Bijou gone from the cache / 404. « Peut-être » keeps it. Event deleted by
  hand: forget the link, never recreate.
- Before creating, look for an existing event carrying the Bijou's URL and attach to it (no duplicate across devices
  sharing a calendar, nor with frozen copies made before).
- Server, API and `contract/fixtures/` unchanged. Never run Mac UI tests or anything driving the Mac.

## Review Focus

1. Access refused or revoked later: nothing written, no crash, 📅 asks again on next tap.
2. Event deleted by hand in the calendar app: link forgotten, never recreated, 📅 back to « Ajouter à mon agenda ».
3. Several changes while the app is closed: one update at next launch with the latest values.
4. Bijou dropped from the cache (uninvited, 404): event deleted, link forgotten.
5. Two devices sharing a calendar (iPhone + Mac): the second 📅 attaches to the existing event by URL.

---

### Task 0 (lead): shared cases

**Files:** Create `contract/cases/calendar_sync.json`.

- [ ] Write cases for `decide(link, bijou, eventExists) -> action` with action ∈ `none`, `update`, `delete`,
  `forget`:
  - no link → `none`;
  - link, Bijou missing → `delete`; cancelled → `delete`; `my_status` `declined` → `delete`;
  - link, event missing in the calendar → `forget` (wins over everything but a missing link);
  - same fingerprint → `none`; different → `update`; `maybe`, `going`, `invited` with different fingerprint → `update`.
- [ ] Web cases for `webBanner(added, bijou) -> "none" | "changed" | "remove"`: not added → none; cancelled or
  declined or missing → remove; fingerprint differs → changed; same → none.
- [ ] Commit `test(contract): calendar sync cases (#255)`.

### Task 1: Apple (BijeKit + Bije, iPhone and Mac)

**Files:** BijeKit `Presentation/CalendarSync.swift` (pure: `CalendarSync.fingerprint(_ e: BijouRules.CalendarEvent) ->
String`, `CalendarSync.decide(link: CalendarLink?, bijou: CalendarSync.BijouState?, eventExists: Bool) -> Action`),
link storage (GRDB table `calendarLink` via a new migration, or `UserDefaults`: implementer's choice, keep it in
BijeKit `Store`), app `Bije/Platform/CalendarAdd.swift` rewritten on EventKit full access for both platforms
(replaces `EKEventEditViewController` on iPhone and the `.ics` on Mac), a reconciler run after each Bijou save in the
cache and at launch, 📅 button states on the Bijou page (`BijouView.swift`).

- [ ] Failing BijeKit tests reading `contract/cases/calendar_sync.json`, then `CalendarSync`; green.
- [ ] Link storage + reconciler with an `EventStoreProtocol` seam (create, update, delete, find by URL, exists) and
  tests with a fake store covering Review Focus 1–5.
- [ ] EventKit implementation, `NSCalendarsFullAccessUsageDescription` in Info (via `project.yml`), 📅 states and
  texts.
- [ ] `swift test`, iOS simulator build, macOS local-signing build; one simulator smoke of 📅 (permission prompt
  accepted in the simulator via `xcrun simctl privacy … grant calendar`). Commit `feat(ios): …(#255)`.

### Task 2: Android (kit + app)

**Files:** kit `presentation/CalendarSync.kt` (same `fingerprint`, `decide`, cases test), kit link storage (Room
table or DataStore, follow the store's pattern), app `ui/bijoux/CalendarIntents.kt` replaced by a `CalendarWriter`
on `CalendarContract` (permission request on first 📅, default calendar = primary visible Google calendar, else first
writable), reconciler after Bijou cache changes and at start, 📅 states on `BijouScreen`.

- [ ] Failing kit tests from the shared cases, then the logic; green.
- [ ] Reconciler with a fake writer covering Review Focus 1–5.
- [ ] `CalendarContract` writer, manifest permissions, 📅 states and texts.
- [ ] Unit tests, `assembleDebug`, lint; one emulator smoke if available. Commit `feat(android): …(#255)`.

### Task 3: Web

**Files:** `web/src/lib/logic/calendarSync.ts` (`fingerprint`, `webBanner`, cases test), `localStorage` records
`{ fingerprint, sequence, via: "google" | "ics" }` per Bijou (wrapped in try/catch), `ics()` gains `SEQUENCE:<n>`,
Google re-add title with « (mis à jour) », banner on `BijouView.svelte`, Web Push: when a `bijou_id` notification
arrives for an added Bijou whose banner is not `none`, show the « Mettre à jour dans mon agenda » action where
supported (`public/sw.js`), clicking opens the Bijou page.

- [ ] Failing Vitest from the shared cases, then the logic; green.
- [ ] Records, `SEQUENCE`, suffix, banner, notification action; component test of the banner.
- [ ] `npm test`, `npm run check`, build. Commit `feat(web): …(#255)`.

### Task 4 (lead): docs, review, PR

- [ ] `docs/fonctionnalites.md` (row « Bouton 📅 » and a new line), spec parent « Bouton 📅 » pointing to the new
  spec, `docs/notes-de-version.md` line, `CLAUDE.md` « État du projet » line.
- [ ] One review per client, then a whole-branch review; fix wave.
- [ ] Merge `origin/develop`, run the suites, push, PR to `develop` (Closes #255), review requested from JustinPar.
