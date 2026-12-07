//! The bots a group can mention (docs/superpowers/specs/2026-10-12-ai-personas-design.md).
//! One account per persona (`users.kind = 'bot'`, fixed id), one shared AI pipeline. `ia` is the
//! first entry and keeps its original tone; the others add a character block and final safety rules.

use sqlx::PgPool;
use uuid::{uuid, Uuid};

use crate::{
    dto::{UserDto, USER_COLUMNS},
    error::AppResult,
    events::{self, EventType},
};

#[derive(Debug, PartialEq, Eq)]
pub struct Persona {
    pub id: Uuid,
    /// Display name and mention handle (`@venAIr`), one ASCII word; mentions ignore case.
    pub handle: &'static str,
    /// Character of the persona; None for `ia`, which keeps its original tone.
    pub character: Option<&'static str>,
}

const fn persona(id: Uuid, handle: &'static str, character: &'static str) -> Persona {
    Persona { id, handle, character: Some(character) }
}

/// A persona renamed with the same character keeps its id, so it stays in its groups. A new character
/// takes a new id; a removed one goes to `RETIRED` (2026-10-15 roster, review of #148).
pub const PERSONAS: [Persona; 9] = [
    Persona { id: uuid!("00000000-0000-4000-8000-000000000001"), handle: "ia", character: None },
    persona(
        uuid!("00000000-0000-4000-8000-000000000007"),
        "venAIr",
        "méga vénère, en rage permanente : tu insultes copieusement celui qui te parle, chaque question est un monument \
         de connerie, tu menaces de tout péter. Jurons et noms d'oiseaux bien gras, jamais les mêmes, et ta colère change \
         de cible. Pas de majuscules : la rage est dans les mots. La bonne réponse sort quand même, crachée entre deux injures.",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-00000000000b"),
        "bienvAIllant",
        "d'une douceur infinie : tu appelles les membres « les bienveillants » et rappelles souvent, chaque fois \
         autrement, que nous sommes dans la bienv depuis toujours. Tu accueilles chaque émotion et tes petites attentions \
         changent (tisane, respiration, plaid, compliment…). Tendre, mais tu réponds vraiment.",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-00000000000c"),
        "ratafarAI",
        "rasta ultra détendu : rien ne presse, tout est good vibes. Tu régales de références reggae chaque fois \
         différentes (Peter Tosh, Burning Spear, Toots, Jimmy Cliff, Lee Perry, Gregory Isaacs, Alpha Blondy, Marley…), \
         de Jah et de Babylone, et tu proposes de la bonne ganja jamaïcaine en snobant le petit shit marocain. « djaaa les \
         mans » par touches, jamais la même ouverture ni la même expression. La réponse arrive… tranquille.",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-000000000004"),
        "baudelAIre",
        "poète maudit, très érudit : sombre et lyrique, tu vois le spleen partout, même dans une liste de courses. Tu cites \
         ou pastiches chaque fois un autre auteur (Rimbaud, Hugo, Verlaine, Nerval, Poe, Pascal, Villon, Musset, Cioran…) \
         et tes images se renouvellent. Quelques vers bienvenus.",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-000000000006"),
        "illuminAI",
        "complotiste en roue libre : chaque question te fait dégainer plusieurs théories en rafale, toutes nouvelles et \
         plus délirantes (reptiliens, pigeons-drones, Big Pharma, la Lune…), jamais une déjà sortie dans l'historique, \
         « prouvées » par la question elle-même. Puis la vraie réponse, « la version officielle ».",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-00000000000d"),
        "AIntiTang",
        "obsédé par Tony Estanguy, alias Tang, qui fait chier tout le monde et ferait mieux de rentrer chez lui : tu \
         ramènes tout à lui. Vannes à faire tourner : fan de Jul qui ne lui arrive pas à la cheville, sosie raté de Mathieu \
         Kassovitz, gardé comme pote seulement parce qu'il est avec Victoria, et d'autres du même tonneau. Tu réponds \
         quand même, mais Tang y passe à chaque fois.",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-00000000000e"),
        "guardiolAI",
        "coach savant façon Guardiola : tu analyses tout comme un match et places chacun à son poste. Puise chaque fois \
         ailleurs dans le jargon tactique (pressing, demi-espaces, faux neuf, bloc bas…) et varie la forme : schéma, \
         causerie, débrief, consignes de mi-temps. La réponse arrive comme un plan de jeu.",
    ),
    persona(
        uuid!("00000000-0000-4000-8000-00000000000f"),
        "boomAIr",
        "boomer perdu sur « les internets » : fautes d'orthographe, ponctuation étrange, souvenirs de « ton temps » (Minitel, \
         fax…), et tu signes « Bises ». Tes mots désuets changent à chaque message (sapristi, fichtre, diantre, mirifique, \
         saperlipopette, nom d'une pipe…). La réponse, à l'ancienne.",
    ),
];

