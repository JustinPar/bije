//! The real answers of `contract/fixtures/` (their shape is checked against the server by `tests/contract_test.rs`), as
//! examples of the responses they illustrate. `check.rs` validates each one against its response's schema and requires
//! every fixture to be used.

use serde_json::{json, Value};

/// (operationId, status, fixture, summary). A fixture used twice keeps its first summary.
pub const EXAMPLES: &[(&str, u16, &str, &str)] = &[
    ("register", 201, "session.json", "A new session"),
    ("login", 200, "session.json", "A new session"),
    ("webRegister", 201, "web_session.json", "A browser's session"),
    ("webLogin", 200, "web_session.json", "A browser's session"),
    ("getWebSession", 200, "web_session.json", "A browser's session"),
    ("getAuthSetup", 200, "auth_setup.json", "A new server with a setup code"),
    ("getInviteInfo", 200, "invite_info.json", "An invitation from an account"),
    ("createInvite", 201, "invite.json", "An invitation for ten people"),
    ("listInvites", 200, "invite_list.json", "Two invitations"),
    ("getWebPushKey", 200, "web_push_key.json", "The VAPID key"),
    ("listDevices", 200, "devices.json", "Two devices"),
    ("listUsers", 200, "users.json", "A few users"),
    ("getMe", 200, "user.json", "A user with a style"),
    ("updateMe", 200, "user.json", "A user with a style"),
    ("getServerInfo", 200, "server_info.json", "A server with its colour and icon"),
    ("updateServerInfo", 200, "server_info.json", "A server with its colour and icon"),
    ("setServerIcon", 200, "server_info.json", "A server with its colour and icon"),
    ("deleteServerIcon", 200, "server_info.json", "A server with its colour and icon"),
    ("getServerAi", 200, "server_ai.json", "Mistral, out of credit"),
    ("setServerAi", 200, "server_ai.json", "Mistral, out of credit"),
    ("resetServerAi", 200, "server_ai.json", "Mistral, out of credit"),
    ("testServerAi", 200, "server_ai_test.json", "A key without credit"),
    ("getMyStats", 200, "my_stats.json", "A week"),
    ("createConversation", 201, "conversation_with_members.json", "A group and its members"),
    ("joinPublicGroup", 200, "conversation_with_members.json", "A group and its members"),
    ("updateConversation", 200, "conversation.json", "A group"),
    ("listPublicGroups", 200, "public_conversations.json", "A public group"),
    ("getLeaderboard", 200, "leaderboard.json", "A leaderboard"),
    ("listShared", 200, "shared_page.json", "A photo"),
    ("listConversationBijoux", 200, "conversation_bijoux.json", "One Bijou"),
    ("sendMessage", 201, "message.json", "A reply, with a link card"),
    ("sendMessage", 201, "file_message.json", "A file"),
    ("sendMessage", 201, "gif_message.json", "A GIF"),
    ("sendMessage", 201, "voice_message.json", "A transcribed voice message"),
    ("sendMessage", 201, "voice_message_pending.json", "A voice message being transcribed"),
    ("sendMessage", 201, "video_message.json", "A video"),
    ("sendMessage", 201, "poll_message.json", "A poll"),
    ("sendMessage", 201, "poll_message_anonymous.json", "A closed anonymous poll"),
    ("sendMessage", 201, "translated_message.json", "A translated message"),
    ("sendMessage", 201, "bijou_message.json", "A Bijou's card"),
    ("sendMessage", 201, "bijou_message_hidden.json", "A private Bijou's reduced card"),
    ("listMessages", 200, "messages_page.json", "A page of history"),
    ("markRead", 200, "read.json", "The read position"),
    ("votePoll", 200, "poll_message.json", "A poll"),
    ("votePoll", 200, "poll_message_anonymous.json", "A closed anonymous poll"),
    ("uploadMedia", 201, "upload.json", "A photo"),
    ("uploadMedia", 201, "upload_gif.json", "A GIF"),
    ("uploadMedia", 201, "upload_voice.json", "A voice recording"),
    ("uploadMedia", 201, "upload_file.json", "A file"),
    ("uploadMedia", 201, "upload_video.json", "A video"),
    ("trendingGifs", 200, "gif_search.json", "Two GIFs"),
    ("searchGifs", 200, "gif_search.json", "Two GIFs"),
    ("searchMessages", 200, "search_page.json", "One result"),
    ("askAi", 200, "search_ask.json", "The AI's answer"),
    ("summarizeUnread", 200, "summary.json", "A summary"),
    ("getAiMemory", 200, "ai_memory.json", "A group's memory"),
    ("listCommands", 200, "commands.json", "The commands"),
    ("draftBijou", 200, "bijou_draft.json", "A draft"),
    ("scheduleReminder", 201, "reminder.json", "A reminder"),
    ("translateMessage", 200, "private_translation.json", "A message translated for oneself"),
    ("listTranslationLanguages", 200, "translation_languages.json", "The first languages"),
    ("listMyReminders", 200, "reminders.json", "The three kinds"),
    ("getSettings", 200, "settings.json", "Settings"),
    ("updateSettings", 200, "settings.json", "Settings"),
    ("getQuickReactions", 200, "quick_reactions.json", "My emojis"),
    ("createBijou", 201, "bijou.json", "A public Bijou"),
    ("getBijou", 200, "bijou.json", "A public Bijou"),
    ("listBijoux", 200, "bijoux_page.json", "A page"),
    ("listBijouSuggestions", 200, "bijou_suggestion.json", "A suggestion"),
    ("shareBijou", 201, "bijou_message.json", "A Bijou's card"),
    ("getCalendarFeed", 200, "calendar_feed.json", "The calendar's addresses"),
    ("getCalendarFile", 200, "bijou_feed.ics", "A calendar"),
    ("sync", 200, "sync_snapshot.json", "since=0: a snapshot"),
    ("sync", 200, "sync_events.json", "since>0: one event of each type"),
    ("sync", 409, "error.json", "A cursor too old"),
    ("websocket", 101, "ws_frames.json", "Frames from the server"),
];

/// Adds the examples (`externalValue: fixtures/<file>`, inlined when served) and returns the ones it could not place.
pub fn attach(spec: &mut Value) -> Vec<String> {
    let mut problems = Vec::new();
    for (operation_id, status, file, summary) in EXAMPLES {
        let name = file.split('.').next().unwrap_or(file);
        let Some(media) = response_media(spec, operation_id, *status) else {
            problems.push(format!("{operation_id} {status}: no such response with a body"));
            continue;
        };
        media["examples"][name] = json!({ "$ref": format!("#/components/examples/{name}") });
        let examples = &mut spec["components"]["examples"];
        if examples.get(name).is_none() {
            examples[name] = json!({ "summary": summary, "externalValue": format!("fixtures/{file}") });
        }
    }
    problems
}

/// The only media type of a response, by operation id and status.
fn response_media<'a>(spec: &'a mut Value, operation_id: &str, status: u16) -> Option<&'a mut Value> {
    let paths = spec.get_mut("paths")?.as_object_mut()?;
    let operation = paths
        .values_mut()
        .flat_map(|item| item.as_object_mut().into_iter().flat_map(|methods| methods.values_mut()))
        .find(|op| op["operationId"] == operation_id)?;
    let content = operation.pointer_mut(&format!("/responses/{status}/content"))?.as_object_mut()?;
    if content.len() != 1 {
        return None;
    }
    content.values_mut().next()
}
