//! `server demo-seed`: the accounts and conversations of a demonstration server, for the App Store review
//! (`docs/superpowers/specs/2026-12-26-app-store-prep-design.md`, section 4). Three made-up people, a group with the
//! AI, a direct conversation, messages, reactions, a poll, and unread messages for « Apple Review » to summarize.
//! Run again, it creates nothing new and completes what an interrupted run left out; `--reset-passwords` gives each
//! account a new password and signs it out of every device. The moderation group is left alone: the operator creates
//! it with their own account (`server moderation-group`).

use axum::{extract::{Path, State}, http::StatusCode, Json};
use rand::Rng;
use uuid::Uuid;

use crate::{
    auth::{extractor::AuthUser, hash_password},
    conversations::{self, CreateConversationReq},
    messages::{self, NewMessage, SendMessageReq},
    polls::{NewPollReq, VoteReq},
    state::AppState,
};

/// The account the reviewers sign in with.
pub const REVIEWER: &str = "Apple Review";
pub const FRIENDS: [&str; 2] = ["Camille", "Hugo"];
pub const GROUP_TITLE: &str = "Les copains";

/// No look-alike characters (0/o, 1/l/i): read aloud or copied by hand into App Store Connect.
const PASSWORD_ALPHABET: &[u8] = b"abcdefghjkmnpqrstuvwxyz23456789";

/// Three groups of four (about 59 bits), e.g. `k7mq-x3vd-9tnp`.
pub fn generate_password() -> String {
    let mut rng = rand::thread_rng();
    (0..3)
        .map(|_| (0..4).map(|_| PASSWORD_ALPHABET[rng.gen_range(0..PASSWORD_ALPHABET.len())] as char).collect::<String>())
        .collect::<Vec<_>>()
        .join("-")
}

struct Account {
    id: Uuid,
    name: &'static str,
    /// Set when this run created the account or reset its password.
    password: Option<String>,
}

/// The account named `name`, created with a new password when missing. Its terms are accepted: nobody would tick the
/// box for it.
async fn ensure_account(state: &AppState, name: &'static str, reset_password: bool) -> anyhow::Result<Account> {
    let existing: Option<(Uuid, String)> = sqlx::query_as(
        "SELECT id, kind FROM users WHERE lower(display_name) = lower($1) AND deleted_at IS NULL",
    )
    .bind(name)
    .fetch_optional(&state.db)
    .await?;
    let password = (existing.is_none() || reset_password).then(generate_password);
    let hash = password.as_deref().map(hash_password).transpose()?;
    let id = match existing {
        Some((_, kind)) if kind != "human" => anyhow::bail!("« {name} » existe déjà et n'est pas un compte de personne"),
        Some((id, _)) => {
            if reset_password {
                // The old password's sessions (and their notification tokens) go with it.
                sqlx::query("DELETE FROM devices WHERE user_id = $1").bind(id).execute(&state.db).await?;
            }
            sqlx::query(
                "UPDATE users SET terms_accepted_at = coalesce(terms_accepted_at, now()),
                                  password_hash = coalesce($2, password_hash)
                 WHERE id = $1",
            )
            .bind(id)
            .bind(&hash)
            .execute(&state.db)
            .await?;
            id
        }
        None => {
            let id = Uuid::new_v4();
            sqlx::query(
                "INSERT INTO users (id, display_name, password_hash, kind, terms_accepted_at) VALUES ($1, $2, $3, 'human', now())",
            )
            .bind(id)
            .bind(name)
            .bind(&hash)
            .execute(&state.db)
            .await?;
            id
        }
    };
    Ok(Account { id, name, password })
}

fn as_user(id: Uuid) -> AuthUser {
    AuthUser { user_id: id, device_id: Uuid::nil(), via_cookie: false }
}

/// Creates a conversation as `owner`, as the app would. Returns its id and whether it is new.
async fn create_conversation(state: &AppState, owner: Uuid, req: CreateConversationReq) -> anyhow::Result<(Uuid, bool)> {
    let (status, Json(created)) = conversations::create(State(state.clone()), as_user(owner), Json(req)).await?;
    Ok((created.conversation.id, status == StatusCode::CREATED))
}