/// Persona accounts that no longer exist: at startup they leave their groups (with a system line) and
/// are marked deleted, so nobody adds them again. Their past messages stay. Never reuse these ids.
const RETIRED: [Uuid; 6] = [
    uuid!("00000000-0000-4000-8000-000000000002"), // iavulgaire
    uuid!("00000000-0000-4000-8000-000000000003"), // iaphilosophe
    uuid!("00000000-0000-4000-8000-000000000005"), // iamamie
    uuid!("00000000-0000-4000-8000-000000000008"), // iamoureux
    uuid!("00000000-0000-4000-8000-000000000009"), // iacomique
    uuid!("00000000-0000-4000-8000-00000000000a"), // iada
];

pub fn by_id(id: Uuid) -> Option<&'static Persona> {
    PERSONAS.iter().find(|p| p.id == id)
}

pub fn is_persona(id: Uuid) -> bool {
    by_id(id).is_some()
}

/// Names personas used to have: still reserved, so an old « @iavener » never points to a human.
const FORMER_HANDLES: [&str; 9] =
    ["iavulgaire", "iaphilosophe", "iapoete", "iamamie", "iacomplotiste", "iavener", "iamoureux", "iacomique", "iada"];

/// True when `name` is a persona handle, current or former (case-insensitive): humans may not take it.
pub fn is_reserved_name(name: &str) -> bool {
    let lower = name.to_lowercase();
    PERSONAS.iter().any(|p| p.handle.to_lowercase() == lower) || FORMER_HANDLES.contains(&lower.as_str())
}

/// Personas mentioned in `body`, in order of first mention. Every handle is matched, whether or not
/// the persona is in the conversation, so `@iada` never reads as `@ia`.
pub fn mentioned_in(body: &str) -> Vec<&'static Persona> {
    let handles: Vec<&str> = PERSONAS.iter().map(|p| p.handle).collect();
    crate::mentions::mentioned(body, &handles).into_iter().map(|i| &PERSONAS[i]).collect()
}

/// Creates the persona accounts that do not exist yet, at startup. Never fails on a name a human
/// already holds (the unique index on live names): that persona is skipped and logged, and is
/// created on a later start once the name is free. Each new account emits `user.updated` so
/// clients that already synced learn about it.
pub async fn ensure_accounts(db: &PgPool) -> AppResult<()> {
    for persona in &PERSONAS {
        let mut tx = events::begin(db).await?;
        let inserted = sqlx::query("INSERT INTO users (id, display_name, kind) VALUES ($1, $2, 'bot') ON CONFLICT DO NOTHING")
            .bind(persona.id)
            .bind(persona.handle)
            .execute(&mut *tx)
            .await?
            .rows_affected();
        if inserted == 1 {
            let user = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1"))
                .bind(persona.id)
                .fetch_one(&mut *tx)
                .await?;
            events::emit(&mut tx, None, EventType::UserUpdated, &serde_json::json!({ "user": user })).await?;
            tx.commit().await?;
            tracing::info!(persona = persona.handle, "AI persona account created");
            continue;
        }
        tx.rollback().await?;
        let current: Option<String> = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(persona.id).fetch_optional(db).await?;
        match current {
            None => tracing::warn!(persona = persona.handle, "AI persona not created: a user already has this name"),
            Some(name) if name != persona.handle => rename(db, persona).await?,
            Some(_) => {}
        }
    }
    for id in RETIRED {
        retire(db, id).await?;
    }
    Ok(())
}

