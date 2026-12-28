// Generated from contract/openapi.json by `npm run api:types` (scripts/api-types.mjs): do not edit by hand.

export interface paths {
    "/health": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Server state
         * @description Database, AI and transcription. 503 when the database is down; the AI being down gives `degraded` with a 200: messaging works without it.
         */
        get: operations["getHealth"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/health/live": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The process answers
         * @description Answers while the process runs, without touching the database or the AI.
         */
        get: operations["getLiveness"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/openapi.json": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * This description, as OpenAPI
         * @description This document (OpenAPI 3.1), generated from the server's code, with this server's address and real examples. It carries `Access-Control-Allow-Origin: *`: a tool opened in a browser (Swagger Editor, Scalar, Postman, Bruno…) or a client generator can load it.
         */
        get: operations["getOpenApi"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/docs/api": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * This description, as a web page
         * @description The same description laid out for a browser, without script or outside resource.
         */
        get: operations["getApiDocs"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/logout": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Sign out
         * @description Deletes the calling device: its token stops working, it gets no more notifications.
         */
        post: operations["logout"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/web/session": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Current session
         * @description Who is signed in: the site calls it when it loads.
         */
        get: operations["getWebSession"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/devices/push-token": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Get notifications
         * @description Saves the calling device's notification token: exactly one of `apns_token` (iPhone, Mac), `fcm_token` (Android) or `web_push` (a browser's `PushSubscription.toJSON()`). Send it at every launch and when it changes. `computes_badge: true` (an app that counts its icon badge over all its accounts): APNs notifications then carry no `badge`; every notification carries `server`, the server's address. `push_key` and `key_id` (with `apns_token` or `fcm_token`): the notifications go through the push relay, sealed for this key; `apns_sandbox: true` for a development build's APNs token. The token leaves my other devices that had it; a Web Push subscription leaves every other device, whatever the account (a shared browser).
         */
        post: operations["setPushToken"];
        /**
         * Stop notifications
         * @description Removes the calling device's APNs, FCM and Web Push tokens, and its `push_key`.
         */
        delete: operations["deletePushToken"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/devices/web-push-key": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The server's Web Push key
         * @description The VAPID public key (RFC 8292) a browser subscribes with. It stays the same across restarts.
         */
        get: operations["getWebPushKey"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/devices": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My devices
         * @description My sessions, AI agents included (`kind: agent`).
         */
        get: operations["listDevices"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/devices/{device_id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Revoke a device
         * @description Its token stops working at once. Revoking oneself is allowed. For an AI agent, it also cuts its refresh.
         */
        delete: operations["revokeDevice"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/users": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Every user
         * @description Everyone, the AIs (`kind: bot`) and `bije_app` (`kind: system`) included. Recognise them by `kind`, never by id.
         */
        get: operations["listUsers"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/invites": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My invitations
         * @description My active invitations (sign-ups left, not expired), the most recent first.
         */
        get: operations["listInvites"];
        put?: never;
        /**
         * Create an invitation
         * @description A link to send to someone so they create their account. `uses`: sign-ups it allows, 1 to 20 (default 1); `days`: how long it lasts, 1 to 30 (default 7). At most 20 active invitations (sign-ups left, not expired) per person. The new account remembers who invited it (shown to the operator with the reports).
         */
        post: operations["createInvite"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/invites/{code}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Withdraw an invitation
         * @description The link stops working at once. The accounts already made with it stay.
         */
        delete: operations["revokeInvite"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/commands": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Slash commands
         * @description In menu order. A `server` command is sent as a text message; an `app` command opens a screen of the app.
         */
        get: operations["listCommands"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/commands/bijou-draft": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Prefill a Bijou
         * @description Reads a title and a day in the text of `/bijou` (Paris time, 20:00 without an hour).
         */
        post: operations["draftBijou"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/reminders": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Schedule a reminder
         * @description No message is created now. When due, `/rappel` posts « ⏰ Rappel de … » in the conversation; `/rappelperso` writes in my conversation with myself. Moments: delays (« 2h », « 3 jours »), days (« demain », « lundi 14h »), dates (« 10/11 », « 25 décembre »), Paris time. 50 pending reminders at most.
         */
        post: operations["scheduleReminder"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/me/reminders": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My pending reminders
         * @description The three kinds, soonest first.
         */
        get: operations["listMyReminders"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/reminders/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Cancel a reminder
         * @description Its author, while it is pending.
         */
        delete: operations["cancelReminder"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/users/me": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My profile
         * @description My `UserDto`, plus what only I see of myself: `server_admin`.
         */
        get: operations["getMe"];
        put?: never;
        post?: never;
        /**
         * Delete my account
         * @description For good. My messages stay readable by the others, under « Compte supprimé ». Every device of mine goes, I leave my groups (their ownership passes on), the name becomes free.
         */
        delete: operations["deleteMe"];
        options?: never;
        head?: never;
        /**
         * Edit my profile
         * @description Name, photo, bubble style. An absent field is unchanged; `avatar_media_id: null` removes the photo, `message_style: null` goes back to the default bubbles. A change emits `user.updated` for everyone.
         */
        patch: operations["updateMe"];
        trace?: never;
    };
    "/users/me/terms": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Accept the terms of use
         * @description Once per account, for all its devices: `terms_accepted` becomes true in my settings (`settings.changed`). Idempotent.
         */
        put: operations["acceptTerms"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/users/{id}/block": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Block a person
         * @description Idempotent. Neither of us can write, edit, react, vote, schedule a `/rappel` or share a Bijou in our direct conversation any more (403 `blocked`, its history stays), and a reminder pending there is not posted. They cannot add me to a group (403 `blocked`) and their Bijou invitations skip me silently. I get no notification for their messages in groups, nor for the reminders bije_app posts there for them. Private: the list is in my settings (`blocked_user_ids`, `settings.changed`), never shown to them. A person only, with an account: not the AI, its personas, bije_app, a deleted account.
         */
        put: operations["blockUser"];
        post?: never;
        /**
         * Unblock a person
         * @description Idempotent. Changes `blocked_user_ids` in my settings (`settings.changed`).
         */
        delete: operations["unblockUser"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/users/me/stats": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My reaction stats
         * @description Reactions received and given, fans, favourites, star message and crowns, over all my conversations. `week`: 7 rolling days; `month`: the calendar month; `all`: ever.
         */
        get: operations["getMyStats"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/media": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Upload a media
         * @description The first step of an `image`, `voice`, `video` or `file` message, a profile or group photo, a Bijou's banner. The media is mine; its `id` is then a `media_id`.
         *
         *     - `message` (default): JPEG, PNG, GIF or WebP (no HEIC), 20 MiB at most. Orientation applied, metadata removed, re-encoded as JPEG (2048 px at most). An animated GIF or WebP is kept as is (15 MB, 1024 px, 500 frames at most).
         *     - `avatar`: a still image, 1024 px at most, square 200×200 thumbnail. `banner`: a still image, 1600 px at most.
         *     - `voice`: AAC in MP4 (`.m4a`), 5 MiB and 5:05 at most.
         *     - `video`: MP4 or MOV with an H.264 or HEVC track, 100 MB and 5:05 at most, kept as is (the server decodes nothing); the app sends the first frame as `poster` (an image, 20 MiB at most).
         *     - `file`: any file, 1 byte to 25 MB, kept as is.
         *     - `gif`: no file; the server fetches the GIF `gif_id` from Klipy (20 a minute at most).
         */
        post: operations["uploadMedia"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/media/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Download a media
         * @description The stored file, with its `Content-Type`; a file also carries `Content-Disposition: attachment`. Seen by its owner, the members of a conversation where it is sent or shown as a link card, everyone for a profile photo or a public group's photo, the members for a group photo, whoever sees the Bijou for its banner.
         */
        get: operations["getMedia"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/media/{id}/thumb": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * A media's thumbnail
         * @description JPEG, 400 px at most (a 200×200 square for a profile photo or a banner). A voice recording or a file has none: the file itself. Same rights as `GET /media/{id}`.
         */
        get: operations["getMediaThumb"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/gifs/trending": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Trending GIFs
         * @description The server asks Klipy on my behalf: Klipy sees neither the user, the device, nor the IP address. 60 calls a minute per person over both search routes.
         */
        get: operations["trendingGifs"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/gifs/search": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Search GIFs
         * @description The server asks Klipy on my behalf: Klipy sees neither the user, the device, nor the IP address. 60 calls a minute per person over both search routes.
         */
        get: operations["searchGifs"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/search/messages": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Search the messages
         * @description The whole history of my conversations. A message is found when it holds **every** word, in any order, case and accents ignored. Also searches voice transcripts, file names and polls. 60 searches a minute.
         */
        get: operations["searchMessages"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/search/ask": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Ask the AI
         * @description A question in plain words, answered for me alone from my messages, with the messages it cites. Nothing is posted nor marked read. Slow (6 minutes at worst): allow a long timeout. A new question replaces the one under way. 20 questions an hour.
         */
        post: operations["askAi"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/gifs/preview/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * A GIF's animated preview
         * @description Animated WebP (2 MB at most), for an `id` of a page still cached.
         */
        get: operations["previewGif"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/sync": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Synchronize
         * @description The core of the apps: a whole state, then the changes.
         *
         *     - `since=0`: `snapshot` set, `events` empty, keep `cursor`.
         *     - `since=<cursor>`: the next events (500 at most), `snapshot` null. When `has_more`, call again at once with the new `cursor`.
         *     - Always keep the returned `cursor`, even without events. Events follow the current membership: a conversation left sends nothing more (but my `member.removed`).
         *     - 409 `sync_reset`: a cursor too old (90 days of history) or from elsewhere; drop everything and start again from `since=0`.
         */
        get: operations["sync"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/ws": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * WebSocket
         * @description A WebSocket (`wss://…/ws`) authenticated like the rest: the `Authorization` header on the opening request (a browser uses its cookie, with `Origin` equal to the site's address). JSON text frames only.
         *
         *     - The server sends `poke` when something changes: then call `GET /sync`. Nothing is replayed after a cut: always sync after (re)connecting.
         *     - The client sends `{"type":"ping"}` about every 30 s; after 90 s without any frame the server closes.
         *     - A connected device that sent a frame less than 40 s ago gets no push notification: the `poke` is enough.
         *
         *     One connection per device: the newest replaces the older one.
         */
        get: operations["websocket"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Create a conversation
         * @description A group: I become its owner and admin, `title` (1 to 80 characters) is required, `member_ids` may be empty and may hold AIs. People in `member_ids` who blocked me are not added and come back in `skipped_member_ids`. A direct conversation: exactly one `member_ids` (my own id: the conversation with myself, « Toi »); idempotent, a pair has only one (200 when it exists), even when one of us blocked the other (nobody can write in it then).
         */
        post: operations["createConversation"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/public": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Public groups
         * @description Every public group, member or not, without its messages: join it to read.
         */
        get: operations["listPublicGroups"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/public/seen": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * I saw the public groups
         * @description The groups made public until `listed_at` are no longer `is_new` for me, on all my devices. The body is optional.
         */
        put: operations["markPublicGroupsSeen"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        /**
         * Edit a group
         * @description Group admins (except `agents_blocked` in a direct conversation, either member's own refusal). An absent field is unchanged; nothing is applied when one is refused. Emits `conversation.updated`; some changes also write a `system` line.
         */
        patch: operations["updateConversation"];
        trace?: never;
    };
    "/conversations/{id}/join": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Join a public group
         * @description I join with the group's role for new members and can read its whole history. Already a member: nothing changes.
         */
        post: operations["joinPublicGroup"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/members": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Add a member
         * @description Group admins. The person starts with nothing unread and a line « X a rejoint la conversation » is written. Already a member: nothing changes. In a Bijou's discussion, it invites to the Bijou, for whoever may invite (the person joins by answering).
         */
        post: operations["addMember"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/members/{user_id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Remove a member, or leave
         * @description Removing oneself is leaving the group; removing someone else is for admins. The owner cannot be removed, nor leave while another human is in the group: they hand it over first.
         */
        delete: operations["removeMember"];
        options?: never;
        head?: never;
        /**
         * Make admin, or take the role back
         * @description Group admins. Never for the owner (who stays admin) nor an AI (always a member).
         */
        patch: operations["setMemberRole"];
        trace?: never;
    };
    "/conversations/{id}/owner": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Hand the group over
         * @description The owner only. The new owner becomes admin if needed; the former one stays admin.
         */
        put: operations["transferOwnership"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/mute": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Mute notifications
         * @description For me only; `muted_until` absent or null unmutes. A mention by a person still notifies.
         */
        put: operations["muteConversation"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/nickname": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * My nickname and title in a group
         * @description Each member for themself, groups only. Both fields are the full state: absent, null or blank removes. A nickname change writes a `system` line.
         */
        put: operations["setNickname"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/auto-save-photos": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Save this conversation's photos
         * @description My own choice for this conversation, private, over my settings' `auto_save_photos`; absent or null follows them again.
         */
        put: operations["setAutoSavePhotos"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/shared": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Media, links and files
         * @description From the whole history, newest first. Page with `next_before`, not with the count: a `links` page may be short, even empty, and still have a next one.
         */
        get: operations["listShared"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/bijoux": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The Bijoux of a conversation
         * @description The Bijoux created from this conversation that I see (not a private one I am not invited to): upcoming ones first, soonest first, then past ones, latest first, cancelled ones among them at their date. 200 at most. Only the direct children.
         */
        get: operations["listConversationBijoux"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/quick-reactions": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * My emoji list for a conversation
         * @description The reaction menu takes, in order: my list for the conversation, the group's, my general list, the app's emojis. A list holds 1 to 8 emojis; `null` or absent removes it.
         */
        put: operations["setConversationQuickReactions"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/settings": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        /**
         * My settings for a conversation
         * @description My choice to show the others' styles in this conversation; `null` goes back to the general choice.
         */
        patch: operations["updateConversationSettings"];
        trace?: never;
    };
    "/conversations/{id}/leaderboard": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Reaction leaderboard
         * @description Reactions each member received since the group began, and its king.
         */
        get: operations["getLeaderboard"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/quick-reactions": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My reaction emojis
         * @description The reaction menu takes, in order: my list for the conversation, the group's, my general list, the app's emojis. A list holds 1 to 8 emojis; `null` or absent removes it.
         */
        get: operations["getQuickReactions"];
        /**
         * My general emoji list
         * @description The reaction menu takes, in order: my list for the conversation, the group's, my general list, the app's emojis. A list holds 1 to 8 emojis; `null` or absent removes it.
         */
        put: operations["setQuickReactions"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/settings": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My settings
         * @description Personal: nobody else sees them.
         */
        get: operations["getSettings"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        /**
         * Edit my settings
         * @description An absent or null field is unchanged. A change emits `settings.changed` for my other devices.
         */
        patch: operations["updateSettings"];
        trace?: never;
    };
    "/conversations/{id}/messages": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Older history
         * @description The `/sync` snapshot only holds the last 50 messages of each conversation; this goes further back. A member also reads what was said before they joined.
         */
        get: operations["listMessages"];
        put?: never;
        /**
         * Send a message
         * @description The message is stored, pushed to the members and notified to offline devices. Sending the same `client_id` again returns the original message with a 200 and does nothing else.
         *
         *     - `@ia` (or the handle of another AI of the group) makes the AI answer in the conversation, a little later.
         *     - A server command (`/qui`, `/rappelatous`, `/traduire`, `/reecrire`; list: `GET /commands`) at the start of the text or after whitespace runs (« salut /qui » draws someone); reminders and translations only at the very start; `//qui` escapes it. `/rappelperso` is refused here (400): it goes to `POST /conversations/{id}/reminders`.
         *     - A text message's link gets its card later, through `message.updated`.
         */
        post: operations["sendMessage"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/read": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Mark as read
         * @description The position only goes up and stops at the last message. Also clears the « unread » mark. My other devices update their badge.
         */
        put: operations["markRead"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/unread": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Mark as unread
         * @description Like WhatsApp: the conversation shows as unread, without changing what the others see of my reading. Cleared by the next `PUT …/read`.
         */
        put: operations["markUnread"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/ai/summary": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Summarize my unread messages
         * @description A private summary, by topic, of what I missed. Nothing is marked read nor posted. Slow: allow more than 120 s.
         */
        post: operations["summarizeUnread"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conversations/{id}/ai/memory": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The AI's memory of a group
         * @description What the AI remembers of the group, read-only. To make it forget, write to it (« @ia oublie que… »).
         */
        get: operations["getAiMemory"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/messages/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Delete a message
         * @description The author only, with no time limit. The message stays, emptied (`deleted_at`, `body: ""`, no media): show it as deleted. Already deleted: 200, nothing changes.
         */
        delete: operations["deleteMessage"];
        options?: never;
        head?: never;
        /**
         * Edit a message
         * @description The author only, with no time limit. Sets `edited_at`.
         */
        patch: operations["editMessage"];
        trace?: never;
    };
    "/messages/{id}/reactions/{emoji}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * React
         * @description Idempotent. A person may set several different emojis on a message.
         */
        put: operations["addReaction"];
        post?: never;
        /**
         * Take a reaction back
         * @description Idempotent.
         */
        delete: operations["removeReaction"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/messages/{id}/report": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Report a message
         * @description Sends the message to the server's operator for review (within 24 h): bije_app posts it in the moderation group. Any message of another member, the AI's and the agents' too, except `system` lines. Reporting the same message again keeps one report and replaces its reason. The message stays as it is.
         */
        post: operations["reportMessage"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/messages/{id}/translation": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Translate a message for myself
         * @description Nothing is posted: the translation is for the requester alone. `lang`: a code or a name of `GET /translation/languages`; absent, the `locale` (`fr-FR`), then French. Translates a text, a caption or a done voice transcript. One translation per message and language is kept for the members (no new AI call); editing or deleting the message forgets it.
         */
        post: operations["translateMessage"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/translation/languages": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Translation languages
         * @description The languages « Traduire en… » offers, in the list's order, with their French names.
         */
        get: operations["listTranslationLanguages"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/messages/{id}/poll/votes": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Vote
         * @description Replaces my answers; `[]` takes my vote back. One answer unless the poll is `multiple`. Emits `message.updated` (the totals) for everyone and `poll.voted` for my other devices.
         */
        put: operations["votePoll"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/messages/{id}/poll/options": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Add an answer
         * @description When the poll allows it (`allow_add`): 1 to 100 characters, not a duplicate, 20 answers at most.
         */
        post: operations["addPollOption"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/messages/{id}/poll/close": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Close a poll
         * @description Its author, or a group admin. Writes the result as a `system` line. Already closed: 200, nothing changes.
         */
        post: operations["closePoll"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My Bijoux
         * @description The ones I see: public, or private with an answer of mine. 50 a page. `upcoming`: soonest first; `past`: latest first.
         */
        get: operations["listBijoux"];
        put?: never;
        /**
         * Create a Bijou
         * @description Creates the event, its discussion (a group I own), my « going » answer, the invitations (200 at most; people who blocked me are left out, silently), then its card in `origin_conversation_id`. Title 1 to 80 characters, start between now and 2 years ahead, end 7 days later at most, place 200 and description 2000 characters at most.
         */
        post: operations["createBijou"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/suggestions": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My Bijou suggestions
         * @description « Qui est chaud ? »: when people say yes to an outing I proposed, the AI suggests making it a Bijou.
         */
        get: operations["listBijouSuggestions"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/suggestions/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Dismiss a suggestion
         * @description Again is a no-op.
         */
        delete: operations["dismissBijouSuggestion"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/{id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * A Bijou
         * @description A Bijou hidden from me (private, without an invitation) answers 404 on all its routes.
         */
        get: operations["getBijou"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        /**
         * Edit a Bijou
         * @description The organizers. An absent field is unchanged; `null` clears the description, place, end or banner. A new time or place is written in the discussion and notified to the guests. A Bijou hidden from me (private, without an invitation) answers 404 on all its routes.
         */
        patch: operations["updateBijou"];
        trace?: never;
    };
    "/bijoux/{id}/cancel": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Cancel a Bijou
         * @description The organizers. For good; the guests are told.
         */
        post: operations["cancelBijou"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/{id}/share": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Share a Bijou in a conversation
         * @description Posts its card, when I may invite. With `invite_members`, people who blocked me are not invited, silently.
         */
        post: operations["shareBijou"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/{id}/response": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        /**
         * Answer a Bijou
         * @description `going` and `maybe` put me in the discussion, `declined` takes me out. The owner cannot decline.
         */
        put: operations["respondToBijou"];
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/{id}/invitations": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Invite
         * @description The organizers; for a public Bijou, whoever sees it; for a private one, the guests who did not answer no, when `guests_can_invite`. 200 people at most; someone who already answered, no included, is not invited again, nor is someone who blocked me (silently).
         */
        post: operations["inviteToBijou"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bijoux/{id}/invitations/{user_id}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        post?: never;
        /**
         * Uninvite
         * @description The organizers. Private Bijou: the person no longer sees it; public: their answer becomes `declined`. Never the owner nor the AI.
         */
        delete: operations["uninviteFromBijou"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/me/calendar-feed": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * My Agenda Bije address
         * @description A calendar to subscribe to in Google Calendar, Apple Calendar…, with the Bijoux I go to. Made on the first call.
         */
        get: operations["getCalendarFeed"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/me/calendar-feed/reset": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Change my calendar's address
         * @description The former address stops working.
         */
        post: operations["resetCalendarFeed"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/me/calendar-feed/offered": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * The subscription was offered
         * @description Remembers that the app showed the offer to subscribe.
         */
        post: operations["markCalendarFeedOffered"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/agenda/{file}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The Agenda Bije (iCalendar)
         * @description No sign-in: the token in the address is the key. The Bijoux I go to that started in the last 30 days or start later; a cancelled one stays 30 days, marked « ❌ Annulé ». Calendar apps refresh it every 15 minutes.
         */
        get: operations["getCalendarFile"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/.well-known/apple-app-site-association": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Apple universal links
         * @description Read by Apple: a Bijou's link (`/b/<id>`) opens in the iPhone and Mac app.
         */
        get: operations["appleAppSiteAssociation"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/.well-known/bije-relay/{nonce}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Push relay challenge
         * @description Called by the push relay while this server registers with it: answers the nonce in the address, as plain text, if the server sent it to its relay less than two minutes ago.
         */
        get: operations["pushRelayChallenge"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/confidentialite.html": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Privacy policy
         * @description The privacy policy of this server, for a browser, naming its operator (`OPERATOR_NAME`, `OPERATOR_CONTACT`). The apps link to it.
         */
        get: operations["privacyPage"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/support.html": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Help
         * @description The help page of this server, for a browser, with its operator's contact. The apps link to it.
         */
        get: operations["supportPage"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/conditions.html": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Terms of use
         * @description The terms of use of this server, for a browser, accepted at sign-up (`accepted_terms`). The apps link to it.
         */
        get: operations["termsPage"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/bije-logo.svg": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Logo
         * @description The Bije logo (SVG), shown by the privacy, help and terms pages and used as their icon, with or without the web site.
         */
        get: operations["logo"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/server/info": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The server's name, colour and icon
         * @description What the apps show of the server: its badge (icon, else the short name's first letter on its colour), its name in the accounts and « Rejoindre », its short name in the filters and notifications. Public: read before signing up. Chosen by the server's administrator (`PATCH /server/info`, `PUT /server/icon`); until then, from the server's variables: `SERVER_NAME` (else `OPERATOR_NAME`, else the host of its address), `SERVER_SHORT_NAME` (else the name's first word, 12 characters at most), `SERVER_COLOR` (else none). A change emits `server.updated`.
         */
        get: operations["getServerInfo"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        /**
         * Change the server's name or colour
         * @description For the server's administrator (`server_admin` of `GET /users/me`), in « Mon serveur ». An absent field is unchanged; `null` brings a field back to its default, from the server's variables (`SERVER_NAME`, `SERVER_SHORT_NAME`, `SERVER_COLOR`). Emits `server.updated` for everyone.
         */
        patch: operations["updateServerInfo"];
        trace?: never;
    };
    "/server/icon": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The server's icon
         * @description The image, JPEG. Public. `ETag` names the image: send it back as `If-None-Match` to get 304 while it has not changed. `icon_url` of `GET /server/info` adds `?v=<version>`: that address never changes content.
         */
        get: operations["getServerIcon"];
        /**
         * Change the server's icon
         * @description For the server's administrator. The image is first uploaded as a profile photo (`POST /media`, `purpose=avatar`: a still JPEG, 1024 px at most), cropped square by the app. Emits `server.updated` for everyone; `icon_url` changes.
         */
        put: operations["setServerIcon"];
        post?: never;
        /**
         * Remove the server's icon
         * @description For the server's administrator: the apps show the short name's first letter on the colour again. Emits `server.updated` for everyone.
         */
        delete: operations["deleteServerIcon"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/server/ai": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * The server's AI
         * @description For the server's administrator, in « Mon serveur »: which provider and model answer @ia, the summaries, the translations and everything else the AI does, with the providers offered. Never the key: only whether there is one.
         */
        get: operations["getServerAi"];
        /**
         * Choose the server's AI
         * @description For the server's administrator. Replaces the server's variables (`AI_PROVIDER`…) from the next call on, without a restart. The key is stored encrypted and never given back; without `api_key`, the current one is kept as long as neither the provider nor the address changes. Try first with `POST /server/ai/test`. An outside service reads a group only once one of its admins allows it (`ai_cloud_provider` of `PATCH /conversations/{id}`), and never a direct conversation. Emits `server.updated` for everyone.
         */
        put: operations["setServerAi"];
        post?: never;
        /**
         * Back to the server's variables
         * @description For the server's administrator: forgets the provider and the key chosen here, and uses the server's variables again (`AI_PROVIDER`…; none: no AI). Emits `server.updated` for everyone.
         */
        delete: operations["resetServerAi"];
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/server/ai/test": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Try an AI before choosing it
         * @description For the server's administrator: asks the provider for one word with these settings, saving nothing and sending nobody's messages. A provider's refusal is a 200 with `ok: false`, its reason (`kind`) and its own words (`detail`). Can take as long as an answer (`AI_TIMEOUT_SECS`, 120 seconds by default).
         */
        post: operations["testServerAi"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/.well-known/oauth-protected-resource": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * MCP resource metadata
         * @description RFC 9728. For the AI assistants (Claude, ChatGPT, Cursor…) users connect to their account, not for the apps. The server may switch them off (`MCP_ENABLED=false`: 404).
         */
        get: operations["oauthProtectedResource"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/.well-known/oauth-protected-resource/mcp": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * MCP resource metadata (at `/mcp`'s address)
         * @description The same document, at the address derived from `/mcp`.
         */
        get: operations["oauthProtectedResourceMcp"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/.well-known/oauth-authorization-server": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Authorization server metadata
         * @description RFC 8414: OAuth 2.1, authorization code with PKCE `S256`, public clients (registered, or described by a metadata document).
         */
        get: operations["oauthAuthorizationServer"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/oauth/token": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Get or refresh an agent's token
         * @description `authorization_code` creates the agent's device; `refresh_token` replaces both tokens (the old ones stop working).
         */
        post: operations["oauthToken"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/mcp": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * MCP server
         * @description Model Context Protocol over Streamable HTTP, stateless, JSON answers only. Tools: reading `list_conversations`, `get_unread`, `read_messages`, `search_messages`; writing `send_message`, `react`, `mark_read`. Reading marks nothing read. The writes of all of a person's agents are limited: 3 messages an hour in a conversation, 5 conversations an hour, 20 messages a day, 30 reactions an hour. 120 requests a minute per agent. A conversation that blocks agents does not exist for them.
         */
        post: operations["mcp"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/register": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Sign up with an invitation
         * @description Creates the account and a first device, and returns its token. No sign-up without an invitation: codes are made in the apps (`POST /invites`) or on the server (`server invite`). The invitation link is `<server>/invite/<code>`: send its last part as `invite_code`. While the server has no human account, its setup code (`SETUP_CODE`, see `GET /auth/setup`) is accepted as `invite_code` too; the first account then gets a « Modération » group, chosen as the moderation group if none is. The first account of a server is its administrator (`server_admin`). `accepted_terms: true` records that the person accepted the terms of use (`/conditions.html`); without it the account's `terms_accepted` stays false. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`).
         */
        post: operations["register"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/login": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Sign in
         * @description Every sign-in creates a new device and its token. The token does not expire: it works until the device is signed out or revoked. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`).
         */
        post: operations["login"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/web/register": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Sign up (browser)
         * @description Like `POST /auth/register`, but the token goes into the `bije_session` cookie (HttpOnly) instead of the body. Every write authenticated by this cookie must then send `X-Bije-Client: web`. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`).
         */
        post: operations["webRegister"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/web/login": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Sign in (browser)
         * @description Like `POST /auth/login`, the token in the `bije_session` cookie. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`).
         */
        post: operations["webLogin"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/setup": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Is this server new?
         * @description Whether the server still waits for its first account, and whether a setup code (`SETUP_CODE`) is set: the site's sign-in screen then offers to create the first account with that code (`POST /auth/register` with it as `invite_code`), or else points to the first invitation written in the server's logs. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`).
         */
        get: operations["getAuthSetup"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/auth/invite/{code}": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * Who invites me?
         * @description Whether an invitation code (the last part of `<server>/invite/<code>`) still signs up, and who made it: « Rejoindre » shows « <inviter_name> t'invite sur ce serveur Bije. », or that the link is no longer valid. Always 200: an unknown, exhausted or expired code answers `valid: false`. While the server has no human account, its setup code is valid, without inviter. Using the code is `POST /auth/register`. Rate-limited per IP address with the sign-in: 10 tries in a row, then one every 6 s (429 `rate_limited`).
         */
        get: operations["getInviteInfo"];
        put?: never;
        post?: never;
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/oauth/authorize": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        /**
         * An agent's consent page
         * @description The page where the user allows the agent with their name and password (HTML, in French). Rate-limited like the sign-in.
         */
        get: operations["oauthAuthorizePage"];
        put?: never;
        /**
         * Allow or deny an agent
         * @description The page's form: the same parameters, plus `display_name`, `password`, `decision` (`allow` or `deny`) and `write=on`. The code (`bije_ac_…`) lives 5 minutes, once.
         */
        post: operations["oauthAuthorizeSubmit"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
    "/oauth/register": {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        get?: never;
        put?: never;
        /**
         * Register a client
         * @description Dynamic registration (RFC 7591). A client never used is forgotten after 30 days. Rate-limited like the sign-in.
         */
        post: operations["oauthRegister"];
        delete?: never;
        options?: never;
        head?: never;
        patch?: never;
        trace?: never;
    };
}
export type webhooks = Record<string, never>;
export interface components {
    schemas: {
        AddMemberReq: {
            /** Format: uuid */
            user_id: string;
        };
        AddOptionReq: {
            text: string;
        };
        /** @description The last failed call, until one works or the settings change. */
        AiFailureDto: {
            kind: components["schemas"]["FailureKind"];
            /**
             * Format: int32
             * @description The provider's HTTP status.
             */
            status: number | null;
            /** Format: date-time */
            at: string;
        };
        /** @description A provider « Mon serveur » offers. */
        AiProviderDto: {
            id: string;
            name: string;
            /** @description Refused without a key; else the key is optional. */
            needs_key: boolean;
            /** @description `base_url` is asked for. */
            needs_url: boolean;
            /** @description `search`: searches the internet; `pages`: only reads the pages whose link is in the conversation. */
            web: string;
            /** @description Runs code in the provider's own sandbox. */
            code: boolean;
            /** @description Suggested models, the default first; any other id is accepted. */
            models: string[];
        };
        /** @description The company the AI's requests go to. */
        AiServiceDto: {
            /**
             * @description What `ai_cloud_provider` of a group must equal: `anthropic`, `openai`, `google`, `mistral`, `openrouter`,
             *     `gateway`, `ollama-cloud`, or `openai-compatible:<host>`.
             */
            id: string;
            /** @description « Anthropic », or the host of an OpenAI-compatible server. */
            name: string;
        };
        /** @description The server's AI, for its administrator. Never the key. */
        AiSettingsDto: {
            /** @description True: chosen here; false: from the server's variables (`AI_PROVIDER`…). */
            saved: boolean;
            /** @description One of `providers`, or `none`. */
            provider: string;
            model: string;
            base_url: string | null;
            has_key: boolean;
            /** @description The saved key cannot be read any more (the server's own key file changed): enter it again. */
            key_lost: boolean;
            web: boolean;
            code: boolean;
            service: components["schemas"]["AiServiceDto"] | null;
            last_failure: components["schemas"]["AiFailureDto"] | null;
            usage: components["schemas"]["AiUsageDto"];
            providers: components["schemas"]["AiProviderDto"][];
        };
        AiSettingsReq: {
            /** @description One of `providers` of `GET /server/ai`, or `none` for no AI. */
            provider: string;
            /** @description The provider's id of the model, 1 to 200 characters; ignored with `none`. */
            model?: string;
            /** @description For `ollama` and `openai-compatible` only: `https://…`, or `http://…` on a private network. */
            base_url?: string | null;
            /** @description Absent: the current key, if neither the provider nor the address changes. `null`: none. */
            api_key?: string | null;
            /** @description @ia may search the internet or read pages. */
            web: boolean;
            /** @description @ia may run code, where the provider has a sandbox. */
            code: boolean;
        };
        /** @description What a try gave. */
        AiTestDto: {
            ok: boolean;
            kind: components["schemas"]["FailureKind"] | null;
            /**
             * Format: int32
             * @description The provider's HTTP status.
             */
            status: number | null;
            /** @description The provider's own words, or what is missing on the server. */
            detail: string | null;
            /** Format: int64 */
            duration_ms: number;
            /** @description The internet and code were accepted: a model may refuse them. */
            web: boolean;
            code: boolean;
        };
        /** @description Calls to an outside service; those of a self-hosted model are not counted. */
        AiUsageDto: {
            /**
             * Format: int64
             * @description Calls since midnight UTC.
             */
            today: number;
            /**
             * Format: int64
             * @description `AI_DAILY_REQUESTS`; `null`: no limit.
             */
            daily_limit: number | null;
            /**
             * Format: int64
             * @description The last 30 days, today included.
             */
            month: number;
            /** Format: int64 */
            month_input_tokens: number;
            /** Format: int64 */
            month_output_tokens: number;
        };
        AskReq: {
            question?: string;
            /**
             * Format: uuid
             * @description Only this conversation (the user must be a member). Absent: all of the user's conversations.
             */
            conversation_id?: string | null;
        };
        AskResp: {
            answer: string;
            /** @description The messages the answer relies on, in the order it cites them; empty when it found nothing. */
            sources: components["schemas"]["MessageDto"][];
            /** @description The searches made, as the AI worded them (or the question's words when it could not). */
            queries: string[];
            model: string;
            /**
             * @description True when some of my conversations were left out: the AI is an outside service, which reads only the groups that
             *     allowed it (`ai_cloud_provider`), never a direct conversation.
             */
            partial: boolean;
        };
        /** @description What the sign-in screen of a fresh server needs to know, and nothing more. */
        AuthSetupResp: {
            /** @description The server has no human account yet: the first one is to be created. */
            needs_first_account: boolean;
            /** @description A setup code (`SETUP_CODE`) is set on the server: while `needs_first_account`, it signs up as an `invite_code`. */
            setup_code: boolean;
        };
        /** @description RFC 8414: OAuth 2.1, authorization code with PKCE `S256`, public clients only. */
        AuthorizationServer: {
            issuer: string;
            authorization_endpoint: string;
            token_endpoint: string;
            registration_endpoint: string;
            scopes_supported: string[];
            response_types_supported: string[];
            response_modes_supported: string[];
            grant_types_supported: string[];
            token_endpoint_auth_methods_supported: string[];
            code_challenge_methods_supported: string[];
            client_id_metadata_document_supported: boolean;
            authorization_response_iss_parameter_supported: boolean;
        };
        AutoSaveOverride: {
            /** Format: uuid */
            conversation_id: string;
            auto_save_photos: boolean;
        };
        Backfill: {
            /** Format: int64 */
            done: number;
            /** Format: int64 */
            total: number;
        };
        /** @description The banner picture: size of the stored image (`GET /media/{id}`). */
        BannerDto: {
            /** Format: uuid */
            id: string;
            /** Format: int32 */
            width: number;
            /** Format: int32 */
            height: number;
        };
        /**
         * @description The card of a Bijou in a `bijou` message (`bijou` of MessageDto, `bijou.changed` events), built by the SQL
         *     function `bijou_card`. Without `visible`, place, end and counts are null.
         */
        BijouCardDto: {
            /** Format: uuid */
            id: string;
            title: string;
            /** Format: date-time */
            starts_at: string;
            /** Format: date-time */
            ends_at: string | null;
            location: string | null;
            banner: components["schemas"]["BannerDto"] | null;
            visibility: components["schemas"]["Visibility"];
            cancelled: boolean;
            counts: components["schemas"]["BijouCounts"] | null;
            going_preview: string[];
            header: components["schemas"]["CardHeader"];
            visible: boolean;
            my_status?: components["schemas"]["Status"] | null;
        };
        BijouCounts: {
            /** Format: int64 */
            going: number;
            /** Format: int64 */
            maybe: number;
            /** Format: int64 */
            invited: number;
        };
        BijouDraft: {
            title: string;
            /** Format: date-time */
            starts_at: string | null;
        };
        BijouDraftReq: {
            text: string;
        };
        /** @description A Bijou as `GET /bijoux/{id}` and `GET /bijoux` show it to someone who sees it. */
        BijouDto: {
            /** Format: uuid */
            id: string;
            /**
             * Format: uuid
             * @description Its discussion (a group conversation).
             */
            conversation_id: string;
            /**
             * Format: uuid
             * @description The conversation it was created from; null once that one is deleted.
             */
            origin_conversation_id: string | null;
            /** Format: uuid */
            owner_id: string;
            /** @description Human admins of the discussion, the owner first. */
            organizer_ids: string[];
            title: string;
            description: string | null;
            location: string | null;
            /** Format: date-time */
            starts_at: string;
            /** Format: date-time */
            ends_at: string | null;
            banner: components["schemas"]["BannerDto"] | null;
            visibility: components["schemas"]["Visibility"];
            guests_can_invite: boolean;
            /** Format: date-time */
            cancelled_at: string | null;
            counts: components["schemas"]["BijouCounts"];
            responses: components["schemas"]["ResponseDto"][];
            my_status: components["schemas"]["Status"] | null;
            /** Format: date-time */
            created_at: string;
            /** Format: date-time */
            updated_at: string;
        };
        BijouPage: {
            bijoux: components["schemas"]["BijouDto"][];
            next: string | null;
        };
        BijouRef: {
            /** Format: uuid */
            bijou_id: string;
        };
        BijouSuggestionDto: {
            /** Format: uuid */
            id: string;
            /** Format: uuid */
            conversation_id: string;
            /** Format: uuid */
            source_message_id: string;
            title: string;
            /** Format: date-time */
            starts_at: string | null;
            location: string | null;
            /** @description Who said yes, the proposer never among them. */
            yes_user_ids: string[];
            /** Format: date-time */
            created_at: string;
        };
        /**
         * Format: binary
         * @description A file's bytes.
         */
        Binary: Blob;
        /**
         * @description « 💎 <name> a créé un Bijou » (made from this conversation) or « Bijou partagé par <name> ».
         * @enum {string}
         */
        CardHeader: "created" | "shared";
        /** @description Frames sent client -> server over the WebSocket. */
        ClientMessage: {
            /** Format: uuid */
            conversation_id: string;
            /** @enum {string} */
            type: "typing";
        } | {
            /** @enum {string} */
            type: "ping";
        };
        /** @description A registered public client (no secret). */
        ClientRegistration: {
            /** @description `bije_cl_` and 32 hex characters. */
            client_id: string;
            /**
             * Format: int64
             * @description Seconds since 1970.
             */
            client_id_issued_at: number;
            client_name: string | null;
            redirect_uris: string[];
            grant_types: string[];
            response_types: string[];
            /** @description Always `none`. */
            token_endpoint_auth_method: string;
        };
        /** @description RFC 7591 registration request. */
        ClientRegistrationRequest: {
            /** @description 1 to 10: `https`, `http` on `localhost` only, or a native app's own scheme (`cursor://…`). */
            redirect_uris: string[];
            client_name?: string | null;
        };
        Command: {
            name: string;
            usage: string;
            description: string;
            kind: components["schemas"]["CommandKind"];
            /** @description Other names accepted like `name` (and parsed to it), never offered in the menu. */
            aliases: string[];
        };
        /** @enum {string} */
        CommandKind: "server" | "app";
        ConversationAutoSaveReq: {
            /** @description `true` or `false` over my account's choice; `null` or absent follows it again. */
            auto_save_photos?: boolean | null;
        };
        ConversationBijoux: {
            bijoux: components["schemas"]["BijouDto"][];
        };
        ConversationDto: {
            /** Format: uuid */
            id: string;
            kind: components["schemas"]["ConversationKind"];
            title: string | null;
            /** Format: uuid */
            avatar_media_id: string | null;
            /**
             * @description The group's emoji, drawn instead of a photo (`PATCH /conversations/:id` `avatar_emoji`); None without one,
             *     always None in a direct conversation. The server never sets both.
             */
            avatar_emoji: string | null;
            /** Format: int64 */
            last_seq: number;
            /** Format: date-time */
            created_at: string;
            /**
             * @description Quick reactions a group admin chose for everyone in the group (`PATCH /conversations/:id`
             *     `quick_reactions`), null for the members' own lists.
             */
            quick_reactions: string[] | null;
            /**
             * Format: uuid
             * @description The group's current king (most reactions received since the group began), None without one.
             */
            king_user_id: string | null;
            /** @description What the group is about, set by an admin; None when empty. */
            description: string | null;
            /** @description Instructions @ia follows in this group, set by an admin; None when empty. */
            ai_instructions: string | null;
            /**
             * Format: uuid
             * @description The group's owner (an admin no one can remove); None in a direct conversation or a group without humans.
             */
            owner_user_id: string | null;
            new_member_role: components["schemas"]["MemberRole"] | null;
            /**
             * @description `private` or `public` (groups only: a direct conversation is always `private`). Anyone can see and
             *     join a public group (`GET /conversations/public`, `POST /conversations/{id}/join`).
             */
            visibility: components["schemas"]["Visibility"];
            /**
             * @description The group's AI memory is on (`PATCH /conversations/{id}` `ai_memory_enabled`, admins); always false in a
             *     direct conversation.
             */
            ai_memory_enabled: boolean;
            /**
             * @description External AI agents (MCP) cannot see this conversation: the group's flag (admins), or in a direct
             *     conversation the refusal of either member (`MemberDto::agents_blocked`).
             */
            agents_blocked: boolean;
            /**
             * @description The outside AI service an admin let read this group (`ai_service.id` of `GET /server/info`). It counts only
             *     while it is the server's current one. `null`: none; always in a direct conversation.
             */
            ai_cloud_provider: string | null;
            /**
             * Format: uuid
             * @description The Bijou this conversation is the discussion of; None for any other conversation.
             */
            bijou_id: string | null;
        };
        /**
         * @description A conversation between two people (or with oneself), or a group.
         * @enum {string}
         */
        ConversationKind: "direct" | "group";
        ConversationPayload: {
            conversation: components["schemas"]["ConversationDto"];
            /** @description After a member was added only, like the three fields below. */
            members?: components["schemas"]["MemberDto"][] | null;
            messages?: components["schemas"]["MessageDto"][] | null;
            reactions?: components["schemas"]["ReactionDto"][] | null;
        };
        ConversationQuickReactions: {
            /** Format: uuid */
            conversation_id: string;
            emojis: string[];
        };
        ConversationRef: {
            /** Format: uuid */
            conversation_id: string;
        };
        ConversationSettings: {
            /** Format: uuid */
            conversation_id: string;
            show_others_styles: boolean;
        };
        /** @description For `PATCH /conversations/{id}/settings`: absent leaves my choice there as it is, `null` drops it. */
        ConversationSettingsReq: {
            show_others_styles?: boolean | null;
        };
        ConversationWithMembers: {
            conversation: components["schemas"]["ConversationDto"];
            members: components["schemas"]["MemberDto"][];
            /** @description Creating a group: the `member_ids` not added because they blocked me (#3). Empty otherwise. */
            skipped_member_ids: string[];
        };
        ConversationsData: {
            conversations: components["schemas"]["ConversationDto"][];
            members: components["schemas"]["MemberDto"][];
            messages: components["schemas"]["MessageDto"][];
            reactions: components["schemas"]["ReactionDto"][];
        };
        CreateBijouReq: {
            client_id: string;
            title?: string;
            description?: string | null;
            location?: string | null;
            /** Format: date-time */
            starts_at?: string | null;
            /** Format: date-time */
            ends_at?: string | null;
            /** Format: uuid */
            banner_media_id?: string | null;
            /** @description `private` (default) or `public`. */
            visibility?: string | null;
            guests_can_invite?: boolean;
            /**
             * Format: uuid
             * @description The conversation the Bijou is created from (its card is posted there).
             */
            origin_conversation_id?: string | null;
            invite_user_ids?: string[];
            /** @description Also invite every human of the origin conversation. */
            invite_origin_members?: boolean;
            /**
             * Format: uuid
             * @description The suggestion this Bijou comes from (« Et si on en faisait un Bijou ? »).
             */
            suggestion_id?: string | null;
        };
        CreateConversationReq: {
            /** @description `direct` or `group`. */
            kind: string;
            title?: string | null;
            member_ids?: string[];
            /** @description Groups: `private` (default) or `public`. A direct conversation is always private. */
            visibility?: string | null;
        };
        CreateInviteReq: {
            /**
             * Format: int32
             * @description Sign-ups it allows, 1 to 20; absent or `null`: 1.
             */
            uses?: number | null;
            /**
             * Format: int32
             * @description Days it lasts, 1 to 30; absent or `null`: 7.
             */
            days?: number | null;
        };
        DeleteMeReq: {
            password: string;
        };
        /** @description A device of mine: an app's or a script's session, or an AI agent. */
        DeviceDto: {
            /** Format: uuid */
            id: string;
            /** @description The name given at sign-in (`device_name`). */
            name: string | null;
            kind: components["schemas"]["DeviceKind"];
            /** @description It gets notifications (APNs, FCM or Web Push). */
            has_push: boolean;
            /** Format: date-time */
            created_at: string;
            /** Format: date-time */
            last_seen_at: string;
            /** @description The device making the request. */
            current: boolean;
        };
        /**
         * @description `app`: Bije on a phone, a Mac or a browser, or a script; `agent`: an AI agent connected over MCP.
         * @enum {string}
         */
        DeviceKind: "app" | "agent";
        DeviceList: {
            /** @description Oldest first. */
            devices: components["schemas"]["DeviceDto"][];
        };
        EditMessageReq: {
            body: string;
        };
        /** @description Always `{}`: reload the resource. */
        Empty: Record<string, never>;
        /** @description The body of every error of the API (the agents' OAuth and MCP routes follow their own standards). */
        ErrorBody: {
            error: components["schemas"]["ErrorDetail"];
        };
        /** @enum {string} */
        ErrorCode: "invalid_invite" | "invalid_credentials" | "not_member" | "not_admin" | "not_author" | "forbidden" | "blocked" | "media_invalid" | "media_too_large" | "ai_unavailable" | "ai_timeout" | "ai_cloud_disabled" | "gifs_unavailable" | "web_push_unavailable" | "sync_reset" | "rate_limited" | "invalid_audio" | "audio_too_long" | "video_too_long" | "not_editable" | "poll_closed" | "bijou_managed" | "bijou_closed" | "gone" | "not_found" | "bad_request" | "internal";
        ErrorDetail: {
            code: components["schemas"]["ErrorCode"];
            /** @description For logs, in English: branch on `code`, never show this. */
            message: string;
        };
        /** @description An event of `/sync`. Apply them in `id` order; ignore a `type` you do not know. */
        Event: {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["MessagePayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "message.new";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["MessagePayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "message.updated";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["ReactionPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "reaction.set";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["ReactionPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "reaction.unset";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["ReadPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "read.updated";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["ConversationPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "conversation.updated";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["MemberAddedPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "member.added";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["MemberRemovedPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "member.removed";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["MemberUpdatedPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "member.updated";
        } | {
            /** Format: int64 */
            id: number;
            /** Format: uuid */
            conversation_id: string;
            payload: components["schemas"]["ConversationRef"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "ai_memory.changed";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null: the event concerns everyone.
             */
            conversation_id: string | null;
            payload: components["schemas"]["UserPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "user.updated";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["Empty"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "quick_reactions.changed";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["Empty"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "settings.changed";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["PollVotedPayload"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "poll.voted";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["BijouRef"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "bijou.changed";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["ConversationRef"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "bijou_suggestion.changed";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["Empty"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "public_groups.changed";
        } | {
            /** Format: int64 */
            id: number;
            /**
             * Format: uuid
             * @description Always null.
             */
            conversation_id: string | null;
            payload: components["schemas"]["Empty"];
            /** Format: date-time */
            created_at: string;
            /** @enum {string} */
            type: "server.updated";
        };
        /**
         * @description Why a call failed. The first ones are the Node process's (`ErrorKind` in `ai/src/protocol.ts`), the last ones ours.
         * @enum {string}
         */
        FailureKind: "quota" | "auth" | "rate_limited" | "overloaded" | "unreachable" | "model" | "too_long" | "refused" | "rejected" | "malformed" | "cancelled" | "timeout" | "no_runtime" | "crashed";
        FeedDto: {
            url: string;
            https_url: string;
            offered: boolean;
        };
        /** @description The file of a `file` message, built by the SQL function `message_file`. */
        FileDto: {
            /** @description The cleaned name the sender gave (`POST /media` purpose=file). */
            name: string;
            /**
             * Format: int64
             * @description Bytes.
             */
            size: number;
            /** @description What the sender declared (`type/subtype`), `application/octet-stream` when unknown. */
            mime: string;
        };
        /**
         * @description Font of a person's bubbles.
         * @enum {string}
         */
        Font: "default" | "rounded" | "serif" | "monospaced";
        /** @description One GIF of `GET /gifs/trending` and `GET /gifs/search`. */
        GifItem: {
            id: string;
            title: string;
            /**
             * Format: int32
             * @description Size of the preview (`GET /gifs/preview/{id}`).
             */
            width: number;
            /** Format: int32 */
            height: number;
        };
        GifPage: {
            items: components["schemas"]["GifItem"][];
            has_next: boolean;
        };
        /** @description The server's state. */
        Health: {
            /** @description `ok`, `degraded` (the AI is down: messaging still works) or `down` (the database is). */
            status: string;
            /** @description `ok` or `down`. */
            db: string;
            /** @description `ok`, `down` or `disabled`. */
            ai: string;
            /** @description Transcription of voice messages: `ok`, `down` or `off`. */
            transcription: string;
            /** @description Build id of the server. */
            version: string;
            /** @description When this process started, RFC 3339. */
            started_at: string;
            /**
             * Format: int64
             * @description Bytes of stored media at the last daily measure; null right after a start.
             */
            media_bytes: number | null;
            /**
             * @description Notifications to the iPhone, Mac and Android apps: `relay` (through the push relay, sealed; devices without a
             *     `push_key` still directly if the server has its own keys), `direct` (only the server's own APNs or FCM keys) or
             *     `off`.
             */
            push: string;
        };
        /** @description The picture of an `image` message (#13), built by the SQL function `message_image`. */
        ImageDto: {
            /** @description `image/jpeg` for a photo, `image/gif` or `image/webp` for an animation kept as sent. */
            mime: string;
            /**
             * Format: int32
             * @description Size of the stored file (`GET /media/{id}`).
             */
            width: number;
            /** Format: int32 */
            height: number;
            /** @description Plays in a loop; false for a photo. */
            animated: boolean;
        };
        /** @description One of my invitations. */
        InviteDto: {
            /** @description 16 hex characters: the `invite_code` of `POST /auth/register`. */
            code: string;
            /** @description `<PUBLIC_URL>/invite/<code>`: the link to send. */
            link: string;
            /**
             * Format: int32
             * @description Sign-ups left.
             */
            uses_left: number;
            /** Format: date-time */
            expires_at: string;
            /** Format: date-time */
            created_at: string;
        };
        /** @description What « Rejoindre » shows before signing up with an invitation link. */
        InviteInfo: {
            /**
             * @description The code still signs up: known, with uses left, not expired (or the server's setup code while it has no
             *     account).
             */
            valid: boolean;
            /**
             * @description The display name of the account that made the invitation; `null` when not valid, for an invitation of the
             *     operator (`server invite`, the first invitation, the setup code) or of a deleted account.
             */
            inviter_name: string | null;
        };
        InviteList: {
            /** @description My active invitations, the most recent first. */
            invites: components["schemas"]["InviteDto"][];
        };
        InviteReq: {
            user_ids?: string[];
        };
        Item: {
            /** Format: uuid */
            id: string;
            text: string;
            /** Format: date-time */
            updated_at: string;
        };
        /** @description A JSON-RPC 2.0 message of the Model Context Protocol (request, notification or answer). */
        JsonRpcMessage: Record<string, never>;
        LanguageDto: {
            code: string;
            /** @description The French name: `anglais`. */
            name: string;
        };
        LeaderboardDto: {
            /**
             * Format: date-time
             * @description Where counting starts: the conversation's creation (no reaction is older).
             */
            since: string;
            entries: components["schemas"]["LeaderboardEntryDto"][];
            /** Format: uuid */
            king_user_id: string | null;
        };
        LeaderboardEntryDto: {
            /** Format: uuid */
            user_id: string;
            /** Format: int64 */
            score: number;
        };
        /** @description A link preview card. Only previews with a title reach the clients; `image_*` are null without an image. */
        LinkPreviewDto: {
            url: string;
            site_name: string | null;
            title: string | null;
            description: string | null;
            /** Format: uuid */
            image_media_id: string | null;
            /**
             * Format: int32
             * @description Size of the stored `full` image.
             */
            image_width: number | null;
            /** Format: int32 */
            image_height: number | null;
        };
        /** @description The process answers. */
        Liveness: {
            /** @description Always `alive`. */
            status: string;
            version: string;
            started_at: string;
        };
        LoginReq: {
            display_name: string;
            password: string;
            device_name?: string | null;
        };
        /** @description Me, as only I see myself: my `UserDto` and what the others never see of me. */
        MeDto: components["schemas"]["UserDto"] & {
            /**
             * @description I am the server's administrator: I choose its name, colour and icon (« Mon serveur », `PATCH /server/info`).
             *     The first account of a server is; `server admin <name> on|off` changes it. A server older than 2026-12-27
             *     omits it (read as false).
             */
            server_admin?: boolean;
        };
        /**
         * @description What an upload is for: `message` (a photo or an animation for an `image` message), `avatar` (profile or group photo, a still image, square 200×200 thumbnail), `banner` (a Bijou's banner), `voice` (AAC in MP4, up to 5 MiB and 5:05), `file` (any file, 1 byte to 25 MB, kept as is), `video` (MP4 or MOV, H.264 or HEVC, up to 100 MB and 5:05, kept as is), `gif` (no file: the server fetches `gif_id`).
         * @enum {string}
         */
        MediaPurpose: "message" | "avatar" | "banner" | "voice" | "file" | "video" | "gif";
        /** @description `multipart/form-data`. */
        MediaUpload: {
            /**
             * Format: binary
             * @description The file (none for `purpose=gif`). Photos: JPEG, PNG, GIF or WebP, never HEIC; the server reads the bytes,
             *     not the part's type.
             */
            file?: Blob | null;
            purpose?: components["schemas"]["MediaPurpose"] | null;
            /** @description `purpose=file`: the name to keep (else the file part's `filename`). */
            file_name?: string | null;
            /** @description `purpose=gif`: an `id` from `GET /gifs/trending` or `GET /gifs/search`. */
            gif_id?: string | null;
            /**
             * Format: binary
             * @description `purpose=video`: the first frame, made by the app (an image, 20 MiB at most), served by `GET /media/{id}/thumb`.
             */
            poster?: Blob | null;
        };
        MemberAddedPayload: {
            /** Format: uuid */
            conversation_id: string;
            member: components["schemas"]["MemberDto"];
            user: components["schemas"]["UserDto"];
        };
        MemberDto: {
            /** Format: uuid */
            conversation_id: string;
            /** Format: uuid */
            user_id: string;
            role: components["schemas"]["MemberRole"];
            /** Format: date-time */
            joined_at: string;
            /** Format: int64 */
            last_read_seq: number;
            /** Format: date-time */
            muted_until: string | null;
            /** @description « Marquer comme non lu »: shown as unread even with nothing to read; cleared by `PUT …/read`. */
            marked_unread: boolean;
            /**
             * @description This member refuses external AI agents in this direct conversation (`PATCH /conversations/{id}`
             *     `agents_blocked`); always false in a group, whose flag is on the conversation.
             */
            agents_blocked: boolean;
            /** @description The member's nickname in this group (`PUT /conversations/{id}/nickname`, #261); null in a direct conversation. */
            nickname: string | null;
            /** @description The member's title in this group, shown beside the name; null in a direct conversation. */
            title: string | null;
        };
        MemberRemovedPayload: {
            /** Format: uuid */
            conversation_id: string;
            /** Format: uuid */
            user_id: string;
        };
        /**
         * @description A member's role in a group (always `member` for an AI).
         * @enum {string}
         */
        MemberRole: "admin" | "member";
        MemberUpdatedPayload: {
            /** Format: uuid */
            conversation_id: string;
            member: components["schemas"]["MemberDto"];
        };
        MemoryResp: {
            enabled: boolean;
            /** Format: date-time */
            updated_at: string | null;
            backfill: components["schemas"]["Backfill"] | null;
            people: components["schemas"]["PersonItems"][];
            topics: components["schemas"]["Item"][];
            dynamics: components["schemas"]["Item"][];
        };
        MessageDto: {
            /** Format: uuid */
            id: string;
            /** Format: uuid */
            conversation_id: string;
            /** Format: int64 */
            seq: number;
            /** Format: uuid */
            author_id: string;
            kind: components["schemas"]["MessageKind"];
            body: string;
            /** Format: uuid */
            media_id: string | null;
            /** Format: uuid */
            reply_to_id: string | null;
            client_id: string | null;
            /** Format: date-time */
            created_at: string;
            /** Format: date-time */
            edited_at: string | null;
            /** Format: date-time */
            deleted_at: string | null;
            voice: components["schemas"]["VoiceDto"] | null;
            link_preview: components["schemas"]["LinkPreviewDto"] | null;
            file: components["schemas"]["FileDto"] | null;
            image: components["schemas"]["ImageDto"] | null;
            video: components["schemas"]["VideoDto"] | null;
            /** @description Sent by the author's AI agent (MCP): the apps show « via l'IA de <author> » under the bubble. */
            via_agent: boolean;
            poll: components["schemas"]["PollDto"] | null;
            bijou: components["schemas"]["BijouCardDto"] | null;
            /**
             * Format: date-time
             * @description When the message's pending `/remind` brings it back (#267); null without one, once posted, or deleted.
             */
            remind_at: string | null;
            translation: components["schemas"]["TranslationDto"] | null;
        };
        /**
         * @description `system`: a line written by the server (« X a rejoint la conversation »), without reply nor reactions.
         * @enum {string}
         */
        MessageKind: "text" | "image" | "system" | "voice" | "file" | "poll" | "bijou" | "video";
        MessagePayload: {
            message: components["schemas"]["MessageDto"];
        };
        MessageStyleReq: {
            bubble_color: string;
            text_color: string;
            font: string;
        };
        /** @description A page of older messages. */
        MessagesPage: {
            /** @description In `seq` order, deleted ones included. */
            messages: components["schemas"]["MessageDto"][];
            /** @description The reactions to these messages, oldest first. */
            reactions: components["schemas"]["ReactionDto"][];
        };
        MuteReq: {
            /**
             * Format: date-time
             * @description `null` or absent: unmute.
             */
            muted_until?: string | null;
        };
        MyStatsDto: {
            period: components["schemas"]["StatsPeriod"];
            /** Format: int64 */
            received: number;
            /** Format: int64 */
            given: number;
            /** Format: int64 */
            received_previous?: number;
            /** Format: int64 */
            given_previous?: number;
            fans: components["schemas"]["PersonCount"][];
            favorites: components["schemas"]["PersonCount"][];
            top_received_emoji: string | null;
            top_given_emoji: string | null;
            star_message: components["schemas"]["StarMessage"] | null;
            crowns: string[];
        };
        /** @description The `poll` object of `POST …/messages` with `kind: "poll"`. */
        NewPollReq: {
            question: string;
            options: string[];
            multiple?: boolean;
            anonymous?: boolean;
            allow_add?: boolean;
            /** Format: date-time */
            closes_at?: string | null;
        };
        NicknameReq: {
            /** @description Both fields are the full state: null, absent or blank removes. */
            nickname?: string | null;
            title?: string | null;
        };
        /** @description An OAuth error (RFC 6749, RFC 7591). */
        OAuthError: {
            error: string;
            error_description: string;
        };
        PersonCount: {
            /** Format: uuid */
            user_id: string;
            /** Format: int64 */
            count: number;
        };
        PersonItems: {
            /** Format: uuid */
            user_id: string;
            items: components["schemas"]["Item"][];
        };
        /** @description MessageDto.poll (built by the SQL function `message_poll`). */
        PollDto: {
            question: string;
            multiple: boolean;
            anonymous: boolean;
            allow_add: boolean;
            /** Format: date-time */
            closes_at: string | null;
            /** Format: date-time */
            closed_at: string | null;
            /** Format: int64 */
            voter_count: number;
            options: components["schemas"]["PollOptionDto"][];
            /** @description The reader's own answers, in answers made for them only; absent from shared events. */
            my_votes?: string[];
        };
        PollOptionDto: {
            /** Format: uuid */
            id: string;
            text: string;
            /** Format: int64 */
            votes: number;
            /** @description Null in an anonymous poll. */
            voters: string[] | null;
            /** Format: uuid */
            added_by: string | null;
        };
        PollVotedPayload: {
            /** Format: uuid */
            message_id: string;
            option_ids: string[];
        };
        PrivateTranslationDto: {
            /** Format: uuid */
            message_id: string;
            to: string;
            /** @description The detected language (ISO 639-1); null when not in the list. */
            from: string | null;
            /** @description `🌐 Traduit du français`. */
            label: string;
            text: string;
        };
        PrivateTranslationReq: {
            /** @description A code or a name of the list; absent: `locale`, then French. */
            lang?: string | null;
            locale?: string | null;
        };
        /** @description RFC 9728: where an MCP client learns how to get a token for `/mcp`. */
        ProtectedResource: {
            resource: string;
            authorization_servers: string[];
            scopes_supported: string[];
            bearer_methods_supported: string[];
            resource_name: string;
        };
        /**
         * @description A public group as `GET /conversations/public` lists it, for someone who may not be a member yet:
         *     no messages, no member list.
         */
        PublicConversationDto: {
            /** Format: uuid */
            id: string;
            title: string | null;
            /** Format: uuid */
            avatar_media_id: string | null;
            avatar_emoji: string | null;
            description: string | null;
            /**
             * Format: int64
             * @description Human members (the AI personas are not counted).
             */
            member_count: number;
            is_member: boolean;
            /**
             * @description Not a member, and the group became public after my last visit to the list (`PUT /conversations/public/seen`),
             *     or I never came.
             */
            is_new: boolean;
            /**
             * Format: date-time
             * @description The last message that is neither a `system` line nor deleted; None without one.
             */
            last_message_at: string | null;
            /**
             * Format: int64
             * @description Over the last 8 weeks, brought to 30 days (`public_groups::messages_per_month`).
             */
            messages_per_month: number;
            /** @description Messages of each of the last 8 weeks, oldest first; the last week ends now. */
            activity: number[];
        };
        PublicConversations: {
            conversations: components["schemas"]["PublicConversationDto"][];
            /**
             * Format: date-time
             * @description The time the list was read at: `is_new` and `activity` are as of then. The app sends it back to
             *     `PUT /conversations/public/seen`, so a group that became public after this list stays new.
             */
            listed_at: string;
        };
        /**
         * @description Exactly one of the three: an iPhone or a Mac sends `apns_token`, Android `fcm_token` (#74), the web
         *     its push subscription `web_push` (#70).
         */
        PushTokenReq: {
            apns_token?: string | null;
            fcm_token?: string | null;
            web_push?: unknown;
            /**
             * @description `true`: the app computes its icon badge itself (the sum over all its accounts, multi-server), so its APNs
             *     notifications carry no `badge`. Absent or `false`: the server sets the badge, as for older apps. Stored with
             *     the token, at each call.
             */
            computes_badge?: boolean | null;
            /**
             * @description The device's X25519 public key for the push relay (#13): 32 bytes, base64. Sent with `key_id`, alongside
             *     `apns_token` or `fcm_token`: the notifications then go through the relay, sealed for this key
             *     (libsodium `crypto_box_seal`). Absent: sent in clear, directly, if the server has its own APNs and FCM keys.
             *     Stored with the token, at each call.
             */
            push_key?: string | null;
            /**
             * @description The key's short name, chosen by the app (1 to 32 characters among `A-Z a-z 0-9 - _`): every relayed
             *     notification carries it, in clear, for the app to find the account's key.
             */
            key_id?: string | null;
            /**
             * @description `true`: `apns_token` is from Apple's sandbox (a development build of the app). Absent or `false`: production
             *     (TestFlight, App Store).
             */
            apns_sandbox?: boolean | null;
        };
        QuickReactionsReq: {
            /** @description `null` or absent: drop this list, the next level applies again. */
            emojis?: string[] | null;
        };
        QuickReactionsResp: {
            /** @description My general list, `null` when I have none. */
            global: string[] | null;
            /** @description My own list for each conversation I am in and have customised. */
            conversations: components["schemas"]["ConversationQuickReactions"][];
        };
        ReactionDto: {
            /** Format: uuid */
            message_id: string;
            /** Format: uuid */
            user_id: string;
            emoji: string;
            /** Format: date-time */
            created_at: string;
        };
        ReactionPayload: {
            /** Format: uuid */
            conversation_id: string;
            /** Format: uuid */
            message_id: string;
            /** Format: uuid */
            user_id: string;
            emoji: string;
        };
        ReadPayload: {
            /** Format: uuid */
            conversation_id: string;
            /** Format: uuid */
            user_id: string;
            /** Format: int64 */
            seq: number;
        };
        ReadReq: {
            /** Format: int64 */
            seq: number;
        };
        ReadResp: {
            /** Format: int64 */
            seq: number;
        };
        RegisterReq: {
            invite_code: string;
            display_name: string;
            password: string;
            device_name?: string | null;
            /**
             * @description `true`: the person ticked « J'accepte les conditions d'utilisation » (#3). Optional so that older apps still
             *     sign up: without it the account is asked once, through `terms_accepted` in the settings.
             */
            accepted_terms?: boolean | null;
        };
        /** @description A pending (or just fired) reminder, as its author sees it (`GET /me/reminders`, `POST …/reminders`). */
        ReminderDto: {
            /** Format: uuid */
            id: string;
            /** Format: uuid */
            conversation_id: string;
            kind: components["schemas"]["ReminderKind"];
            /** @description The text to remind; for `quoted`, the message's. */
            text: string;
            /** Format: date-time */
            due_at: string;
            /** Format: uuid */
            reply_to_id: string | null;
            /**
             * Format: uuid
             * @description `quoted` only.
             */
            message_id: string | null;
            /** Format: date-time */
            created_at: string;
        };
        /**
         * @description `shared`: `/rappel`, posted in the conversation; `personal`: `/rappelperso`, posted in the author's own conversation; `quoted`: `/rappelatous`, the message comes back.
         * @enum {string}
         */
        ReminderKind: "shared" | "personal" | "quoted";
        ReportReq: {
            /** @description Why, in the reporter's words: up to 500 characters; absent, `null` or blank for none. */
            reason?: string | null;
        };
        /** @description One answer to a Bijou, in the order people were added. */
        ResponseDto: {
            /** Format: uuid */
            user_id: string;
            status: components["schemas"]["Status"];
            /** Format: uuid */
            invited_by: string | null;
        };
        ResponseReq: {
            /** @description `going`, `maybe` or `declined`. */
            status: string;
        };
        ScheduleReq: {
            client_id: string;
            /** @description The composer's text, as typed: `/rappel lundi Appeler le plombier`. */
            text: string;
            /** Format: uuid */
            reply_to_id?: string | null;
        };
        SearchPage: {
            /** @description Newest first, from the whole history (also before the user joined, like the history). */
            messages: components["schemas"]["MessageDto"][];
            /**
             * Format: uuid
             * @description The `before` of the next page; null: nothing older.
             */
            next_before: string | null;
        };
        /** @description `PUT /conversations/public/seen`, optional body. */
        SeenRequest: {
            /**
             * Format: date-time
             * @description The `listed_at` of the list I looked at. Absent: now.
             */
            listed_at?: string | null;
        };
        SendMessageReq: {
            /** @description Idempotency key, 1 to 64 characters, unique for the author: a UUID per message, reused to retry. */
            client_id: string;
            /** @description `text`, `image`, `voice`, `file` or `poll`. */
            kind: string;
            body?: string | null;
            /** Format: uuid */
            media_id?: string | null;
            /** Format: uuid */
            reply_to_id?: string | null;
            poll?: components["schemas"]["NewPollReq"] | null;
            /** @description The app's language (`fr`, `en-US`): the target of `/traduire` in reply without a language. */
            locale?: string | null;
        };
        /** @description What the apps show of a server: `GET /server/info`. */
        ServerInfo: {
            /** @description « Asso du quartier »: 1 to 60 characters. */
            name: string;
            /** @description « Asso »: 1 to 12 characters, in the filters and the notifications. */
            short_name: string;
            /**
             * @description One of the palette's 8 colours (`#2450ff`, `#0f9f6e`, `#e8710a`, `#7c3aed`, `#db2777`, `#0891b2`, `#ca8a04`,
             *     `#475569`); `null`: none, the apps pick one from the server's address.
             */
            color: string | null;
            /**
             * @description The icon (`GET /server/icon`, with a version that changes with the image); `null`: none, the apps show the
             *     short name's first letter on the colour.
             */
            icon_url: string | null;
            ai_service: components["schemas"]["AiServiceDto"] | null;
            /**
             * Format: date-time
             * @description Last change of the appearance.
             */
            updated_at: string;
        };
        /** @description Frames sent server -> client over the WebSocket. Never carries persistent data. */
        ServerMessage: {
            /** @enum {string} */
            type: "poke";
        } | {
            /** @enum {string} */
            type: "pong";
        } | {
            /** Format: uuid */
            conversation_id: string;
            /** Format: uuid */
            user_id: string;
            /** @enum {string} */
            type: "typing";
        } | {
            /** Format: uuid */
            user_id: string;
            online: boolean;
            /** @enum {string} */
            type: "presence";
        };
        SessionResp: {
            token: string;
            user: components["schemas"]["MeDto"];
            /** Format: uuid */
            device_id: string;
        };
        SetRoleReq: {
            /** @description `admin` or `member`. */
            role: string;
        };
        SetServerIconReq: {
            /**
             * Format: uuid
             * @description A still image I uploaded with `POST /media`, `purpose=avatar` (PNG, JPEG or WebP; square, 512 px is enough).
             */
            media_id: string;
        };
        /** @description My settings, the same on every device of my account. Private: never part of `USER_COLUMNS`. */
        SettingsDto: {
            /**
             * @description « Afficher les styles des autres » (#32), my general choice: other people's bubbles keep their
             *     style. Off by default since 2026-10-20.
             */
            show_others_styles: boolean;
            /**
             * @description Always false: conversation folders are gone (#155). Kept because older iPhone and Mac builds
             *     require the field; a request that sends it is accepted and the value ignored.
             */
            conversations_by_folder: boolean;
            /**
             * @description My own choice for some conversations, which wins over the general one there. Only conversations
             *     I am still in.
             */
            conversations: components["schemas"]["ConversationSettings"][];
            /** @description « Enregistrer les photos reçues », off by default: my phones save the photos others send me. */
            auto_save_photos: boolean;
            /** @description My choice for some conversations, over `auto_save_photos` (`PUT /conversations/{id}/auto-save-photos`). */
            auto_save_photos_overrides: components["schemas"]["AutoSaveOverride"][];
            /**
             * @description « Enregistrer aussi les vidéos (en Wi-Fi) », off by default: with the photos' rule saying yes, my phones also
             *     save the videos others send me, on an unmetered network only (#358).
             */
            auto_save_videos: boolean;
            /**
             * @description The account accepted the terms of use (at sign-up, or later with `PUT /users/me/terms`). False: the apps show
             *     the terms and their « J'accepte » before anything else (#3).
             */
            terms_accepted: boolean;
            /** @description The people I blocked (`PUT /users/{id}/block`), oldest first. Private: never shown to them. */
            blocked_user_ids: string[];
        };
        /** @description Every field is optional: absent or `null` leaves the setting as it is. */
        SettingsReq: {
            show_others_styles?: boolean | null;
            auto_save_photos?: boolean | null;
            auto_save_videos?: boolean | null;
        };
        ShareReq: {
            /** Format: uuid */
            conversation_id: string;
            client_id: string;
            /** @description Also invite the humans of the conversation who have no answer yet (private Bijou only). */
            invite_members?: boolean;
        };
        SharedPage: {
            /** @description Newest first; deleted messages are left out. */
            messages: components["schemas"]["MessageDto"][];
            /**
             * Format: int64
             * @description The `before` of the next page; null: nothing older. A page of « Liens » may hold fewer than `limit`
             *     messages and still have one (the search stops after `LINK_SCAN_MAX_BATCHES` batches).
             */
            next_before: number | null;
        };
        Snapshot: components["schemas"]["ConversationsData"] & {
            users: components["schemas"]["UserDto"][];
        };
        StarMessage: {
            /** Format: uuid */
            message_id: string;
            /** Format: uuid */
            conversation_id: string;
            /** Format: int64 */
            count: number;
            body: string;
            kind: components["schemas"]["MessageKind"];
        };
        /**
         * @description The period of the numbers: `week` (7 rolling days), `month` (the calendar month, Paris time) or `all`.
         * @enum {string}
         */
        StatsPeriod: "week" | "month" | "all";
        /**
         * @description What a person answered to an invitation.
         * @enum {string}
         */
        Status: "invited" | "going" | "maybe" | "declined";
        SuggestionList: {
            suggestions: components["schemas"]["BijouSuggestionDto"][];
        };
        SummaryResp: {
            summary: string;
            /** Format: int64 */
            from_seq: number;
            /** Format: int64 */
            to_seq: number;
            model: string;
            /** Format: int64 */
            unread_count: number;
        };
        SyncResponse: {
            /** @description With `since > 0`: 500 at most, in order. */
            events: components["schemas"]["Event"][];
            snapshot: components["schemas"]["Snapshot"] | null;
            /** Format: int64 */
            cursor: number;
            has_more: boolean;
        };
        /** @description `application/x-www-form-urlencoded`. */
        TokenForm: {
            /** @description `authorization_code` or `refresh_token`. */
            grant_type: string;
            /** @description Or HTTP Basic (any secret is ignored). */
            client_id?: string | null;
            /** @description `authorization_code`: the code (`bije_ac_…`), the same `redirect_uri` as the authorization, and the PKCE verifier. */
            code?: string | null;
            redirect_uri?: string | null;
            code_verifier?: string | null;
            /** @description `refresh_token`: the refresh token; it stops working once used. */
            refresh_token?: string | null;
            /** @description `refresh_token`: may narrow the scopes, never widen them. */
            scope?: string | null;
        };
        /** @description An agent's tokens. */
        TokenResponse: {
            /** @description `bije_at_` and 64 hex characters, for `POST /mcp` only, valid for an hour. */
            access_token: string;
            /** @description Always `Bearer`. */
            token_type: string;
            /** Format: int64 */
            expires_in: number;
            /** @description `bije_rt_` and 64 hex characters, valid 90 days after its last use. */
            refresh_token: string;
            /** @description `bije.read` or `bije.read bije.write`. */
            scope: string;
        };
        TransferOwnerReq: {
            /** Format: uuid */
            user_id: string;
        };
        /** @description `messages.translation`, shown under the bubble. */
        TranslationDto: {
            kind: components["schemas"]["TranslationKind"];
            /** @description The detected language (ISO 639-1); null when the model named none of the list. */
            from: string | null;
            to: string;
            /** @description `🌐 Traduit du français`, `🌐 Traduction du message de Ana, de l'espagnol`. */
            label: string;
            /** @description The author's text, for `own`; null for `quoted` (the original is quoted just above). */
            original: string | null;
        };
        /**
         * @description `own`: the author translated their own message; `quoted`: a translation of the quoted message.
         * @enum {string}
         */
        TranslationKind: "own" | "quoted";
        UpdateBijouReq: {
            title?: string | null;
            description?: string | null;
            location?: string | null;
            /** Format: date-time */
            starts_at?: string | null;
            /** Format: date-time */
            ends_at?: string | null;
            /** Format: uuid */
            banner_media_id?: string | null;
            /** @description `private` or `public`. */
            visibility?: string | null;
            guests_can_invite?: boolean | null;
        };
        UpdateConversationReq: {
            title?: string | null;
            /** Format: uuid */
            avatar_media_id?: string | null;
            /** @description An emoji drawn instead of a photo; it removes the photo, a photo removes it. `null` removes it. */
            avatar_emoji?: string | null;
            /** @description Quick reactions for everyone in the group; `null` goes back to each member's own lists. */
            quick_reactions?: string[] | null;
            /** @description `null` or blank clears. */
            description?: string | null;
            /** @description Instructions @ia follows in this group; `null` or blank clears. */
            ai_instructions?: string | null;
            /** @description `private` or `public`; `null` is treated as absent. */
            visibility?: string | null;
            /** @description Role of the humans added from now on: `admin` or `member`. `null` is treated as absent. */
            new_member_role?: string | null;
            /** @description The group's AI memory; `null` is treated as absent. Off forgets everything. */
            ai_memory_enabled?: boolean | null;
            /** @description With `ai_memory_enabled: true` (switching on): read the last 2,000 messages first. Ignored otherwise. */
            ai_memory_backfill?: boolean | null;
            /**
             * @description Hide the conversation from external AI agents (MCP); `null` is treated as absent. Group: admins, the
             *     group's flag. Direct conversation: either member, their own refusal (the only field allowed there).
             */
            agents_blocked?: boolean | null;
            /**
             * @description Lets the server's outside AI service read this group: its id, exactly the `ai_service.id` of `GET /server/info`
             *     the admin was shown. `null`: no longer.
             */
            ai_cloud_provider?: string | null;
        };
        UpdateMeReq: {
            display_name?: string | null;
            /**
             * Format: uuid
             * @description Absent: unchanged. `null`: remove the avatar. A uuid: set it.
             */
            avatar_media_id?: string | null;
            message_style?: components["schemas"]["MessageStyleReq"] | null;
        };
        /** @description Every field is optional: absent leaves it as it is. */
        UpdateServerInfoReq: {
            /** @description 1 to 60 characters (trimmed), or `null` for the default (`SERVER_NAME`, else `OPERATOR_NAME`, else the host). */
            name?: string | null;
            /** @description 1 to 12 characters (trimmed), or `null` for the default (`SERVER_SHORT_NAME`, else the name's first word). */
            short_name?: string | null;
            /** @description One of the palette's 8 colours, or `null` for none (the server's `SERVER_COLOR`, if set). */
            color?: string | null;
        };
        UploadResp: {
            /** Format: uuid */
            id: string;
            /** Format: int32 */
            width: number;
            /** Format: int32 */
            height: number;
            /** Format: int64 */
            size: number;
            mime: string;
            /**
             * Format: int64
             * @description Voice recordings and videos only, null for images and files.
             */
            duration_ms: number | null;
            /** @description Files only (`purpose=file`): the cleaned name, null otherwise. */
            file_name: string | null;
        };
        UserDto: {
            /** Format: uuid */
            id: string;
            display_name: string;
            /** Format: uuid */
            avatar_media_id: string | null;
            kind: components["schemas"]["UserKind"];
            /** @description Message style (`PATCH /users/me` `message_style`): all three set, or all three null. */
            bubble_color: string | null;
            text_color: string | null;
            font: components["schemas"]["Font"] | null;
            /**
             * @description The account was deleted (`DELETE /users/me`): kept for the authors of past messages, under
             *     the name « Compte supprimé », never offered in a picker.
             */
            deleted: boolean;
        };
        /**
         * @description `human`: a person; `bot`: an AI persona (`ia`, `venAIr`…); `system`: `bije_app`, the account that signs the server's own messages. Recognise an AI by `kind`, never by its id.
         * @enum {string}
         */
        UserKind: "human" | "bot" | "system";
        UserList: {
            /** @description Everyone, the AIs and `bije_app` included, by name regardless of case. */
            users: components["schemas"]["UserDto"][];
        };
        UserPayload: {
            user: components["schemas"]["UserDto"];
        };
        /** @description The video of a `video` message, built by the SQL function `message_video`. */
        VideoDto: {
            /** Format: int64 */
            duration_ms: number;
            /**
             * Format: int32
             * @description Display size (rotation applied), 0 when unknown.
             */
            width: number;
            /** Format: int32 */
            height: number;
            /**
             * Format: int64
             * @description Bytes of the stored file (`GET /media/{id}`).
             */
            size: number;
            /** @description Always `video/mp4`. */
            mime: string;
            /** @description The app sent a poster, served by `GET /media/{id}/thumb`. */
            poster: boolean;
        };
        /**
         * @description `public`: anyone can find and join it. A direct conversation is always `private`.
         * @enum {string}
         */
        Visibility: "private" | "public";
        /** @description The voice part of a `voice` message (#14), built by the SQL function `message_voice`. */
        VoiceDto: {
            /** Format: int64 */
            duration_ms: number;
            status: components["schemas"]["VoiceStatus"];
            /** @description Empty when no speech was detected; null until `done`. */
            transcript: string | null;
            /** @description Only for recordings over a minute, when the AI made one. */
            summary: string | null;
            /** @description The file was deleted (`VOICE_AUDIO_RETENTION_DAYS`): `GET /media/{id}` answers 410. */
            audio_expired: boolean;
        };
        /**
         * @description Transcription of a voice message: under way, done, or given up.
         * @enum {string}
         */
        VoiceStatus: "pending" | "done" | "failed";
        VoteReq: {
            option_ids: string[];
        };
        WebPushKey: {
            /** @description The server's VAPID public key (uncompressed P-256, base64url): `pushManager.subscribe`'s `applicationServerKey`. */
            public_key: string;
        };
        /** @description The web's answer to a sign-in: the token travels in the cookie, never in the body. */
        WebSessionResp: {
            user: components["schemas"]["MeDto"];
            /** Format: uuid */
            device_id: string;
        };
    };
    responses: never;
    parameters: never;
    requestBodies: never;
    headers: never;
    pathItems: never;
}
export type $defs = Record<string, never>;
export interface operations {
    getHealth: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The server runs. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["Health"];
                };
            };
            /** @description The database is down (`status: down`). */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["Health"];
                };
            };
        };
    };
    getLiveness: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Alive. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["Liveness"];
                };
            };
        };
    };
    getOpenApi: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The OpenAPI document. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": Record<string, never>;
                };
            };
        };
    };
    getApiDocs: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
        };
    };
    logout: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Signed out. */
            204: {
                headers: {
                    /** @description `bije_session=; …; Max-Age=0`: clears the browser's cookie (apps ignore it). */
                    "Set-Cookie"?: string;
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getWebSession: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A valid session. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["WebSessionResp"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setPushToken: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["PushTokenReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: none or several fields, an empty value, an invalid Web Push subscription or an unknown push service, a `push_key` without `key_id` (or the reverse), not 32 bytes of base64, or with `web_push`, an invalid `key_id`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    deletePushToken: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getWebPushKey: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The key. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["WebPushKey"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `web_push_unavailable`: the server has no key. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listDevices: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description My devices. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["DeviceList"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    revokeDevice: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the device. */
                device_id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: not one of my devices. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listUsers: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The list. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["UserList"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listInvites: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The list. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["InviteList"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    createInvite: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["CreateInviteReq"];
            };
        };
        responses: {
            /** @description Created. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["InviteDto"];
                };
            };
            /** @description `bad_request`: `uses` or `days` out of bounds, or 20 active invitations already. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    revokeInvite: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description The invitation's code. */
                code: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Withdrawn. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: no invitation of mine with this code. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listCommands: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The list. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["Command"][];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    draftBijou: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["BijouDraftReq"];
            };
        };
        responses: {
            /** @description The draft. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDraft"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    scheduleReminder: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ScheduleReq"];
            };
        };
        responses: {
            /** @description This `client_id` was used already. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ReminderDto"];
                };
            };
            /** @description Scheduled. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ReminderDto"];
                };
            };
            /** @description `bad_request`: not a reminder command, no moment or text, too many reminders, an invalid quote. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation); `blocked`: a `/rappel` in a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listMyReminders: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The list. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ReminderDto"][];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    cancelReminder: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the reminder. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getMe: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description My profile. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MeDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    deleteMe: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["DeleteMeReq"];
            };
        };
        responses: {
            /** @description Account deleted. */
            204: {
                headers: {
                    /** @description `bije_session=; …; Max-Age=0`: clears the browser's cookie (apps ignore it). */
                    "Set-Cookie"?: string;
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: wrong password, nothing is deleted. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    updateMe: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["UpdateMeReq"];
            };
        };
        responses: {
            /** @description My profile. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MeDto"];
                };
            };
            /** @description `bad_request`: name refused or taken, a media that is not a still image I uploaded, an invalid style or a contrast under 4.5. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    acceptTerms: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Accepted. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    blockUser: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the person. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Blocked. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: myself, an account that is not a person's, a deleted account. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown user. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    unblockUser: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the person. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Unblocked. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: myself, or an account that is not a person's. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown user. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getMyStats: {
        parameters: {
            query?: {
                /** @description `week` (the default: 7 rolling days), `month` (the calendar month, Paris time) or `all`. */
                period?: string;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description My stats. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MyStatsDto"];
                };
            };
            /** @description `bad_request`: unknown period. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    uploadMedia: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "multipart/form-data": components["schemas"]["MediaUpload"];
            };
        };
        responses: {
            /** @description Stored. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["UploadResp"];
                };
            };
            /** @description `media_invalid`: a refused or unreadable image; `invalid_audio`; `audio_too_long`; `video_too_long`; `bad_request`: unknown `purpose`, missing file. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown `gif_id`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `media_too_large`. */
            413: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`: too many GIFs. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `gifs_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getMedia: {
        parameters: {
            query?: never;
            header?: {
                /** @description One range: `bytes=a-b`, `bytes=a-` or `bytes=-n`. */
                Range?: string | null;
            };
            path: {
                /** @description Id of the media. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The file, with its type. `Cache-Control: private, max-age=31536000, immutable`: an id never changes content. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "*/*": components["schemas"]["Binary"];
                };
            };
            /** @description Part of the file (`Range`), with `Content-Range`. */
            206: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "*/*": components["schemas"]["Binary"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: a media I may not see. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `gone`: an expired voice recording. */
            410: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description A range past the end: `Content-Range: bytes *\/<size>`, no body. */
            416: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
        };
    };
    getMediaThumb: {
        parameters: {
            query?: never;
            header?: {
                /** @description One range: `bytes=a-b`, `bytes=a-` or `bytes=-n`. */
                Range?: string | null;
            };
            path: {
                /** @description Id of the media. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The file, with its type. `Cache-Control: private, max-age=31536000, immutable`: an id never changes content. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "*/*": components["schemas"]["Binary"];
                };
            };
            /** @description Part of the file (`Range`), with `Content-Range`. */
            206: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "*/*": components["schemas"]["Binary"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: a media I may not see. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `gone`: an expired voice recording. */
            410: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description A range past the end: `Content-Range: bytes *\/<size>`, no body. */
            416: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
        };
    };
    trendingGifs: {
        parameters: {
            query?: {
                /** @description The search, 1 to 100 characters (`GET /gifs/search` only, where it is required). */
                q?: string;
                /** @description A page of 24, 1 to 20 (1 by default). */
                page?: number;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["GifPage"];
                };
            };
            /** @description `bad_request`: `page` out of range. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `gifs_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    searchGifs: {
        parameters: {
            query?: {
                /** @description The search, 1 to 100 characters (`GET /gifs/search` only, where it is required). */
                q?: string;
                /** @description A page of 24, 1 to 20 (1 by default). */
                page?: number;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A page (`{"items":[],"has_next":false}`: nothing found). */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["GifPage"];
                };
            };
            /** @description `bad_request`: `q` or `page` out of range. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `gifs_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    searchMessages: {
        parameters: {
            query?: {
                /** @description 2 to 100 characters; the first 10 words count. */
                q?: string;
                /** @description Only this conversation (the user must be a member). Absent: all of the user's conversations. */
                conversation_id?: string;
                /**
                 * @description With `conversation_id`: also the discussions of the Bijoux created from it that the user is a member of.
                 *     Their messages keep their own `conversation_id`. Ignored without `conversation_id`.
                 */
                include_bijoux?: boolean;
                /** @description The id of the last message of the previous page (its `next_before`). Absent: from the newest. */
                before?: string;
                /** @description 1 to 50, 30 by default. */
                limit?: number;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SearchPage"];
                };
            };
            /** @description `bad_request`: `q` too short or too long, unknown `before`, `limit` out of range. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: `conversation_id`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    askAi: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["AskReq"];
            };
        };
        responses: {
            /** @description The answer. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AskResp"];
                };
            };
            /** @description `bad_request`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `ai_cloud_disabled`: `conversation_id` is a direct conversation or a group that has not allowed the outside AI service. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_timeout`: too slow, busy, or replaced by a newer question. */
            504: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    previewGif: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description The `id` of a GIF from a recent page. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The preview. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "image/webp": components["schemas"]["Binary"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: search again. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `gifs_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    sync: {
        parameters: {
            query: {
                /** @description `0` for the whole state, else the last `cursor`. */
                since: number;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The state, or the changes. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SyncResponse"];
                };
            };
            /** @description `bad_request`: `since` missing or negative. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `sync_reset`: start again from `since=0`. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    websocket: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Connection open. Server frames: `ServerMessage`; client frames: `ClientMessage`. */
            101: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ServerMessage"][];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: a web session from another origin. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    createConversation: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["CreateConversationReq"];
            };
        };
        responses: {
            /** @description The direct conversation already existed. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ConversationWithMembers"];
                };
            };
            /** @description Created. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ConversationWithMembers"];
                };
            };
            /** @description `bad_request`: unknown `kind`, missing or too long title, unknown or deleted user, an AI in a direct conversation, a public direct conversation. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listPublicGroups: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The list. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["PublicConversations"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    markPublicGroupsSeen: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: {
            content: {
                "application/json": components["schemas"]["SeenRequest"] | null;
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    updateConversation: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["UpdateConversationReq"];
            };
        };
        responses: {
            /** @description The group. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ConversationDto"];
                };
            };
            /** @description `bad_request`: a refused value (also an `ai_cloud_provider` other than the server's current service), a direct conversation; `bijou_managed`: the name, description, photo, visibility or role of a Bijou's discussion. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `not_admin`; `forbidden`: an admin who is not the owner changes the visibility. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    joinPublicGroup: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The group and its members. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ConversationWithMembers"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: a private group, a direct or unknown conversation. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    addMember: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["AddMemberReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: a direct conversation, an unknown or deleted user. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `not_admin`; `forbidden`: a Bijou I may not invite to; `blocked`: the person blocked me. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: a Bijou hidden from me. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: the Bijou is cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    removeMember: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
                /** @description Id of the member. */
                user_id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: a direct conversation. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `not_admin`; `forbidden`: the owner. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: not a member. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setMemberRole: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
                /** @description Id of the member. */
                user_id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["SetRoleReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: a direct conversation, an unknown role, an AI. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `not_admin`; `forbidden`: the owner. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: not a member. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    transferOwnership: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["TransferOwnerReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: a direct conversation, an AI. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `forbidden`: not the owner. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: not a member. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    muteConversation: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["MuteReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setNickname: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["NicknameReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: a direct conversation, a length, a refused character, a nickname taken. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setAutoSavePhotos: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ConversationAutoSaveReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listShared: {
        parameters: {
            query: {
                /** @description `media` (photos and GIFs), `links` (text messages with a link) or `files`. */
                tab: string;
                /** @description A seq: only older messages. Absent: from the newest. */
                before?: number;
                /** @description 1 to 100, 50 by default. */
                limit?: number;
            };
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SharedPage"];
                };
            };
            /** @description `bad_request`: unknown `tab`, `limit` out of range. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listConversationBijoux: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The Bijoux. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ConversationBijoux"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setConversationQuickReactions: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["QuickReactionsReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    updateConversationSettings: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ConversationSettingsReq"];
            };
        };
        responses: {
            /** @description All my settings. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SettingsDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getLeaderboard: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The leaderboard. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["LeaderboardDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: a direct conversation. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getQuickReactions: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description My lists. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["QuickReactionsResp"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setQuickReactions: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["QuickReactionsReq"];
            };
        };
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: an empty list, more than 8, an invalid emoji. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getSettings: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description My settings. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SettingsDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    updateSettings: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["SettingsReq"];
            };
        };
        responses: {
            /** @description All my settings. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SettingsDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listMessages: {
        parameters: {
            query: {
                /** @description Only messages with a lower `seq`. */
                before: number;
                /** @description 1 to 100, 50 by default. */
                limit?: number;
            };
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessagesPage"];
                };
            };
            /** @description `bad_request`: missing `before`, `limit` out of range. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    sendMessage: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["SendMessageReq"];
            };
        };
        responses: {
            /** @description This `client_id` was used already: the original message. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description Sent. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `bad_request`: empty or too long body, missing media or of another kind, a quote from another conversation, an invalid poll, a malformed command, too many pending reminders. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation); `blocked`: a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_unavailable`: translation impossible, nothing stored. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_timeout`: translation too slow, nothing stored. */
            504: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    markRead: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ReadReq"];
            };
        };
        responses: {
            /** @description The stored position. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ReadResp"];
                };
            };
            /** @description `bad_request`: a negative `seq`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    markUnread: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    summarizeUnread: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The summary. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SummaryResp"];
                };
            };
            /** @description `bad_request`: nothing to summarize. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the conversation (also for an unknown conversation); `ai_cloud_disabled`: the AI is an outside service, and this is a direct conversation or a group that has not allowed it. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_timeout`. */
            504: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getAiMemory: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the conversation. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The memory. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MemoryResp"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: not a member, or an unknown conversation. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    deleteMessage: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The deleted message. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `bad_request`: a `system` message. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `not_author`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    editMessage: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["EditMessageReq"];
            };
        };
        responses: {
            /** @description The message. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `not_editable`: a voice message, a poll, a Bijou card; `bad_request`: a deleted or `system` message, an empty or too long text. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `not_author`; `blocked`: a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    addReaction: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
                /** @description The emoji, URL-encoded: 1 to 16 Unicode characters, no whitespace nor control character. */
                emoji: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: an invalid emoji, a deleted message. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `blocked`: a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    removeReaction: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
                /** @description The emoji, URL-encoded: 1 to 16 Unicode characters, no whitespace nor control character. */
                emoji: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: an invalid emoji. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    reportMessage: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ReportReq"];
            };
        };
        responses: {
            /** @description Reported. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `bad_request`: a `system` message, one of my messages, a reason over 500 characters. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    translateMessage: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["PrivateTranslationReq"];
            };
        };
        responses: {
            /** @description The translation. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["PrivateTranslationDto"];
                };
            };
            /** @description `bad_request`: `unknown language`, `nothing to translate in this message` (deleted, poll, Bijou, system, no text), `this message is already in <code>`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: not a member of the message's conversation (also for an unknown message). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_unavailable`. */
            503: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `ai_timeout`. */
            504: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listTranslationLanguages: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The list. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["LanguageDto"][];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    votePoll: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["VoteReq"];
            };
        };
        responses: {
            /** @description The poll, with `my_votes`. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `bad_request`: several answers to a single-answer poll. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `blocked`: a direct conversation where one of us blocked the other (taking my vote back stays possible). */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: a deleted poll, an answer of another poll. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `poll_closed`. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    addPollOption: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["AddOptionReq"];
            };
        };
        responses: {
            /** @description The poll. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `bad_request`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `forbidden`: adding is not allowed; `blocked`: a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: an unknown or deleted message, or not a poll. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `poll_closed`. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    closePoll: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the message. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The closed poll. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `forbidden`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listBijoux: {
        parameters: {
            query?: {
                /** @description `upcoming` (default) or `past`. */
                when?: string;
                /** @description The `next` of the previous page. */
                before?: string;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description A page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouPage"];
                };
            };
            /** @description `bad_request`: unknown `when`, an invalid cursor. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    createBijou: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["CreateBijouReq"];
            };
        };
        responses: {
            /** @description This `client_id` was used already. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description Created. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `bad_request`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`: the origin conversation; `blocked`: the origin is a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    listBijouSuggestions: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description My suggestions. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SuggestionList"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    dismissBijouSuggestion: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the suggestion. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The Bijou. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown or hidden. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    updateBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["UpdateBijouReq"];
            };
        };
        responses: {
            /** @description The Bijou. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `bad_request`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not an organizer. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown or hidden. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    cancelBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The cancelled Bijou. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown or hidden. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    shareBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ShareReq"];
            };
        };
        responses: {
            /** @description This `client_id` was used already. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description The card. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["MessageDto"];
                };
            };
            /** @description `bad_request`: into its own discussion. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_member`; `forbidden`; `blocked`: a direct conversation where one of us blocked the other. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown or hidden. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    respondToBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ResponseReq"];
            };
        };
        responses: {
            /** @description The Bijou. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `bad_request`: an unknown status. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: the owner declines. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown or hidden. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    inviteToBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
            };
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["InviteReq"];
            };
        };
        responses: {
            /** @description The Bijou. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `bad_request`: an unknown user, too many people. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: unknown or hidden. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    uninviteFromBijou: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description Id of the Bijou. */
                id: string;
                /** @description Id of the person. */
                user_id: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The Bijou. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["BijouDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `not_found`: a hidden Bijou, or someone without an answer. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `bijou_closed`: cancelled or over. */
            409: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getCalendarFeed: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The addresses. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["FeedDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    resetCalendarFeed: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The new address. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["FeedDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    markCalendarFeedOffered: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description Done. */
            204: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getCalendarFile: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description `<token>.ics`: the token of `GET /me/calendar-feed` (64 hex characters) and `.ics`. */
                file: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The calendar. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/calendar": string;
                };
            };
            /** @description `not_found`: an unknown token or a name without `.ics`. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    appleAppSiteAssociation: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The association file. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": Record<string, never>;
                };
            };
        };
    };
    pushRelayChallenge: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description The nonce of the server's `POST /v1/servers` to its relay. */
                nonce: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The nonce. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/plain": string;
                };
            };
            /** @description `not_found`: no registration under way with this nonce, or no relay. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    privacyPage: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
        };
    };
    supportPage: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
        };
    };
    termsPage: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
        };
    };
    logo: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The logo. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "image/svg+xml": string;
                };
            };
        };
    };
    getServerInfo: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The server's appearance. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ServerInfo"];
                };
            };
        };
    };
    updateServerInfo: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["UpdateServerInfoReq"];
            };
        };
        responses: {
            /** @description The server's appearance. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ServerInfo"];
                };
            };
            /** @description `bad_request`: a name of 0 or over 60 characters, a short name of 0 or over 12, a colour outside the palette. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getServerIcon: {
        parameters: {
            query?: {
                /** @description The version from `icon_url`: ignored by the server, it only makes the address change with the image. */
                v?: string;
            };
            header?: {
                /** @description The `ETag` received with the image. */
                "If-None-Match"?: string | null;
            };
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The icon. `Cache-Control: no-cache` and `ETag`. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "image/jpeg": components["schemas"]["Binary"];
                };
            };
            /** @description Unchanged since that `ETag`. */
            304: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description `not_found`: the server has no icon. */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setServerIcon: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["SetServerIconReq"];
            };
        };
        responses: {
            /** @description The server's appearance. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ServerInfo"];
                };
            };
            /** @description `bad_request`: a media that is not a still image I uploaded. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    deleteServerIcon: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The server's appearance. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ServerInfo"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getServerAi: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The settings in use. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AiSettingsDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    setServerAi: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["AiSettingsReq"];
            };
        };
        responses: {
            /** @description The settings in use. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AiSettingsDto"];
                };
            };
            /** @description `bad_request`: unknown provider, missing key, model or address, an address in `http` outside a private network. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    resetServerAi: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The settings in use. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AiSettingsDto"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    testServerAi: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["AiSettingsReq"];
            };
        };
        responses: {
            /** @description What the provider answered. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AiTestDto"];
                };
            };
            /** @description `bad_request`: as `PUT /server/ai`, and `none`, which has nothing to try. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `invalid_credentials`: no token, or an invalid or revoked one. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `forbidden`: not the server's administrator. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    oauthProtectedResource: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The metadata. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ProtectedResource"];
                };
            };
        };
    };
    oauthProtectedResourceMcp: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The metadata. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ProtectedResource"];
                };
            };
        };
    };
    oauthAuthorizationServer: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The metadata. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AuthorizationServer"];
                };
            };
        };
    };
    oauthToken: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/x-www-form-urlencoded": components["schemas"]["TokenForm"];
            };
        };
        responses: {
            /** @description The tokens. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["TokenResponse"];
                };
            };
            /** @description `invalid_request`, `invalid_grant`, `unsupported_grant_type`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["OAuthError"];
                };
            };
            /** @description `invalid_client`. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["OAuthError"];
                };
            };
        };
    };
    mcp: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["JsonRpcMessage"];
            };
        };
        responses: {
            /** @description A JSON-RPC answer. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["JsonRpcMessage"];
                };
            };
            /** @description A notification, received. */
            202: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description A JSON-RPC error (a batch, the protocol version, the headers). */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["JsonRpcMessage"];
                };
            };
            /** @description No valid agent token. `WWW-Authenticate` points to the resource metadata. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description A writing tool with a read-only token (`insufficient_scope`), or another `Origin`. */
            403: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description An unknown method, with protocol version `2026-07-28` (older versions get the error in a 200). */
            404: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["JsonRpcMessage"];
                };
            };
            /** @description A body over 64 KiB. */
            413: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description Too many requests; `Retry-After` in seconds. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
        };
    };
    register: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["RegisterReq"];
            };
        };
        responses: {
            /** @description Account created. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SessionResp"];
                };
            };
            /** @description `invalid_invite`: unknown, expired or used up code; `bad_request`: name or password refused, name taken. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    login: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["LoginReq"];
            };
        };
        responses: {
            /** @description Signed in. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["SessionResp"];
                };
            };
            /** @description `invalid_credentials`: wrong name or password (the same for an unknown name). */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    webRegister: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["RegisterReq"];
            };
        };
        responses: {
            /** @description Account created, cookie set. */
            201: {
                headers: {
                    /** @description `bije_session=<token>; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000`. */
                    "Set-Cookie"?: string;
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["WebSessionResp"];
                };
            };
            /** @description Like `POST /auth/register`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    webLogin: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["LoginReq"];
            };
        };
        responses: {
            /** @description Signed in, cookie set. */
            200: {
                headers: {
                    /** @description `bije_session=<token>; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000`. */
                    "Set-Cookie"?: string;
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["WebSessionResp"];
                };
            };
            /** @description `invalid_credentials`. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getAuthSetup: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The server's state. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["AuthSetupResp"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    getInviteInfo: {
        parameters: {
            query?: never;
            header?: never;
            path: {
                /** @description The invitation code. */
                code: string;
            };
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The invitation's state. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["InviteInfo"];
                };
            };
            /** @description `rate_limited`. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
    oauthAuthorizePage: {
        parameters: {
            query: {
                /** @description Always `code`. */
                response_type: string;
                /** @description `bije_cl_…` (registered) or the `https` URL of its metadata document. */
                client_id: string;
                /** @description One of the client's addresses. */
                redirect_uri: string;
                /** @description PKCE, 43 to 128 base64url characters. */
                code_challenge: string;
                /** @description Only `S256`. */
                code_challenge_method: string;
                /** @description Given back as is. */
                state?: string;
                /** @description `bije.read`, `bije.write` (writing includes reading). Absent: both. */
                scope?: string;
                /** @description Absent, or the address of `/mcp`. */
                resource?: string;
            };
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody?: never;
        responses: {
            /** @description The page. */
            200: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
            /** @description An error sent back to the client: `redirect_uri?error=…&state=…&iss=…`. */
            303: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description An unknown client or an undeclared `redirect_uri`: a page, never a redirect. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
            /** @description Too many tries. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
        };
    };
    oauthAuthorizeSubmit: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/x-www-form-urlencoded": {
                    [key: string]: string;
                };
            };
        };
        responses: {
            /** @description To `redirect_uri?code=…&state=…&iss=…`, or with `error` (`access_denied`, `invalid_request`, `unsupported_response_type`, `invalid_target`). */
            303: {
                headers: {
                    [name: string]: unknown;
                };
                content?: never;
            };
            /** @description An unknown client or an undeclared `redirect_uri`: a page. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
            /** @description A wrong name or password: the page again. */
            401: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
            /** @description Too many tries. */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "text/html": string;
                };
            };
        };
    };
    oauthRegister: {
        parameters: {
            query?: never;
            header?: never;
            path?: never;
            cookie?: never;
        };
        requestBody: {
            content: {
                "application/json": components["schemas"]["ClientRegistrationRequest"];
            };
        };
        responses: {
            /** @description The client. */
            201: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ClientRegistration"];
                };
            };
            /** @description `invalid_redirect_uri` or `invalid_client_metadata`. */
            400: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["OAuthError"];
                };
            };
            /** @description `rate_limited` (the API's error shape, not OAuth's). */
            429: {
                headers: {
                    [name: string]: unknown;
                };
                content: {
                    "application/json": components["schemas"]["ErrorBody"];
                };
            };
        };
    };
}