/// Writes in `conversation` as `author`. `key` keeps a second run from posting twice.
struct Writer<'a> {
    state: &'a AppState,
    conversation: Uuid,
}

impl Writer<'_> {
    async fn send(&self, author: Uuid, key: &str, req: SendMessageReq) -> anyhow::Result<Uuid> {
        let req = SendMessageReq { client_id: format!("demo-{}-{key}", self.conversation), ..req };
        let (message, _) = messages::send_message(self.state, author, self.conversation, req).await?;
        Ok(message.id)
    }

    async fn text(&self, author: Uuid, key: &str, body: &str) -> anyhow::Result<Uuid> {
        self.send(author, key, text_req(body)).await
    }

    /// Skipped on a message deleted since (by moderation, say): a run again must not fail on it.
    async fn react(&self, user: Uuid, message: Uuid, emoji: &str) -> anyhow::Result<()> {
        if !is_deleted(self.state, message).await? {
            messages::toggle_reaction(self.state, user, message, emoji.to_string(), true, false).await?;
        }
        Ok(())
    }
}

async fn is_deleted(state: &AppState, message: Uuid) -> anyhow::Result<bool> {
    Ok(sqlx::query_scalar("SELECT deleted_at IS NOT NULL FROM messages WHERE id = $1").bind(message).fetch_one(&state.db).await?)
}

fn text_req(body: &str) -> SendMessageReq {
    SendMessageReq {
        client_id: String::new(),
        kind: "text".into(),
        body: Some(body.into()),
        media_id: None,
        reply_to_id: None,
        via_agent: false,
        poll: None,
        locale: None,
    }
}