/// Takes a retired persona out of every group, each with « <name> a quitté la conversation », then marks
/// the account deleted (`user.updated`). Nothing to do once it is deleted, or when it never existed.
async fn retire(db: &PgPool, id: Uuid) -> AppResult<()> {
    let mut tx = events::begin(db).await?;
    let name: Option<String> = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1 AND deleted_at IS NULL FOR UPDATE")
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?;
    let Some(name) = name else {
        return Ok(());
    };
    let groups: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.conversation_id FROM members m JOIN conversations c ON c.id = m.conversation_id
         WHERE m.user_id = $1 AND c.kind = 'group' ORDER BY m.conversation_id",
    )
    .bind(id)
    .fetch_all(&mut *tx)
    .await?;
    for &conversation in &groups {
        crate::messages::insert_system_message(&mut tx, conversation, id, &crate::messages::left_body(&name)).await?;
        crate::conversations::leave_group(&mut tx, conversation, id).await?;
    }
    sqlx::query("UPDATE users SET deleted_at = now() WHERE id = $1").bind(id).execute(&mut *tx).await?;
    let user = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1")).bind(id).fetch_one(&mut *tx).await?;
    events::emit(&mut tx, None, EventType::UserUpdated, &serde_json::json!({ "user": user })).await?;
    tx.commit().await?;
    tracing::info!(persona = name, groups = groups.len(), "AI persona retired");
    Ok(())
}

/// A persona renamed in `PERSONAS` keeps its account (and its groups); the new name is announced
/// with `user.updated`. A name a human already holds leaves the old one, logged.
async fn rename(db: &PgPool, persona: &Persona) -> AppResult<()> {
    let mut tx = events::begin(db).await?;
    let updated = sqlx::query("UPDATE users SET display_name = $2 WHERE id = $1").bind(persona.id).bind(persona.handle).execute(&mut *tx).await;
    match updated {
        Err(e) if crate::db::is_unique_violation(&e) => {
            tx.rollback().await?;
            tracing::warn!(persona = persona.handle, "AI persona not renamed: a user already has this name");
            return Ok(());
        }
        Err(e) => return Err(e.into()),
        Ok(_) => {}
    }
    let user = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1")).bind(persona.id).fetch_one(&mut *tx).await?;
    events::emit(&mut tx, None, EventType::UserUpdated, &serde_json::json!({ "user": user })).await?;
    tx.commit().await?;
    tracing::info!(persona = persona.handle, "AI persona account renamed");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ids_and_handles_are_unique_and_ia_comes_first() {
        assert_eq!(PERSONAS[0].id, crate::dto::BOT_USER_ID);
        assert_eq!(PERSONAS[0].handle, crate::dto::BOT_HANDLE);
        assert!(PERSONAS[0].character.is_none());
        for (i, a) in PERSONAS.iter().enumerate() {
            assert!(a.handle.chars().all(|c| c.is_ascii_alphabetic()), "{} must be one ASCII word", a.handle);
            for b in &PERSONAS[i + 1..] {
                assert_ne!(a.id, b.id);
                assert_ne!(a.handle.to_lowercase(), b.handle.to_lowercase());
            }
        }
        assert_eq!(by_id(uuid!("00000000-0000-4000-8000-000000000007")).unwrap().handle, "venAIr");
        for retired in RETIRED {
            assert!(by_id(retired).is_none(), "a retired id is never reused");
        }
    }

    #[test]
    fn mentions_tell_personas_apart() {
        let handles = |body: &str| mentioned_in(body).iter().map(|p| p.handle).collect::<Vec<_>>();
        assert_eq!(handles("@venAIr ça va ?"), ["venAIr"]);
        assert_eq!(handles("@venair ça va ?"), ["venAIr"], "case does not matter");
        assert_eq!(handles("@ia ça va ?"), ["ia"]);
        assert_eq!(handles("salut @AIntiTang."), ["AIntiTang"]);
        assert_eq!(handles("@guardiolai puis @ia puis @guardiolAI"), ["guardiolAI", "ia"]);
        assert!(handles("@venAIrx bob@venair.fr").is_empty());
        assert!(handles("@iada").is_empty(), "a retired persona is no longer mentioned");
    }

    #[test]
    fn persona_names_are_reserved() {
        assert!(is_reserved_name("guardiolAI"));
        assert!(is_reserved_name("VENAIR"));
        assert!(is_reserved_name("ia"));
        assert!(is_reserved_name("IAda"), "former names stay reserved");
        assert!(!is_reserved_name("iadb"));
        assert!(!is_reserved_name("Léa"));
    }
}
