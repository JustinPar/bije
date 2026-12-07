import GRDB

/// Local mirror of the server tables plus `outbox`, `meta`, `saved_media` and `privateTranslations` (this device's
/// own). No foreign keys: the server is the authority and the sync code deletes related rows explicitly. Column names
/// are the Swift property names of the records (`saved_media` has no record).
enum Schema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "users") { t in
                t.primaryKey("id", .text)
                t.column("displayName", .text).notNull()
                t.column("avatarMediaId", .text)
                t.column("kind", .text).notNull()
            }
            try db.create(table: "conversations") { t in
                t.primaryKey("id", .text)
                t.column("kind", .text).notNull()
                t.column("title", .text)
                t.column("avatarMediaId", .text)
                t.column("lastSeq", .integer).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            try db.create(table: "members") { t in
                t.column("conversationId", .text).notNull()
                t.column("userId", .text).notNull()
                t.column("role", .text).notNull()
                t.column("joinedAt", .datetime).notNull()
                t.column("lastReadSeq", .integer).notNull()
                t.column("mutedUntil", .datetime)
                t.primaryKey(["conversationId", "userId"])
            }
            // `id` is the server id, or "local:<clientId>" while the send is not acknowledged.
            // `seq` is NULL until acknowledged. `localOrder` orders unacknowledged rows.
            try db.create(table: "messages") { t in
                t.primaryKey("id", .text)
                t.column("conversationId", .text).notNull()
                t.column("seq", .integer)
                t.column("authorId", .text).notNull()
                t.column("kind", .text).notNull()
                t.column("body", .text).notNull()
                t.column("mediaId", .text)
                t.column("replyToId", .text)
                t.column("clientId", .text)
                t.column("createdAt", .datetime).notNull()
                t.column("editedAt", .datetime)
                t.column("deletedAt", .datetime)
                t.column("status", .text).notNull()      // sent | pending | failed
                t.column("localOrder", .integer).notNull()
            }
            try db.create(index: "messages_by_conversation", on: "messages", columns: ["conversationId", "seq", "localOrder"])
            try db.create(index: "messages_by_client_id", on: "messages", columns: ["authorId", "clientId"])
            try db.create(index: "messages_by_client_id_only", on: "messages", columns: ["clientId"])
            try db.create(table: "reactions") { t in
                t.column("messageId", .text).notNull()
                t.column("userId", .text).notNull()
                t.column("emoji", .text).notNull()
                t.column("createdAt", .datetime).notNull()
                t.primaryKey(["messageId", "userId", "emoji"])
            }
            try db.create(table: "outbox") { t in
                t.primaryKey("clientId", .text)
                t.column("conversationId", .text).notNull()
                t.column("kind", .text).notNull()         // text | image | voice | file
                t.column("body", .text)
                t.column("replyToId", .text)
                t.column("imageData", .blob)              // bytes to upload (JPEG, or m4a for a voice) until uploaded
                t.column("mediaId", .text)                // set once the upload succeeded
                t.column("localOrder", .integer).notNull()
            }
            try db.create(table: "meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
        }
        migrator.registerMigration("v2-folders") { db in
            try db.create(table: "folders") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("createdAt", .datetime).notNull()
            }
            // One row per filed conversation; none = « Sans dossier ».
            try db.create(table: "folderItems") { t in
                t.primaryKey("conversationId", .text)
                t.column("folderId", .text).notNull()
            }
        }
        migrator.registerMigration("v3-message-style") { db in
            try db.alter(table: "users") { t in
                t.add(column: "bubbleColor", .text)
                t.add(column: "textColor", .text)
                t.add(column: "font", .text)
            }
        }
        migrator.registerMigration("v4-quick-reactions") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "quickReactions", .text)      // JSON array, NULL = none
            }
        }
        migrator.registerMigration("v5-king") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "kingUserId", .text)          // the group's king, NULL = none
            }
            // Servers already emitted king events that older apps ignored; resuming incrementally
            // would leave kingUserId NULL until the king changes. Dropping the cursor makes the
            // next sync a since=0 snapshot (outbox, folders and local prefs are untouched by it).
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v6-deleted-users") { db in
            try db.alter(table: "users") { t in
                t.add(column: "deleted", .boolean).notNull().defaults(to: false)
            }
            // Same reason as v5: a deletion seen by an older app left `deleted` unset.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v7-group-about") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "description", .text)         // NULL = none
                t.add(column: "aiInstructions", .text)      // NULL = none
            }
            // Same reason as v5: resume from a snapshot so existing texts reach this app.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v8-voice") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "voice", .text)               // VoiceDTO as JSON, NULL for other kinds
            }
            // Same reason as v5: voice messages synced by an older app have no voice data.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v9-link-preview") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "linkPreview", .text)         // JSON object, NULL = none
            }
            // Same reason as v5: previews already attached must reach this app.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v10-group-owner") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "ownerUserId", .text)         // the group's owner, NULL = none
                t.add(column: "newMemberRole", .text)       // "admin" | "member", NULL = direct or older server
            }
            // Same reason as v5: every group already has an owner and a setting on the server.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v11-visibility") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "visibility", .text).notNull().defaults(to: GroupVisibility.private)   // private | public
            }
            // Same reason as v5: groups made public before the update must show as public.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v12-file") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "file", .text)                // FileDTO as JSON, NULL for other kinds
            }
            try db.alter(table: "outbox") { t in
                t.add(column: "file", .text)                // FileDTO as JSON; the bytes wait in `Store.outboxFiles`
            }
            // Same reason as v5: files received by an older app have no name, size or type.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v13-drop-folders") { db in
            // Folders are gone from the app (#155): their tables and their meta flag go too.
            try db.drop(table: "folderItems")
            try db.drop(table: "folders")
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: ["foldersSupported"])
        }
        migrator.registerMigration("v14-marked-unread") { db in
            try db.alter(table: "members") { t in
                t.add(column: "markedUnread", .boolean).notNull().defaults(to: false)   // « Marquer comme non lu »
            }
            // Same reason as v5: conversations marked unread on another device must show here.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v15-ai-memory") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "aiMemoryEnabled", .boolean)   // NULL = a server older than the AI memory
            }
            // Same reason as v5: groups whose memory is already on must show it.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v16-gif") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "image", .text)               // ImageDTO as JSON, NULL for other kinds (#13)
            }
            try db.alter(table: "outbox") { t in
                t.add(column: "gifId", .text)               // a GIF chosen in the picker, uploaded by its id
            }
            // Same reason as v5: GIFs received by an older app have no `image`, they would stay still.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v17-via-agent") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "viaAgent", .boolean).notNull().defaults(to: false)   // sent by the author's AI agent
            }
            // Same reason as v5: messages an agent sent before the update would show no « via l'IA de … ».
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v18-polls") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "poll", .text)                // PollDTO as JSON, NULL for other kinds
            }
            // Same reason as v5: polls received by an older app have no `poll`, they would show the fallback text.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v19-agents-blocked") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "agentsBlocked", .boolean)   // NULL = a server older than the agents switch
            }
            try db.alter(table: "members") { t in
                t.add(column: "agentsBlocked", .boolean).notNull().defaults(to: false)   // refusal in a direct conversation
            }
            // Same reason as v5: conversations already blocked must show it.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v22-saved-media") { db in
            // Photos and files saved on this device (« Déjà enregistrée », spec 2026-10-20-media-links-files-design.md),
            // by media id. This device's own, never from the server: nothing to resync, the cursor stays.
            try db.create(table: "saved_media") { t in
                t.primaryKey("media_id", .text)
                t.column("saved_at", .datetime).notNull()
            }
        }
        migrator.registerMigration("v23-bijoux") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "bijou", .text)               // BijouCardDTO as JSON, NULL for other kinds
            }
            try db.alter(table: "conversations") { t in
                t.add(column: "bijouId", .text)             // the Bijou this discussion belongs to
            }
            try db.create(table: "bijoux") { t in
                t.primaryKey("id", .text)
                t.column("json", .text).notNull()           // BijouDTO as JSON
                t.column("startsAt", .datetime).notNull()   // the list order and the upcoming/past split
            }
            // Same reason as v5: cards and discussions received by an older app have no Bijou data.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v24-calendar-links") { db in
            // Bijoux added to the calendar with 📅 on this device (#255): the event and the fingerprint of what was
            // written. This device's own, never from the server: nothing to resync, the cursor stays.
            try db.create(table: "calendar_links") { t in
                t.primaryKey("bijou_id", .text)
                t.column("event_id", .text).notNull()
                t.column("fingerprint", .text).notNull()
            }
        }
        migrator.registerMigration("v25-member-nickname") { db in
            try db.alter(table: "members") { t in
                t.add(column: "nickname", .text)            // my nickname in this group (#261)
                t.add(column: "title", .text)
            }
            // Same reason as v5: nicknames set before this version must show.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v26-remind-at") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "remindAt", .datetime)        // a pending `/remind` (#267), NULL when none
            }
            // Same reason as v5: messages received by an older app would show no « ⏰ Reviendra le … ».
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v27-avatar-emoji") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "avatarEmoji", .text)         // the group's emoji in place of a photo, NULL = none
            }
            // Same reason as v5: emojis chosen on another app before this version must show.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v28-translation") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "translation", .text)         // TranslationDTO as JSON, NULL when not translated
            }
            // Same reason as v5: messages translated before this version would show no « 🌐 Traduit du … ».
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v29-video") { db in
            try db.alter(table: "messages") { t in
                t.add(column: "video", .text)               // VideoDTO as JSON, NULL for other kinds
            }
            try db.alter(table: "outbox") { t in
                t.add(column: "video", .text)               // VideoDTO as JSON; the file waits in `Store.outboxFiles`
            }
            // Same reason as v5: videos received by an older app have no length, size or poster.
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.cursor.rawValue])
        }
        migrator.registerMigration("v30-private-translations") { db in
            // Messages translated for me alone on this device (« Traduire », 2026-11-07): one per message, the last
            // asked. This device's own, never synced: nothing to resync, the cursor stays.
            try db.create(table: "privateTranslations") { t in
                t.primaryKey("messageId", .text)
                t.column("language", .text).notNull()           // the code asked (`to`)
                t.column("sourceLanguage", .text)               // the code detected (`from`), NULL when not in the list
                t.column("label", .text).notNull()              // « 🌐 Traduit de l'anglais »
                t.column("translatedText", .text).notNull()
            }
        }
        return migrator
    }
}