/// « Les copains »: Camille, Hugo, Apple Review and the AI. Apple Review has read up to its own message; what follows
/// stays unread.
///
/// Every step is idempotent (`client_id`, reactions, votes): run again, it adds only what is missing.
async fn seed_group(state: &AppState, reviewer: Uuid, camille: Uuid, hugo: Uuid, conversation: Uuid) -> anyhow::Result<()> {
    let w = Writer { state, conversation };
    let welcome = w.text(camille, "1", "Salut tout le monde ! Bienvenue dans le groupe 🎉").await?;
    w.react(hugo, welcome, "❤️").await?;
    let thanks = w.text(reviewer, "2", "Merci Camille, content d'être là !").await?;
    w.react(camille, thanks, "👋").await?;
    w.text(hugo, "3", "On se fait un resto samedi soir ?").await?;
    let question = w.text(camille, "4", "Carrément ! @ia une idée de resto pour quatre, plutôt italien ?").await?;
    // The AI's answer, written here: the seed does not wait for a model (the server may have none).
    let ai = crate::ai::personas::PERSONAS[0].id;
    let (answer, _) = messages::post_message(state, NewMessage {
        conversation_id: conversation,
        author_id: ai,
        kind: "text".into(),
        body: "Bonne idée ! Une trattoria avec des pâtes fraîches et une terrasse, ça plaît à tout le monde. \
               Réservez pour 20 h : le samedi, ça se remplit vite. 🍝"
            .into(),
        media_id: None,
        reply_to_id: Some(question),
        client_id: Some(format!("demo-{conversation}-5")),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await?;
    w.react(camille, answer.id, "😋").await?;
    w.react(hugo, answer.id, "👍").await?;
    let poll = w
        .send(hugo, "6", SendMessageReq {
            kind: "poll".into(),
            body: None,
            poll: Some(NewPollReq {
                question: "Samedi, on se retrouve à quelle heure ?".into(),
                options: vec!["19 h 30".into(), "20 h".into(), "20 h 30".into()],
                multiple: false,
                anonymous: false,
                allow_add: true,
                closes_at: None,
            }),
            ..text_req("")
        })
        .await?;
    let options: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM poll_options WHERE message_id = $1 ORDER BY position")
        .bind(poll)
        .fetch_all(&state.db)
        .await?;
    for voter in [camille, hugo] {
        // A vote already there (from an earlier run) is kept.
        let voted: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM poll_votes WHERE message_id = $1 AND user_id = $2)")
            .bind(poll)
            .bind(voter)
            .fetch_one(&state.db)
            .await?;
        if voted || options.len() < 2 || is_deleted(state, poll).await? {
            continue;
        }
        let _ = crate::polls::vote(State(state.clone()), as_user(voter), Path(poll), Json(VoteReq { option_ids: vec![options[1]] })).await?;
    }
    let booking = w.text(camille, "7", "J'ai voté ! Hugo, tu réserves ?").await?;
    w.text(hugo, "8", "Je m'en occupe demain matin 👍").await?;
    w.react(camille, booking, "🙏").await?;
    Ok(())
}

/// Camille writes to Apple Review, who has not read it yet.
async fn seed_direct(state: &AppState, camille: Uuid, conversation: Uuid) -> anyhow::Result<()> {
    let w = Writer { state, conversation };
    w.text(camille, "1", "Coucou ! Tu viens samedi avec nous ?").await?;
    w.text(camille, "2", "Dis-moi vite, Hugo réserve demain 🙂").await?;
    Ok(())
}

/// The group « Les copains » the reviewer is in, if any.
async fn find_group(state: &AppState, reviewer: Uuid) -> anyhow::Result<Option<Uuid>> {
    Ok(sqlx::query_scalar(
        "SELECT c.id FROM conversations c JOIN members m ON m.conversation_id = c.id
         WHERE c.kind = 'group' AND c.title = $1 AND m.user_id = $2
         ORDER BY c.created_at LIMIT 1",
    )
    .bind(GROUP_TITLE)
    .bind(reviewer)
    .fetch_optional(&state.db)
    .await?)
}

/// `server demo-seed [--reset-passwords]`. Returns what to tell the operator, passwords included.
pub async fn demo_seed_command(state: &AppState, reset_passwords: bool) -> anyhow::Result<String> {
    let reviewer = ensure_account(state, REVIEWER, reset_passwords).await?;
    let camille = ensure_account(state, FRIENDS[0], reset_passwords).await?;
    let hugo = ensure_account(state, FRIENDS[1], reset_passwords).await?;

    // Filled on every run, not only at creation: a run again completes an interrupted one.
    let (group_id, group) = match find_group(state, reviewer.id).await? {
        Some(id) => (id, "déjà là"),
        None => {
            let ai = crate::ai::personas::PERSONAS[0].id;
            let (id, _) = create_conversation(state, camille.id, CreateConversationReq {
                kind: "group".into(),
                title: Some(GROUP_TITLE.into()),
                member_ids: vec![hugo.id, reviewer.id, ai],
                visibility: None,
            })
            .await?;
            (id, "créé")
        }
    };
    seed_group(state, reviewer.id, camille.id, hugo.id, group_id).await?;
    let (direct, created) = create_conversation(state, camille.id, CreateConversationReq {
        kind: "direct".into(),
        title: None,
        member_ids: vec![reviewer.id],
        visibility: None,
    })
    .await?;
    seed_direct(state, camille.id, direct).await?;

    let mut lines = vec![format!("Serveur de démonstration : {}", state.config.public_url.trim_end_matches('/'))];
    for account in [&reviewer, &camille, &hugo] {
        lines.push(match &account.password {
            Some(password) => format!("- {} : mot de passe {password}", account.name),
            None => format!("- {} : mot de passe inchangé (--reset-passwords pour en générer un nouveau)", account.name),
        });
    }
    lines.push(format!("Groupe « {GROUP_TITLE} » (avec l'IA) : {group}."));
    lines.push(format!("Conversation {} et {} : {}.", camille.name, reviewer.name, if created { "créée" } else { "déjà là" }));
    lines.push("Le groupe de modération n'est pas touché : choisis-le avec `server moderation-group`.".into());
    Ok(lines.join("\n"))
}
