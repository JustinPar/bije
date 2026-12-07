# Messages vocaux, plan 1 : serveur et tour — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Le serveur accepte, stocke, sert (avec `Range`) et transcrit les messages vocaux (`kind = "voice"`), résume ceux de plus d'une minute, les donne à l'IA et aux notifications, et la tour fait tourner `whisper-server` derrière la porte existante (#14, plan 1 sur 2).

**Architecture:** Le fichier `.m4a` est vérifié par un petit lecteur de boîtes MP4 écrit à la main (`media/audio.rs`), puis stocké tel quel. Le JSON `voice` d'un message est calculé en SQL par une fonction `message_voice(kind, media_id, id)` ajoutée à `MESSAGE_COLUMNS` : chaque lecture de message (snapshot, historique, événements, `RETURNING`) le porte sans autre changement. La transcription est une file en base (`voice_transcripts`) vidée par une tâche de fond lancée depuis `main` ; elle appelle un `Transcriber` (trait, comme `AiProvider`) dont l'implémentation réelle parle à `whisper-server` par la porte Caddy de la tour.

**Tech Stack:** Rust (axum 0.8, sqlx 0.8 / Postgres, reqwest 0.12 avec `multipart`, tokio), whisper.cpp (`whisper-server`), Caddy, systemd, bash.

**Spec:** `docs/superpowers/specs/2026-10-12-voice-messages-design.md`

## Global Constraints

- Travailler dans le worktree de la branche (jamais dans le dossier principal `bijsender/` si un autre agent y travaille). Les PR visent `develop`.
- Migration : `server/migrations/0010_voice_messages.sql`. `0009` est réservé aux personnalités de l'IA (`docs/superpowers/specs/2026-10-12-ai-personas-design.md`) et n'existe pas encore : on prend `0010`. sqlx applique une migration manquante même si un numéro plus grand est déjà passé, donc `0009` pourra arriver après. Migration **additive** seulement (un binaire précédent doit démarrer dessus, `deploy/README.md`, « Migrations et retour arrière »).
- Format accepté : AAC (`mp4a`) dans un conteneur MP4, `audio/mp4`. Taille max **5 Mio** (`5 * 1024 * 1024`), durée max **305 000 ms** (5:05). Refus : `400 invalid_audio`, `400 audio_too_long`, `413 media_too_large`. Pas de ffmpeg sur alwaysdata, pas de réencodage.
- `POST /media` : champ `purpose=voice`. Réponse `{"id","width":0,"height":0,"size","mime":"audio/mp4","duration_ms"}` ; `duration_ms` vaut `null` pour une photo (champ ajouté partout).
- Message `voice` : `media_id` obligatoire, un vocal de l'auteur pas encore utilisé ; `body` vide (blanc accepté, enregistré `""`). `PATCH` → `400 not_editable`.
- `GET /media/{id}` (et `/thumb`) : `Accept-Ranges: bytes` pour tous les médias, `206` + `Content-Range: bytes a-b/len`, `416` + `Content-Range: bytes */len`. Audio expiré : `410 gone`.
- `MessageDto.voice` : `{"duration_ms":int,"status":"pending"|"done"|"failed","transcript":string|null,"summary":string|null,"audio_expired":bool}`, `null` pour les autres types et pour un vocal supprimé.
- Transcription : 4 essais au plus. Après un échec, prochain essai **1 min, 10 min, puis 1 h** plus tard ; après le 4ᵉ échec `failed` + `message.updated`. Bail (verrou) d'un essai en cours : `WHISPER_TIMEOUT_SECS + 60` s. Silence = succès avec `transcript = ""`. Résumé seulement si `duration_ms > 60 000` et transcription non vide ; échec du résumé → `done` sans `summary`. `edited_at` ne bouge jamais.
- Consigne du résumé : « deux phrases au plus, dans la langue du message », via `state.ai.complete` (le sémaphore `AI_CONCURRENCY` d'`OllamaProvider` est partagé avec `@ia` et le résumé des non-lus).
- Sans `WHISPER_URL` : les vocaux marchent, leur transcription est créée directement `failed`, aucun essai.
- Format de durée partout (push, IA, clients du plan 2) : `m:ss`, arrondi à la seconde la plus proche (`(ms + 500) / 1000`). 42 000 → `0:42`, 59 600 → `1:00`.
- Notification : `🎤 Message vocal (0:42)`. Contexte IA : `[vocal 0:42] transcription` ou `[vocal 0:42]`.
- `/health` gagne `"transcription": "ok" | "down" | "off"`, sans changer `status`.
- Réglages : `WHISPER_URL` (vide par défaut), `WHISPER_TIMEOUT_SECS` (300), `VOICE_AUDIO_RETENTION_DAYS` (vide ou 0 = garder pour toujours). `WHISPER_URL` passe par `AI_PROXY` et envoie `Authorization: Bearer AI_TOKEN`.
- Tour : whisper.cpp tag **`v1.9.5`**, compilé avec `-DBUILD_SHARED_LIBS=OFF`, modèle `ggml-large-v3-turbo-q5_0`, service `bije-whisper` sur `127.0.0.1:8178`, options `-t 16 -mc 0 -l auto --convert`. Porte : `POST /whisper/inference` → `/inference`, `GET /whisper/health` → `/health`, corps max **6 Mo** sur ce chemin (4 Mo ailleurs, inchangé).
- API par ajout seulement ; contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`) et `contract/fixtures/` mis à jour dans la même PR. `docs/fonctionnalites.md` est rempli par le plan 2 (spec, « Documentation ») : la PR du plan 1 le dit en une phrase (rien de visible sans client).
- Tests serveur : Postgres local joignable par `TEST_DATABASE_URL` (défaut `postgres://localhost/postgres`), puis `cd server && cargo test && cargo clippy --all-targets -- -D warnings`. Tests de déploiement : `deploy/tests/run.sh` (Caddy requis pour le test de la porte : `brew install caddy`).
- Fixture audio générée sur le Mac (`say`, `afconvert`, `ffmpeg` de Homebrew), commitée sous `server/tests/fixtures/`.
- Code, identifiants, commentaires et commits en anglais ; docs en français. Chaque commit se termine par :
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd
  ```

## Review Focus

- **Enregistrement d'un navigateur (MP4 fragmenté, durées à 0 dans `moov`)** : `MediaRecorder` de Chrome et Safari écrit des `moof`/`trun` ; on attend la bonne durée, pas un refus (tests tâches 2 et 3 avec `voice-2s-fragmented.m4a`).
- **Serveur redémarré pendant une transcription** : la ligne reste `pending` avec un bail ; elle doit repartir à l'expiration du bail, sans rester bloquée (test tâche 7, « reprise »).
- **Vocal supprimé pendant que sa transcription attend ou tourne** : aucun `message.updated` ne doit faire revenir de texte, la transcription est effacée (tests tâches 6 et 7).
- **`Range` hors normes** : `bytes=-0`, début au-delà de la fin, plusieurs plages, `bytes=5-2`, fichier vide : 416 ou fichier entier, jamais de panique sur une tranche (tests unitaires tâche 3).
- **Un média vocal utilisé ailleurs** : comme photo, comme avatar, ou dans deux messages ; tous refusés en 400 (tests tâche 6).

---

### Task 1: Schéma des vocaux et champ `MessageDto.voice`

**Files:**
- Create: `server/migrations/0010_voice_messages.sql`
- Modify: `server/src/dto.rs` (`VoiceDto`, `MessageDto.voice`, `MESSAGE_COLUMNS`)
- Modify: `server/tests/common/mod.rs` (helper `messages`)
- Create: `server/tests/voice_schema_test.rs`
- Modify: `contract/fixtures/message.json`, `messages_page.json`, `sync_events.json`, `sync_snapshot.json`

**Interfaces:**
- Produces: table `voice_transcripts(message_id, status, transcript, summary, attempts, next_attempt_at, updated_at)` ; colonnes `media.duration_ms INTEGER NULL`, `media.expired_at TIMESTAMPTZ NULL` ; `messages.kind` accepte `'voice'` ; fonction SQL `message_voice(TEXT, UUID, UUID) RETURNS JSONB`.
- Produces: `dto::VoiceDto { duration_ms: i64, status: String, transcript: Option<String>, summary: Option<String>, audio_expired: bool }` ; `MessageDto.voice: Option<sqlx::types::Json<VoiceDto>>` (JSON `voice`, toujours présent).
- Produces: `TestApp::messages(&self, s: &Session, conv: Uuid) -> Vec<serde_json::Value>` (historique complet, plus ancien d'abord).

- [ ] **Step 1: Écrire le test qui échoue**

Ajouter dans `server/tests/common/mod.rs`, dans `impl TestApp` (après `send_text`) :

```rust
    /// Every message of `conv` as `s` sees it (`GET /conversations/{id}/messages`), oldest first.
    pub async fn messages(&self, s: &Session, conv: uuid::Uuid) -> Vec<serde_json::Value> {
        let resp = self.auth_get(s, &format!("/conversations/{conv}/messages?before=1000000&limit=100")).send().await.unwrap();
        assert_eq!(resp.status(), 200, "history failed");
        let body: serde_json::Value = resp.json().await.unwrap();
        body["messages"].as_array().unwrap().clone()
    }
```

Créer `server/tests/voice_schema_test.rs` :

```rust
mod common;

use common::TestApp;
use serde_json::json;
use uuid::Uuid;

#[tokio::test]
async fn text_messages_carry_a_null_voice_field() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let sent = app.send_text(&alice, conv, "salut").await;
    assert!(sent.as_object().unwrap().contains_key("voice"), "voice is always present: {sent}");
    assert!(sent["voice"].is_null());
    assert!(app.messages(&alice, conv).await[0]["voice"].is_null());
}

#[tokio::test]
async fn message_voice_reads_the_media_and_the_transcript() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, duration_ms)
         VALUES ($1, $2, 'audio/mp4', 10, 0, 0, 'v.m4a', 'v.m4a', 42000)",
    )
    .bind(media).bind(alice.user_id).execute(&app.db).await.unwrap();
    let id = Uuid::new_v4();
    sqlx::query(
        "WITH s AS (UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $2 RETURNING last_seq)
         INSERT INTO messages (id, conversation_id, seq, author_id, kind, media_id)
         SELECT $1, $2, s.last_seq, $3, 'voice', $4 FROM s",
    )
    .bind(id).bind(conv).bind(alice.user_id).bind(media).execute(&app.db).await.unwrap();

    // No transcript row yet: pending.
    let voice = app.messages(&bob, conv).await[0]["voice"].clone();
    assert_eq!(voice, json!({"duration_ms": 42000, "status": "pending", "transcript": null, "summary": null, "audio_expired": false}));

    sqlx::query("INSERT INTO voice_transcripts (message_id, status, transcript, summary) VALUES ($1, 'done', 'salut', 'court')")
        .bind(id).execute(&app.db).await.unwrap();
    sqlx::query("UPDATE media SET expired_at = now() WHERE id = $1").bind(media).execute(&app.db).await.unwrap();
    let voice = app.messages(&bob, conv).await[0]["voice"].clone();
    assert_eq!(voice, json!({"duration_ms": 42000, "status": "done", "transcript": "salut", "summary": "court", "audio_expired": true}));
}

#[tokio::test]
async fn transcript_rows_follow_their_message() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let sent = app.send_text(&alice, conv, "salut").await;
    let id: Uuid = sent["id"].as_str().unwrap().parse().unwrap();
    sqlx::query("INSERT INTO voice_transcripts (message_id, status) VALUES ($1, 'pending')").bind(id).execute(&app.db).await.unwrap();
    let bad = sqlx::query("INSERT INTO voice_transcripts (message_id, status) VALUES ($1, 'weird')").bind(Uuid::new_v4()).execute(&app.db).await;
    assert!(bad.is_err(), "unknown status or message refused");
    sqlx::query("DELETE FROM conversations WHERE id = $1").bind(conv).execute(&app.db).await.unwrap();
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts").fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 0, "ON DELETE CASCADE");
}
```

- [ ] **Step 2: Lancer le test, il doit échouer**

Run: `cd server && cargo test --test voice_schema_test`
Expected: FAIL (`column "duration_ms" of relation "media" does not exist`, et `voice` absent).

- [ ] **Step 3: Migration**

`server/migrations/0010_voice_messages.sql` :

```sql
-- Voice messages (#14, docs/superpowers/specs/2026-10-12-voice-messages-design.md). 0009 is reserved
-- for the AI personas. Additive only: a rolled-back binary ignores the new columns, table and function,
-- and the apps read `kind` as a plain string (a voice message shows as an empty bubble there).
ALTER TABLE media
    ADD COLUMN duration_ms INTEGER NULL,   -- set for voice recordings only
    ADD COLUMN expired_at TIMESTAMPTZ NULL; -- the file was deleted by VOICE_AUDIO_RETENTION_DAYS

ALTER TABLE messages DROP CONSTRAINT messages_kind_check;
ALTER TABLE messages ADD CONSTRAINT messages_kind_check CHECK (kind IN ('text', 'image', 'system', 'voice'));

CREATE TABLE voice_transcripts (
    message_id UUID PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
    status TEXT NOT NULL CHECK (status IN ('pending', 'done', 'failed')),
    transcript TEXT,
    summary TEXT,
    attempts INTEGER NOT NULL DEFAULT 0,
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX voice_transcripts_due_idx ON voice_transcripts (next_attempt_at) WHERE status = 'pending';
CREATE INDEX media_voice_expiry_idx ON media (created_at) WHERE duration_ms IS NOT NULL AND expired_at IS NULL;

-- The `voice` object of MessageDto, NULL for any other message (and for a deleted voice message,
-- whose media_id is cleared). Called from MESSAGE_COLUMNS, so every message read carries it.
CREATE FUNCTION message_voice(msg_kind TEXT, msg_media_id UUID, msg_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'duration_ms', md.duration_ms,
        'status', COALESCE(vt.status, 'pending'),
        'transcript', vt.transcript,
        'summary', vt.summary,
        'audio_expired', md.expired_at IS NOT NULL)
    FROM media md
    LEFT JOIN voice_transcripts vt ON vt.message_id = msg_id
    WHERE msg_kind = 'voice' AND md.id = msg_media_id
$$;
```

- [ ] **Step 4: DTO**

Dans `server/src/dto.rs`, ajouter après `MessageDto` :

```rust
/// The voice part of a `voice` message (#14), built by the SQL function `message_voice`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct VoiceDto {
    pub duration_ms: i64,
    /// `pending`, `done` or `failed`.
    pub status: String,
    /// Empty when no speech was detected; null until `done`.
    pub transcript: Option<String>,
    /// Only for recordings over a minute, when the AI made one.
    pub summary: Option<String>,
    /// The file was deleted (`VOICE_AUDIO_RETENTION_DAYS`): `GET /media/{id}` answers 410.
    pub audio_expired: bool,
}
```

Dans `MessageDto`, ajouter en dernier champ :

```rust
    /// Set for `voice` messages only (null otherwise, and once deleted).
    pub voice: Option<sqlx::types::Json<VoiceDto>>,
```

Et remplacer `MESSAGE_COLUMNS` :

```rust
pub const MESSAGE_COLUMNS: &str = "id, conversation_id, seq, author_id, kind, body, media_id, reply_to_id, client_id, created_at, \
     edited_at, deleted_at, message_voice(kind, media_id, id) AS voice";
```

(Toutes les requêtes qui l'utilisent lisent `messages` ou une sous-requête `SELECT *` / `m.*` de `messages` : `messages.rs` `load_message`, `find_by_client_id`, `post_message`, `insert_system_message`, `edit`, `delete`, `history` ; `sync.rs` `conversations_data`. Les colonnes `kind`, `media_id`, `id` y sont toujours non ambiguës.)

- [ ] **Step 5: Fixtures du contrat**

Le serveur envoie maintenant `voice` dans chaque message : l'ajouter aux exemples, juste après `deleted_at`.

```bash
perl -0pi -e 's/("deleted_at":\s*(?:null|"[^"]*"))/$1,"voice":null/g' \
  contract/fixtures/message.json contract/fixtures/messages_page.json \
  contract/fixtures/sync_events.json contract/fixtures/sync_snapshot.json
grep -c '"voice":null' contract/fixtures/{message,messages_page,sync_events,sync_snapshot}.json
```

Expected: `1`, `1`, `2`, `3`. Dans `messages_page.json` (indenté), remettre en forme à la main : `"deleted_at": null,` puis `"voice": null` sur sa propre ligne, même indentation.

- [ ] **Step 6: Lancer les tests**

Run: `cd server && cargo test --test voice_schema_test && cargo test`
Expected: PASS (dont `contract_test`).

- [ ] **Step 7: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/migrations/0010_voice_messages.sql server/src/dto.rs server/tests/common/mod.rs server/tests/voice_schema_test.rs contract/fixtures
git commit -m "feat(server): voice message schema and MessageDto.voice (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 2: Lecture des fichiers `.m4a` (durée, AAC) et fixture de test

Choix : pas de crate. `mp4` (alfg) n'est plus maintenu et lit tout le fichier en structures ; `mp4parse` (Mozilla) est solide mais son API (tables d'échantillons, `fallible_collections`, `bitreader`) est bien plus large que le besoin. Il nous faut une dizaine de boîtes (`ftyp`, `moov`, `mvhd`, `trak`, `tkhd`, `mdia`, `mdhd`, `hdlr`, `minf`, `stbl`, `stsd`, `mvex`/`trex`, `moof`/`traf`/`tfhd`/`trun`, `mdat`) : environ 150 lignes, chaque lecture bornée, testées sur un vrai fichier et sur un fichier fragmenté comme ceux des navigateurs. Ce code a été essayé sur les deux fixtures avant d'écrire ce plan.

**Files:**
- Create: `server/tests/fixtures/voice-2s.m4a`, `server/tests/fixtures/voice-2s-fragmented.m4a`
- Create: `server/src/media/audio.rs`
- Modify: `server/src/media/mod.rs` (`pub mod audio;`)

**Interfaces:**
- Produces: `media::audio::{MAX_VOICE_BYTES: usize = 5 * 1024 * 1024, MAX_VOICE_MS: u64 = 305_000, AUDIO_MIME: &str = "audio/mp4"}` ; `enum AudioError { Invalid, TooLong }` ; `fn probe_m4a(bytes: &[u8]) -> Result<u64, AudioError>` (durée en ms) ; `fn format_duration(ms: i64) -> String` (`m:ss`).

- [ ] **Step 1: Générer les fixtures**

```bash
cd server/tests/fixtures
say -v Thomas -o "${TMPDIR:-/tmp}/bije-voice.aiff" "Bonjour, ceci est un test." || say -o "${TMPDIR:-/tmp}/bije-voice.aiff" "Bonjour, ceci est un test."
afconvert -f m4af -d aac@44100 -b 48000 -c 1 "${TMPDIR:-/tmp}/bije-voice.aiff" voice-2s.m4a
# Same audio as a fragmented MP4 (moov durations at 0, samples in moof/trun), like MediaRecorder in a browser.
ffmpeg -loglevel error -y -i voice-2s.m4a -c copy -movflags frag_keyframe+empty_moov+default_base_moof voice-2s-fragmented.m4a
afinfo voice-2s.m4a | grep -E "duration|Data format"
ls -l voice-2s*.m4a
cd ../../..
```

Expected : environ 2,2 s, `1 ch, 44100 Hz, aac`, deux fichiers d'environ 15-17 Ko.

- [ ] **Step 2: Écrire les tests qui échouent**

Créer `server/src/media/audio.rs` avec seulement les tests (le module ne compile pas encore) :

```rust
#[cfg(test)]
mod tests {
    use super::*;

    const VOICE: &[u8] = include_bytes!("../../tests/fixtures/voice-2s.m4a");
    const FRAGMENTED: &[u8] = include_bytes!("../../tests/fixtures/voice-2s-fragmented.m4a");

    /// Sets the duration of `mvhd` and `mdhd` (version 0 in the fixture) to `secs`.
    fn with_duration_secs(bytes: &[u8], secs: u32) -> Vec<u8> {
        let mut out = bytes.to_vec();
        for kind in [b"mvhd", b"mdhd"] {
            let payload = out.windows(4).position(|w| w == kind).unwrap() + 4;
            assert_eq!(out[payload], 0, "fixture boxes are version 0");
            let scale = u32::from_be_bytes(out[payload + 12..payload + 16].try_into().unwrap());
            out[payload + 16..payload + 20].copy_from_slice(&(scale * secs).to_be_bytes());
        }
        out
    }

    fn replace_first(bytes: &[u8], from: &[u8; 4], to: &[u8; 4]) -> Vec<u8> {
        let mut out = bytes.to_vec();
        let at = out.windows(4).position(|w| w == from).unwrap();
        out[at..at + 4].copy_from_slice(to);
        out
    }

    #[test]
    fn reads_the_duration_of_a_plain_m4a() {
        let ms = probe_m4a(VOICE).unwrap();
        assert!((1500..=3000).contains(&ms), "{ms}");
    }

    #[test]
    fn reads_the_duration_of_a_fragmented_m4a_from_its_samples() {
        let plain = probe_m4a(VOICE).unwrap();
        let fragmented = probe_m4a(FRAGMENTED).unwrap();
        assert!(plain.abs_diff(fragmented) <= 100, "{plain} vs {fragmented}");
    }

    #[test]
    fn five_minutes_five_is_the_limit() {
        assert_eq!(probe_m4a(&with_duration_secs(VOICE, 305)), Ok(305_000));
        assert_eq!(probe_m4a(&with_duration_secs(VOICE, 306)), Err(AudioError::TooLong));
    }

    #[test]
    fn rejects_what_is_not_aac_in_mp4() {
        assert_eq!(probe_m4a(b""), Err(AudioError::Invalid));
        assert_eq!(probe_m4a(b"hello, I am a text file"), Err(AudioError::Invalid));
        assert_eq!(probe_m4a(b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR"), Err(AudioError::Invalid));
        assert_eq!(probe_m4a(&replace_first(VOICE, b"soun", b"vide")), Err(AudioError::Invalid), "not a sound track");
        assert_eq!(probe_m4a(&replace_first(VOICE, b"mp4a", b"Opus")), Err(AudioError::Invalid), "not AAC");
        assert_eq!(probe_m4a(&replace_first(VOICE, b"ftyp", b"free")), Err(AudioError::Invalid), "no ftyp first");
        assert_eq!(probe_m4a(&with_duration_secs(VOICE, 0)), Err(AudioError::Invalid), "zero length");
    }

    #[test]
    fn truncated_files_are_invalid_never_a_panic() {
        for n in 0..VOICE.len() {
            assert_eq!(probe_m4a(&VOICE[..n]), Err(AudioError::Invalid), "cut at {n}");
        }
        // The fragmented file ends with `mfra` after `mdat`: a cut exactly before it leaves a valid
        // file. Only « never a panic » holds for every cut.
        for n in 0..FRAGMENTED.len() {
            let _ = probe_m4a(&FRAGMENTED[..n]);
        }
    }

    #[test]
    fn durations_are_minutes_and_rounded_seconds() {
        assert_eq!(format_duration(0), "0:00");
        assert_eq!(format_duration(499), "0:00");
        assert_eq!(format_duration(500), "0:01");
        assert_eq!(format_duration(42_000), "0:42");
        assert_eq!(format_duration(59_600), "1:00");
        assert_eq!(format_duration(305_000), "5:05");
        assert_eq!(format_duration(-5), "0:00");
    }
}
```

Ajouter `pub mod audio;` en tête de `server/src/media/mod.rs` (avant `pub mod process;`).

Le fichier simple finit par `mdat` : toute coupe tombe dans une boîte (taille annoncée > reste du fichier) ou laisse un fichier sans `mdat`, donc `Invalid` à coup sûr.

- [ ] **Step 3: Lancer, ça doit échouer**

Run: `cd server && cargo test --lib media::audio`
Expected: FAIL à la compilation (`probe_m4a` introuvable).

- [ ] **Step 4: Implémentation**

Mettre en tête de `server/src/media/audio.rs` (au-dessus du module de tests) :

```rust
//! Checks that an upload is an AAC sound track in an MP4 container (`.m4a`) and reads its duration.
//! Hand-written box reader (ISO/IEC 14496-12): only the boxes Bije needs, every read bounds-checked.
//! No decoding and no re-encoding: the file is stored as uploaded.

/// 5 MiB: 5 minutes at 48 kbit/s is about 1.8 MB.
pub const MAX_VOICE_BYTES: usize = 5 * 1024 * 1024;
/// 5:05, a margin for how the apps round their 5:00 limit.
pub const MAX_VOICE_MS: u64 = 305_000;
pub const AUDIO_MIME: &str = "audio/mp4";

#[derive(Debug, PartialEq, Eq)]
pub enum AudioError {
    /// Not an MP4 with an AAC (`mp4a`) sound track, truncated, or zero length.
    Invalid,
    /// Longer than `MAX_VOICE_MS`.
    TooLong,
}

/// `m:ss`, rounded to the nearest second. The apps use the same rule.
pub fn format_duration(ms: i64) -> String {
    let secs = (ms.max(0) + 500) / 1000;
    format!("{}:{:02}", secs / 60, secs % 60)
}

type Boxes<'a> = Vec<([u8; 4], &'a [u8])>;

fn be_u32(b: &[u8], at: usize) -> Result<u32, AudioError> {
    b.get(at..at + 4).map(|s| u32::from_be_bytes(s.try_into().unwrap())).ok_or(AudioError::Invalid)
}

fn be_u64(b: &[u8], at: usize) -> Result<u64, AudioError> {
    b.get(at..at + 8).map(|s| u64::from_be_bytes(s.try_into().unwrap())).ok_or(AudioError::Invalid)
}

/// The boxes directly inside `data`, as (type, payload without the header). A box announcing more
/// bytes than are left makes the whole file invalid.
fn children(data: &[u8]) -> Result<Boxes<'_>, AudioError> {
    let mut out = Vec::new();
    let mut at = 0usize;
    while at < data.len() {
        let size32 = be_u32(data, at)?;
        let kind: [u8; 4] = data.get(at + 4..at + 8).ok_or(AudioError::Invalid)?.try_into().unwrap();
        let (header, size) = match size32 {
            0 => (8usize, (data.len() - at) as u64),
            1 => (16usize, be_u64(data, at + 8)?),
            n => (8usize, n as u64),
        };
        let size = usize::try_from(size).map_err(|_| AudioError::Invalid)?;
        if size < header || at.checked_add(size).is_none_or(|end| end > data.len()) {
            return Err(AudioError::Invalid);
        }
        out.push((kind, &data[at + header..at + size]));
        at += size;
    }
    Ok(out)
}

fn find<'a>(boxes: &Boxes<'a>, kind: &[u8; 4]) -> Option<&'a [u8]> {
    boxes.iter().find(|(k, _)| k == kind).map(|(_, p)| *p)
}

fn child<'a>(parent: &'a [u8], kind: &[u8; 4]) -> Result<&'a [u8], AudioError> {
    find(&children(parent)?, kind).ok_or(AudioError::Invalid)
}

/// (timescale, duration) of an `mvhd` or `mdhd` payload (full box, version 0 or 1).
fn header_time(payload: &[u8]) -> Result<(u32, u64), AudioError> {
    match payload.first() {
        Some(0) => Ok((be_u32(payload, 12)?, be_u32(payload, 16)? as u64)),
        Some(1) => Ok((be_u32(payload, 20)?, be_u64(payload, 24)?)),
        _ => Err(AudioError::Invalid),
    }
}

struct SoundTrack {
    id: u32,
    timescale: u32,
    duration: u64,
}

/// The track when it is sound (`hdlr` = `soun`) coded as AAC (`stsd` first entry `mp4a`).
fn sound_track(trak: &[u8]) -> Result<Option<SoundTrack>, AudioError> {
    let tkhd = child(trak, b"tkhd")?;
    let id = match tkhd.first() {
        Some(0) => be_u32(tkhd, 12)?,
        Some(1) => be_u32(tkhd, 20)?,
        _ => return Err(AudioError::Invalid),
    };
    let mdia = child(trak, b"mdia")?;
    let hdlr = child(mdia, b"hdlr")?;
    if hdlr.get(8..12) != Some(b"soun") {
        return Ok(None);
    }
    let stsd = child(child(child(mdia, b"minf")?, b"stbl")?, b"stsd")?;
    // stsd: version/flags (4), entry_count (4), then the first sample entry box (size 4, type 4).
    if be_u32(stsd, 4)? == 0 || stsd.get(12..16) != Some(b"mp4a") {
        return Ok(None);
    }
    let (timescale, duration) = header_time(child(mdia, b"mdhd")?)?;
    Ok(Some(SoundTrack { id, timescale, duration }))
}

/// Sum of the sample durations of `track_id` over every `moof` (fragmented MP4, as written by
/// `MediaRecorder` in browsers), in the track's timescale.
fn fragmented_duration(top: &Boxes<'_>, track_id: u32, trex_default: u32) -> Result<u64, AudioError> {
    let mut total = 0u64;
    for (_, moof) in top.iter().filter(|(k, _)| k == b"moof") {
        for (_, traf) in children(moof)?.iter().filter(|(k, _)| k == b"traf") {
            let parts = children(traf)?;
            let tfhd = find(&parts, b"tfhd").ok_or(AudioError::Invalid)?;
            let flags = be_u32(tfhd, 0)? & 0x00FF_FFFF;
            if be_u32(tfhd, 4)? != track_id {
                continue;
            }
            // Optional fields after track_ID, in order: base data offset (8), sample description index (4),
            // default sample duration (4).
            let mut at = 8;
            if flags & 0x01 != 0 {
                at += 8;
            }
            if flags & 0x02 != 0 {
                at += 4;
            }
            let default_duration = if flags & 0x08 != 0 { be_u32(tfhd, at)? } else { trex_default };
            for (_, trun) in parts.iter().filter(|(k, _)| k == b"trun") {
                let flags = be_u32(trun, 0)? & 0x00FF_FFFF;
                let count = be_u32(trun, 4)? as usize;
                let mut at = 8;
                if flags & 0x001 != 0 {
                    at += 4; // data offset
                }
                if flags & 0x004 != 0 {
                    at += 4; // first sample flags
                }
                if flags & 0x100 == 0 {
                    total += default_duration as u64 * count as u64;
                    continue;
                }
                // Per sample, in order and when present: duration, size, flags, composition offset.
                let per_sample = [0x100, 0x200, 0x400, 0x800].iter().filter(|f| flags & **f != 0).count() * 4;
                for i in 0..count {
                    total += be_u32(trun, at + i * per_sample)? as u64;
                }
            }
        }
    }
    Ok(total)
}

/// Duration in milliseconds of an AAC-in-MP4 file, or why it is refused.
pub fn probe_m4a(bytes: &[u8]) -> Result<u64, AudioError> {
    let top = children(bytes)?;
    if top.first().map(|(k, _)| k) != Some(b"ftyp") || find(&top, b"mdat").is_none() {
        return Err(AudioError::Invalid);
    }
    let moov = children(find(&top, b"moov").ok_or(AudioError::Invalid)?)?;
    let mut track = None;
    for (_, trak) in moov.iter().filter(|(k, _)| k == b"trak") {
        if let Some(t) = sound_track(trak)? {
            track = Some(t);
            break;
        }
    }
    let track = track.ok_or(AudioError::Invalid)?;
    let (movie_scale, movie_duration) = header_time(find(&moov, b"mvhd").ok_or(AudioError::Invalid)?)?;
    let (scale, duration) = if track.duration > 0 {
        (track.timescale, track.duration)
    } else if movie_duration > 0 {
        (movie_scale, movie_duration)
    } else {
        let trex_default = match find(&moov, b"mvex") {
            Some(mvex) => children(mvex)?
                .iter()
                .filter(|(k, _)| k == b"trex")
                .find(|(_, t)| be_u32(t, 4).ok() == Some(track.id))
                .map(|(_, t)| be_u32(t, 12))
                .transpose()?
                .unwrap_or(0),
            None => 0,
        };
        (track.timescale, fragmented_duration(&top, track.id, trex_default)?)
    };
    if scale == 0 || duration == 0 {
        return Err(AudioError::Invalid);
    }
    let ms = duration.saturating_mul(1000) / scale as u64;
    if ms > MAX_VOICE_MS {
        return Err(AudioError::TooLong);
    }
    Ok(ms)
}
```

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test --lib media::audio`
Expected: PASS (6 tests).

- [ ] **Step 6: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/tests/fixtures/voice-2s.m4a server/tests/fixtures/voice-2s-fragmented.m4a server/src/media/audio.rs server/src/media/mod.rs
git commit -m "feat(server): read AAC duration from m4a files, plain or fragmented (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 3: `POST /media` `purpose=voice`, `Range`, `410`

**Files:**
- Modify: `server/src/error.rs` (`InvalidAudio`, `AudioTooLong`, `Gone`)
- Modify: `server/src/media/mod.rs` (`voice_key`)
- Modify: `server/src/media/routes.rs` (`UploadResp.duration_ms`, `upload`, `upload_image`, `upload_voice`, `authorize`, `parse_range`, `serve`, `get_full`, `get_thumb`)
- Modify: `server/tests/common/mod.rs` (`VOICE_M4A`, `upload_voice`)
- Create: `server/tests/voice_media_test.rs`
- Modify: `contract/fixtures/upload.json`

**Interfaces:**
- Consumes: `media::audio::{probe_m4a, AudioError, MAX_VOICE_BYTES, AUDIO_MIME}` (tâche 2), `media.duration_ms`, `media.expired_at` (tâche 1).
- Produces: `ErrorCode::{InvalidAudio, AudioTooLong, Gone}` (JSON `invalid_audio`, `audio_too_long`, `gone`) ; `media::voice_key(id: Uuid) -> String` (`ab/cd/<uuid>.m4a`) ; `UploadResp.duration_ms: Option<u64>` ; `media::routes::{ByteRange, parse_range(header: Option<&str>, len: u64) -> ByteRange}`.
- Produces (tests): `common::VOICE_M4A: &[u8]`, `TestApp::upload_voice(&self, s: &Session) -> serde_json::Value`.
- Un vocal est stocké avec `thumb_path = path` (même clé) : la suppression de compte et `delete-probe-user.sh`, qui effacent `path` et `thumb_path`, marchent sans changement.

- [ ] **Step 1: Helpers de test**

Dans `server/tests/common/mod.rs`, au niveau du module (après `BOT_ID`) :

```rust
/// The 2-second test recording (AAC in MP4), see server/tests/fixtures/.
pub const VOICE_M4A: &[u8] = include_bytes!("../fixtures/voice-2s.m4a");
```

Dans `impl TestApp` :

```rust
    /// Uploads `VOICE_M4A` as a voice recording (`purpose=voice`); returns the 201 body.
    pub async fn upload_voice(&self, s: &Session) -> serde_json::Value {
        let part = reqwest::multipart::Part::bytes(VOICE_M4A.to_vec()).file_name("vocal.m4a").mime_str("audio/mp4").unwrap();
        let form = reqwest::multipart::Form::new().text("purpose", "voice").part("file", part);
        let resp = self.auth_post(s, "/media").multipart(form).send().await.unwrap();
        assert_eq!(resp.status(), 201, "upload_voice failed");
        resp.json().await.unwrap()
    }
```

- [ ] **Step 2: Écrire les tests qui échouent**

`server/tests/voice_media_test.rs` :

```rust
mod common;

use common::{assert_error, Session, TestApp, VOICE_M4A};
use uuid::Uuid;

const FRAGMENTED: &[u8] = include_bytes!("fixtures/voice-2s-fragmented.m4a");

async fn upload(app: &TestApp, s: &Session, bytes: Vec<u8>, purpose: &str) -> reqwest::Response {
    let part = reqwest::multipart::Part::bytes(bytes).file_name("vocal.m4a").mime_str("audio/mp4").unwrap();
    // `purpose` after `file`: the order of the parts must not matter.
    let form = reqwest::multipart::Form::new().part("file", part).text("purpose", purpose.to_string());
    app.auth_post(s, "/media").multipart(form).send().await.unwrap()
}

/// Same helper as the unit tests: rewrites the mvhd and mdhd durations (version 0 boxes).
fn with_duration_secs(bytes: &[u8], secs: u32) -> Vec<u8> {
    let mut out = bytes.to_vec();
    for kind in [b"mvhd", b"mdhd"] {
        let payload = out.windows(4).position(|w| w == kind).unwrap() + 4;
        let scale = u32::from_be_bytes(out[payload + 12..payload + 16].try_into().unwrap());
        out[payload + 16..payload + 20].copy_from_slice(&(scale * secs).to_be_bytes());
    }
    out
}

#[tokio::test]
async fn voice_upload_is_stored_as_is_and_served_as_audio() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let body = app.upload_voice(&alice).await;
    assert_eq!(body["mime"], "audio/mp4");
    assert_eq!(body["width"], 0);
    assert_eq!(body["height"], 0);
    assert_eq!(body["size"], VOICE_M4A.len() as i64);
    let duration = body["duration_ms"].as_i64().unwrap();
    assert!((1500..=3000).contains(&duration), "{duration}");
    let id = body["id"].as_str().unwrap();

    let resp = app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "audio/mp4");
    assert_eq!(resp.headers()["accept-ranges"], "bytes");
    assert_eq!(&resp.bytes().await.unwrap()[..], VOICE_M4A, "never re-encoded");

    let (path, thumb, stored): (String, String, Option<i32>) = sqlx::query_as("SELECT path, thumb_path, duration_ms FROM media WHERE id = $1")
        .bind(Uuid::parse_str(id).unwrap()).fetch_one(&app.db).await.unwrap();
    assert!(path.ends_with(".m4a"));
    assert_eq!(thumb, path, "no thumbnail: same key");
    assert_eq!(stored, Some(duration as i32));
}

#[tokio::test]
async fn browser_recordings_in_fragmented_mp4_are_accepted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = upload(&app, &alice, FRAGMENTED.to_vec(), "voice").await;
    assert_eq!(resp.status(), 201);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!((1500..=3000).contains(&body["duration_ms"].as_i64().unwrap()));
}

#[tokio::test]
async fn ranges_give_206_and_416() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let id = app.upload_voice(&alice).await["id"].as_str().unwrap().to_string();
    let len = VOICE_M4A.len();

    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=0-99").send().await.unwrap();
    assert_eq!(resp.status(), 206);
    assert_eq!(resp.headers()["content-range"], format!("bytes 0-99/{len}").as_str());
    assert_eq!(resp.headers()["content-type"], "audio/mp4");
    assert_eq!(&resp.bytes().await.unwrap()[..], &VOICE_M4A[..100]);

    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=-10").send().await.unwrap();
    assert_eq!(resp.status(), 206);
    assert_eq!(&resp.bytes().await.unwrap()[..], &VOICE_M4A[len - 10..]);

    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", format!("bytes={len}-")).send().await.unwrap();
    assert_eq!(resp.status(), 416);
    assert_eq!(resp.headers()["content-range"], format!("bytes */{len}").as_str());

    // Several ranges: the whole file, as RFC 9110 allows.
    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=0-1,5-6").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.bytes().await.unwrap().len(), len);
}

#[tokio::test]
async fn photos_also_answer_ranges() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let png = {
        let img = image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(20, 20, image::Rgb([1, 2, 3])));
        let mut out = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).unwrap();
        out
    };
    let part = reqwest::multipart::Part::bytes(png).file_name("p.png").mime_str("image/png").unwrap();
    let body: serde_json::Value = app.auth_post(&alice, "/media").multipart(reqwest::multipart::Form::new().part("file", part))
        .send().await.unwrap().json().await.unwrap();
    assert!(body["duration_ms"].is_null(), "present and null for photos: {body}");
    let id = body["id"].as_str().unwrap();
    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=0-1").send().await.unwrap();
    assert_eq!(resp.status(), 206);
    assert_eq!(resp.headers()["content-type"], "image/jpeg");
    assert_eq!(&resp.bytes().await.unwrap()[..], &[0xFF, 0xD8]);
}

#[tokio::test]
async fn invalid_long_and_large_recordings_are_refused() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_error(upload(&app, &alice, b"just text renamed .m4a".to_vec(), "voice").await, 400, "invalid_audio").await;
    assert_error(upload(&app, &alice, with_duration_secs(VOICE_M4A, 306), "voice").await, 400, "audio_too_long").await;
    assert_eq!(upload(&app, &alice, with_duration_secs(VOICE_M4A, 300), "voice").await.status(), 201);
    assert_error(upload(&app, &alice, vec![0u8; 5 * 1024 * 1024 + 1], "voice").await, 413, "media_too_large").await;
    assert_error(upload(&app, &alice, VOICE_M4A.to_vec(), "podcast").await, 400, "bad_request").await;
    // An m4a sent as a photo is still refused by the image decoder.
    assert_error(upload(&app, &alice, VOICE_M4A.to_vec(), "message").await, 400, "media_invalid").await;
}

#[tokio::test]
async fn expired_audio_answers_410() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let id = app.upload_voice(&alice).await["id"].as_str().unwrap().to_string();
    sqlx::query("UPDATE media SET expired_at = now() WHERE id = $1").bind(Uuid::parse_str(&id).unwrap()).execute(&app.db).await.unwrap();
    assert_error(app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap(), 410, "gone").await;
}

#[tokio::test]
async fn strangers_cannot_listen() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let eve = app.register("Eve").await;
    let id = app.upload_voice(&alice).await["id"].as_str().unwrap().to_string();
    assert_error(app.auth_get(&eve, &format!("/media/{id}")).send().await.unwrap(), 403, "not_member").await;
}
```

Et dans `server/src/media/routes.rs`, un module de tests unitaires en bas du fichier :

```rust
#[cfg(test)]
mod tests {
    use super::{parse_range, ByteRange};

    #[test]
    fn single_ranges() {
        assert_eq!(parse_range(None, 1000), ByteRange::Full);
        assert_eq!(parse_range(Some("bytes=0-99"), 1000), ByteRange::Partial { start: 0, end: 99 });
        assert_eq!(parse_range(Some("bytes=900-"), 1000), ByteRange::Partial { start: 900, end: 999 });
        assert_eq!(parse_range(Some("bytes=-100"), 1000), ByteRange::Partial { start: 900, end: 999 });
        assert_eq!(parse_range(Some("bytes=-2000"), 1000), ByteRange::Partial { start: 0, end: 999 });
        assert_eq!(parse_range(Some("bytes=0-5000"), 1000), ByteRange::Partial { start: 0, end: 999 });
        assert_eq!(parse_range(Some(" bytes=0-0 "), 1000), ByteRange::Partial { start: 0, end: 0 });
    }

    #[test]
    fn unsatisfiable_ranges() {
        assert_eq!(parse_range(Some("bytes=1000-"), 1000), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=1000-1001"), 1000), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=-0"), 1000), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=0-"), 0), ByteRange::Unsatisfiable);
        assert_eq!(parse_range(Some("bytes=-5"), 0), ByteRange::Unsatisfiable);
    }

    #[test]
    fn malformed_or_multiple_ranges_are_ignored() {
        for h in ["bytes=5-2", "bytes=0-1,5-6", "items=0-1", "bytes=abc", "bytes=", "bytes=-", "bytes=x-5", "bytes=0-y"] {
            assert_eq!(parse_range(Some(h), 1000), ByteRange::Full, "{h}");
        }
    }
}
```

- [ ] **Step 3: Lancer, ça doit échouer**

Run: `cd server && cargo test --test voice_media_test`
Expected: FAIL (compilation de `parse_range` ou `400 bad_request` sur `purpose=voice`).

- [ ] **Step 4: Codes d'erreur**

Dans `server/src/error.rs`, ajouter à `ErrorCode` (avant `NotFound`) : `InvalidAudio, AudioTooLong, NotEditable, Gone,` — `NotEditable` sert à la tâche 6, l'ajouter maintenant évite de retoucher le `match`. Dans `status()` :

```rust
            InvalidInvite | BadRequest | MediaInvalid | InvalidAudio | AudioTooLong | NotEditable => StatusCode::BAD_REQUEST,
            Gone => StatusCode::GONE,
```

Dans les tests de `error.rs`, `codes_serialize_snake_case` gagne :

```rust
        assert_eq!(serde_json::to_string(&ErrorCode::AudioTooLong).unwrap(), "\"audio_too_long\"");
        assert_eq!(AppError::new(ErrorCode::Gone, "").status(), StatusCode::GONE);
```

- [ ] **Step 5: Clé de stockage**

Dans `server/src/media/mod.rs`, après `storage_keys` :

```rust
/// `ab/cd/<uuid>.m4a`: a voice recording, stored as uploaded. No thumbnail: `thumb_path` holds the
/// same key, so the cleanups that delete `path` and `thumb_path` need no special case.
pub fn voice_key(id: Uuid) -> String {
    let s = id.simple().to_string();
    format!("{}/{}/{id}.m4a", &s[0..2], &s[2..4])
}
```

Et dans ses tests, `keys_fan_out_on_uuid_prefix` gagne `assert_eq!(voice_key(id), format!("ab/cd/{id}.m4a"));`.

- [ ] **Step 6: Routes**

Dans `server/src/media/routes.rs` :

Imports :

```rust
use axum::{
    extract::{Multipart, Path, State},
    http::{header, HeaderMap, HeaderValue, StatusCode},
    response::{IntoResponse, Response},
    Json,
};
use serde::Serialize;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    error::{AppError, AppResult, ErrorCode},
    media::{
        audio::{probe_m4a, AudioError, AUDIO_MIME, MAX_VOICE_BYTES},
        process::{process_image, ProcessError, Purpose},
        storage_keys, voice_key,
    },
    state::AppState,
};
```

`UploadResp` gagne le champ :

```rust
    /// Voice recordings only (`purpose=voice`), null for images.
    pub duration_ms: Option<u64>,
```

Remplacer `upload` par :

```rust
/// What `purpose` asks for: an image (message photo or avatar) or a voice recording.
enum UploadKind {
    Image(Purpose),
    Voice,
}

fn parse_kind(text: &str) -> AppResult<UploadKind> {
    match text.trim() {
        "voice" => Ok(UploadKind::Voice),
        other => Purpose::parse(other)
            .map(UploadKind::Image)
            .ok_or_else(|| AppError::bad_request("purpose must be message, avatar or voice")),
    }
}

pub async fn upload(State(state): State<AppState>, auth: AuthUser, mut multipart: Multipart) -> AppResult<(StatusCode, Json<UploadResp>)> {
    let mut file: Option<Vec<u8>> = None;
    let mut kind = UploadKind::Image(Purpose::Message);
    while let Some(mut field) = multipart.next_field().await.map_err(multipart_error)? {
        match field.name() {
            Some("file") => {
                let mut buf = Vec::new();
                while let Some(chunk) = field.chunk().await.map_err(multipart_error)? {
                    if buf.len() + chunk.len() > MAX_UPLOAD_BYTES {
                        return Err(too_large());
                    }
                    buf.extend_from_slice(&chunk);
                }
                file = Some(buf);
            }
            Some("purpose") => {
                let text = field.text().await.map_err(multipart_error)?;
                kind = parse_kind(&text)?;
            }
            _ => {}
        }
    }
    let bytes = file.ok_or_else(|| AppError::bad_request("missing `file` part"))?;
    match kind {
        UploadKind::Image(purpose) => upload_image(&state, auth.user_id, bytes, purpose).await,
        UploadKind::Voice => upload_voice(&state, auth.user_id, bytes).await,
    }
}

async fn upload_image(state: &AppState, owner: Uuid, bytes: Vec<u8>, purpose: Purpose) -> AppResult<(StatusCode, Json<UploadResp>)> {
    // CPU-bound: keep it off the async workers.
    let processed = tokio::task::spawn_blocking(move || process_image(&bytes, purpose))
        .await
        .map_err(AppError::internal)?
        .map_err(|e| match e {
            ProcessError::Unsupported => AppError::new(ErrorCode::MediaInvalid, "only JPEG and PNG are accepted"),
            ProcessError::Invalid => AppError::new(ErrorCode::MediaInvalid, "image could not be decoded"),
        })?;

    let id = Uuid::new_v4();
    let (full_key, thumb_key) = storage_keys(id);
    let size = processed.full.len() as i64;
    state.media.put(&full_key, processed.full).await.map_err(AppError::internal)?;
    state.media.put(&thumb_key, processed.thumb).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path)
         VALUES ($1, $2, 'image/jpeg', $3, $4, $5, $6, $7)",
    )
    .bind(id)
    .bind(owner)
    .bind(size)
    .bind(processed.width as i32)
    .bind(processed.height as i32)
    .bind(&full_key)
    .bind(&thumb_key)
    .execute(&state.db)
    .await?;
    let resp = UploadResp { id, width: processed.width, height: processed.height, size, mime: "image/jpeg", duration_ms: None };
    Ok((StatusCode::CREATED, Json(resp)))
}

/// Checks the recording (AAC in MP4, at most 5:05 and 5 MiB) and stores it as uploaded.
async fn upload_voice(state: &AppState, owner: Uuid, bytes: Vec<u8>) -> AppResult<(StatusCode, Json<UploadResp>)> {
    if bytes.len() > MAX_VOICE_BYTES {
        return Err(AppError::new(ErrorCode::MediaTooLarge, "voice recording exceeds 5 MiB"));
    }
    let duration_ms = probe_m4a(&bytes).map_err(|e| match e {
        AudioError::Invalid => AppError::new(ErrorCode::InvalidAudio, "only AAC audio in an MP4 container (.m4a) is accepted"),
        AudioError::TooLong => AppError::new(ErrorCode::AudioTooLong, "voice messages last at most 5 minutes"),
    })?;
    let id = Uuid::new_v4();
    let key = voice_key(id);
    let size = bytes.len() as i64;
    state.media.put(&key, bytes).await.map_err(AppError::internal)?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, duration_ms)
         VALUES ($1, $2, $3, $4, 0, 0, $5, $5, $6)",
    )
    .bind(id)
    .bind(owner)
    .bind(AUDIO_MIME)
    .bind(size)
    .bind(&key)
    .bind(duration_ms as i32)
    .execute(&state.db)
    .await?;
    let resp = UploadResp { id, width: 0, height: 0, size, mime: AUDIO_MIME, duration_ms: Some(duration_ms) };
    Ok((StatusCode::CREATED, Json(resp)))
}
```

Remplacer `authorize`, `serve`, `get_full`, `get_thumb` par :

```rust
struct MediaFile {
    path: String,
    thumb_path: String,
    mime: String,
}

async fn authorize(state: &AppState, media_id: Uuid, user_id: Uuid) -> AppResult<MediaFile> {
    let row: Option<(String, String, String, bool, bool)> = sqlx::query_as(
        "SELECT md.path, md.thumb_path, md.mime, md.expired_at IS NOT NULL AS expired, (
             md.owner_id = $2
             OR EXISTS (SELECT 1 FROM messages m JOIN members mb ON mb.conversation_id = m.conversation_id
                        WHERE m.media_id = md.id AND mb.user_id = $2)
             OR EXISTS (SELECT 1 FROM users u WHERE u.avatar_media_id = md.id)
             OR EXISTS (SELECT 1 FROM conversations c JOIN members mb ON mb.conversation_id = c.id
                        WHERE c.avatar_media_id = md.id AND mb.user_id = $2)
         ) AS allowed
         FROM media md WHERE md.id = $1",
    )
    .bind(media_id)
    .bind(user_id)
    .fetch_optional(&state.db)
    .await?;
    let (path, thumb_path, mime, expired, allowed) = row.ok_or_else(|| AppError::not_found("media not found"))?;
    if !allowed {
        return Err(AppError::new(ErrorCode::NotMember, "you cannot see this media"));
    }
    if expired {
        return Err(AppError::new(ErrorCode::Gone, "the audio of this voice message has expired"));
    }
    Ok(MediaFile { path, thumb_path, mime })
}

#[derive(Debug, PartialEq, Eq)]
pub enum ByteRange {
    /// No usable `Range` header: the whole file, 200.
    Full,
    /// One satisfiable range, both ends inclusive: 206.
    Partial { start: u64, end: u64 },
    /// A well-formed range outside the file: 416.
    Unsatisfiable,
}

/// One `bytes=` range (RFC 9110 §14). A malformed header or several ranges are ignored and the
/// whole file is sent, as the RFC allows; Safari and AVPlayer ask for one range at a time.
pub fn parse_range(header: Option<&str>, len: u64) -> ByteRange {
    let Some(spec) = header.and_then(|h| h.trim().strip_prefix("bytes=")) else { return ByteRange::Full };
    if spec.contains(',') {
        return ByteRange::Full;
    }
    let Some((first, last)) = spec.trim().split_once('-') else { return ByteRange::Full };
    let (first, last) = (first.trim(), last.trim());
    if first.is_empty() {
        // Suffix range: the last `n` bytes.
        let Ok(n) = last.parse::<u64>() else { return ByteRange::Full };
        if n == 0 || len == 0 {
            return ByteRange::Unsatisfiable;
        }
        return ByteRange::Partial { start: len.saturating_sub(n), end: len - 1 };
    }
    let Ok(start) = first.parse::<u64>() else { return ByteRange::Full };
    let end = if last.is_empty() {
        u64::MAX
    } else {
        match last.parse::<u64>() {
            Ok(end) if end >= start => end,
            _ => return ByteRange::Full,
        }
    };
    if start >= len {
        return ByteRange::Unsatisfiable;
    }
    ByteRange::Partial { start, end: end.min(len - 1) }
}

const CACHE_IMMUTABLE: &str = "private, max-age=31536000, immutable";

fn header_value(value: &str) -> AppResult<HeaderValue> {
    HeaderValue::from_str(value).map_err(AppError::internal)
}

async fn serve(state: &AppState, key: &str, mime: &str, range: Option<&str>) -> AppResult<Response> {
    let bytes = state.media.get(key).await.map_err(AppError::internal)?;
    let len = bytes.len() as u64;
    let mut headers = HeaderMap::new();
    headers.insert(header::CONTENT_TYPE, header_value(mime)?);
    headers.insert(header::CACHE_CONTROL, HeaderValue::from_static(CACHE_IMMUTABLE));
    headers.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    match parse_range(range, len) {
        ByteRange::Full => Ok((headers, bytes).into_response()),
        ByteRange::Partial { start, end } => {
            headers.insert(header::CONTENT_RANGE, header_value(&format!("bytes {start}-{end}/{len}"))?);
            let part = bytes[start as usize..=end as usize].to_vec();
            Ok((StatusCode::PARTIAL_CONTENT, headers, part).into_response())
        }
        ByteRange::Unsatisfiable => {
            let mut headers = HeaderMap::new();
            headers.insert(header::CONTENT_RANGE, header_value(&format!("bytes */{len}"))?);
            Ok((StatusCode::RANGE_NOT_SATISFIABLE, headers).into_response())
        }
    }
}

fn range_header(headers: &HeaderMap) -> Option<&str> {
    headers.get(header::RANGE).and_then(|v| v.to_str().ok())
}

pub async fn get_full(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, headers: HeaderMap) -> AppResult<Response> {
    let file = authorize(&state, id, auth.user_id).await?;
    serve(&state, &file.path, &file.mime, range_header(&headers)).await
}

pub async fn get_thumb(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, headers: HeaderMap) -> AppResult<Response> {
    let file = authorize(&state, id, auth.user_id).await?;
    serve(&state, &file.thumb_path, &file.mime, range_header(&headers)).await
}
```

(Le `416` n'a pas de corps JSON : `json_errors` dans `app.rs` ne réécrit que 400/404/405/413/415/422, il passe tel quel.)

- [ ] **Step 7: Fixture `upload.json`**

`contract/fixtures/upload.json` devient :

```json
{"id":"5e4d3c2b-1a0f-4e9d-8c7b-6a5f4e3d2c1b","width":2048,"height":1536,"size":412345,"mime":"image/jpeg","duration_ms":null}
```

- [ ] **Step 8: Lancer les tests**

Run: `cd server && cargo test --test voice_media_test && cargo test --lib media && cargo test`
Expected: PASS (dont `media_test`, `contract_test`).

- [ ] **Step 9: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/src/error.rs server/src/media server/tests/common/mod.rs server/tests/voice_media_test.rs contract/fixtures/upload.json
git commit -m "feat(server): voice uploads, byte ranges and 410 for expired audio (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 4: Trait `Transcriber`, réglages et `/health`

**Files:**
- Create: `server/src/transcription/mod.rs`, `server/src/transcription/fake.rs`
- Modify: `server/src/lib.rs` (`pub mod transcription;`)
- Modify: `server/src/state.rs` (`transcriber`)
- Modify: `server/src/config.rs` (`whisper_url`, `whisper_timeout_secs`, `voice_audio_retention_days`)
- Modify: `server/src/health.rs`
- Modify: `server/src/main.rs` (champ `transcriber` provisoire)
- Modify: `server/tests/common/mod.rs` (`whisper`)
- Modify: `server/tests/health_test.rs`

**Interfaces:**
- Produces: `transcription::{TranscribeError { Unavailable, Timeout, Malformed(String) }, TranscriptionHealth { Ok, Down, Off } (+ as_str), Transcriber (trait: fn enabled(&self) -> bool; async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError>; async fn health(&self) -> TranscriptionHealth), NoTranscriber}`.
- Produces: `transcription::fake::FakeTranscriber { new(text), set_response(Result<String, TranscribeError>), set_enabled(bool), set_healthy(bool), calls() -> Vec<usize> }`.
- Produces: `AppState.transcriber: Arc<dyn Transcriber>` ; `Config.whisper_url: Option<String>`, `Config.whisper_timeout_secs: u64` (300), `Config.voice_audio_retention_days: u32` (0) ; `TestApp.whisper: Arc<FakeTranscriber>` (activée, répond « Transcription de test »).

- [ ] **Step 1: Écrire le test qui échoue**

Dans `server/tests/health_test.rs`, ajouter :

```rust
#[tokio::test]
async fn health_reports_transcription_without_changing_status() {
    let app = TestApp::spawn().await;
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["transcription"], "ok");

    app.whisper.set_healthy(false);
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["transcription"], "down");
    assert_eq!(body["status"], "ok", "Whisper down does not degrade the server");

    app.whisper.set_enabled(false);
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["transcription"], "off");
}
```

Et dans `migration_creates_bot_user_and_tables`, ajouter `"voice_transcripts"` à la liste des tables.

- [ ] **Step 2: Lancer, ça doit échouer**

Run: `cd server && cargo test --test health_test`
Expected: FAIL à la compilation (`no field whisper on TestApp`).

- [ ] **Step 3: Module `transcription`**

`server/src/transcription/mod.rs` :

```rust
//! Transcription of voice messages (#14): a service behind a trait, like `AiProvider`.
pub mod fake;

use async_trait::async_trait;

#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum TranscribeError {
    #[error("transcription service unavailable")]
    Unavailable,
    #[error("transcription timed out")]
    Timeout,
    #[error("malformed transcription response: {0}")]
    Malformed(String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TranscriptionHealth {
    Ok,
    Down,
    /// No service configured (`WHISPER_URL` empty).
    Off,
}

impl TranscriptionHealth {
    pub fn as_str(&self) -> &'static str {
        match self {
            TranscriptionHealth::Ok => "ok",
            TranscriptionHealth::Down => "down",
            TranscriptionHealth::Off => "off",
        }
    }
}

#[async_trait]
pub trait Transcriber: Send + Sync {
    /// False when no service is configured: voice messages are stored with a `failed` transcript.
    fn enabled(&self) -> bool {
        true
    }
    /// The spoken text of an m4a file; an empty string when nothing was said.
    async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError>;
    async fn health(&self) -> TranscriptionHealth;
}

/// Used without `WHISPER_URL`: voice messages work, without transcription.
pub struct NoTranscriber;

#[async_trait]
impl Transcriber for NoTranscriber {
    fn enabled(&self) -> bool {
        false
    }
    async fn transcribe(&self, _audio: Vec<u8>) -> Result<String, TranscribeError> {
        Err(TranscribeError::Unavailable)
    }
    async fn health(&self) -> TranscriptionHealth {
        TranscriptionHealth::Off
    }
}
```

`server/src/transcription/fake.rs` :

```rust
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Mutex,
};

use async_trait::async_trait;

use super::{TranscribeError, Transcriber, TranscriptionHealth};

/// Test double: fixed answer, records the size of every audio received.
pub struct FakeTranscriber {
    enabled: AtomicBool,
    healthy: AtomicBool,
    response: Mutex<Result<String, TranscribeError>>,
    calls: Mutex<Vec<usize>>,
}

impl FakeTranscriber {
    pub fn new(text: &str) -> Self {
        Self {
            enabled: AtomicBool::new(true),
            healthy: AtomicBool::new(true),
            response: Mutex::new(Ok(text.to_string())),
            calls: Mutex::new(Vec::new()),
        }
    }
    pub fn set_response(&self, r: Result<String, TranscribeError>) {
        *self.response.lock().unwrap() = r;
    }
    /// `false` behaves like a server without `WHISPER_URL`.
    pub fn set_enabled(&self, on: bool) {
        self.enabled.store(on, Ordering::SeqCst);
    }
    pub fn set_healthy(&self, ok: bool) {
        self.healthy.store(ok, Ordering::SeqCst);
    }
    /// Size in bytes of each audio received, in order.
    pub fn calls(&self) -> Vec<usize> {
        self.calls.lock().unwrap().clone()
    }
}

#[async_trait]
impl Transcriber for FakeTranscriber {
    fn enabled(&self) -> bool {
        self.enabled.load(Ordering::SeqCst)
    }
    async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError> {
        self.calls.lock().unwrap().push(audio.len());
        self.response.lock().unwrap().clone()
    }
    async fn health(&self) -> TranscriptionHealth {
        if !self.enabled() {
            TranscriptionHealth::Off
        } else if self.healthy.load(Ordering::SeqCst) {
            TranscriptionHealth::Ok
        } else {
            TranscriptionHealth::Down
        }
    }
}
```

`server/src/lib.rs` : ajouter `pub mod transcription;` (ordre alphabétique, après `pub mod tasks;`).

`server/src/state.rs` : ajouter le champ `pub transcriber: Arc<dyn crate::transcription::Transcriber>,`.

- [ ] **Step 4: Réglages**

Dans `server/src/config.rs`, `Config` gagne (après `ai_num_ctx`) :

```rust
    /// whisper-server's `/inference` behind the gate (`WHISPER_URL`); None: voice messages are not transcribed.
    pub whisper_url: Option<String>,
    pub whisper_timeout_secs: u64,
    /// Voice audio files older than this many days are deleted (transcript kept); 0 keeps them forever.
    pub voice_audio_retention_days: u32,
```

`from_env` :

```rust
            whisper_url: env_nonempty("WHISPER_URL"),
            whisper_timeout_secs: env_parse("WHISPER_TIMEOUT_SECS", 300u64)?,
            voice_audio_retention_days: env_parse("VOICE_AUDIO_RETENTION_DAYS", 0u32)?,
```

`for_tests` :

```rust
            whisper_url: None,
            whisper_timeout_secs: 5,
            voice_audio_retention_days: 0,
```

- [ ] **Step 5: `/health`, `main`, tests**

`server/src/health.rs`, dans `health` : après `let ai = …`, ajouter `let transcription = state.transcriber.health().await;` et dans le `json!` : `"transcription": transcription.as_str(),` (après `"ai"`).

`server/src/main.rs`, dans `AppState { … }` : `transcriber: Arc::new(bijsender::transcription::NoTranscriber),` (remplacé à la tâche 5).

`server/tests/common/mod.rs` : champ `pub whisper: Arc<bijsender::transcription::fake::FakeTranscriber>,` dans `TestApp` ; dans `spawn_with`, `let whisper = Arc::new(bijsender::transcription::fake::FakeTranscriber::new("Transcription de test"));`, `transcriber: whisper.clone(),` dans `AppState`, et `whisper,` dans le `TestApp { … }` retourné.

- [ ] **Step 6: Lancer les tests**

Run: `cd server && cargo test --test health_test && cargo test`
Expected: PASS.

- [ ] **Step 7: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/src/transcription server/src/lib.rs server/src/state.rs server/src/config.rs server/src/health.rs server/src/main.rs server/tests/common/mod.rs server/tests/health_test.rs
git commit -m "feat(server): Transcriber trait, Whisper settings and /health transcription (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 5: Client `whisper-server`

API de `whisper-server` (whisper.cpp) : `POST /inference`, multipart, champ `file` (le fichier audio) et `response_format=json` ; réponse `{"text": "…"}` (segments concaténés, espaces en tête, `[BLANK_AUDIO]` pour un silence) ou `{"error": "…"}`. `GET /health` : `200 {"status":"ok"}` une fois le modèle chargé. La porte expose `POST /whisper/inference` et `GET /whisper/health` (tâche 11).

**Files:**
- Modify: `server/Cargo.toml` (reqwest `multipart` dans `[dependencies]`)
- Create: `server/src/transcription/whisper.rs`
- Modify: `server/src/transcription/mod.rs` (`pub mod whisper;`, `build_transcriber`)
- Modify: `server/src/main.rs`
- Modify: `server/.env.example`
- Create: `server/tests/whisper_client_test.rs`

**Interfaces:**
- Consumes: `Config.{whisper_url, whisper_timeout_secs, ai_proxy, ai_token}`, trait `Transcriber` (tâche 4).
- Produces: `transcription::whisper::{WhisperClient::new(url: &str, timeout_secs: u64, proxy: Option<&str>, token: Option<&str>) -> anyhow::Result<WhisperClient>, health_url(inference_url: &str) -> String, clean_transcript(raw: &str) -> String}` ; `transcription::build_transcriber(config: &Config) -> anyhow::Result<Arc<dyn Transcriber>>`.

- [ ] **Step 1: Écrire les tests qui échouent**

`server/tests/whisper_client_test.rs` :

```rust
use std::{
    sync::{Arc, Mutex},
    time::Duration,
};

use axum::{
    extract::Multipart,
    http::{HeaderMap, StatusCode},
    routing::{get, post},
    Json, Router,
};
use bijsender::transcription::{whisper::WhisperClient, TranscribeError, Transcriber, TranscriptionHealth};
use serde_json::{json, Value};

#[derive(Clone, Debug, Default)]
struct Seen {
    auth: Option<String>,
    file_len: usize,
    file_type: Option<String>,
    response_format: Option<String>,
}

/// A fake whisper-server behind the gate's paths. Returns the inference URL and what it received.
async fn spawn_fake(status: StatusCode, reply: Value, delay: Duration) -> (String, Arc<Mutex<Vec<Seen>>>) {
    let seen = Arc::new(Mutex::new(Vec::new()));
    let log = seen.clone();
    let app = Router::new()
        .route(
            "/whisper/inference",
            post(move |headers: HeaderMap, mut multipart: Multipart| {
                let log = log.clone();
                let reply = reply.clone();
                async move {
                    let mut s = Seen { auth: headers.get("authorization").and_then(|v| v.to_str().ok()).map(str::to_string), ..Default::default() };
                    while let Some(field) = multipart.next_field().await.unwrap() {
                        let name = field.name().map(str::to_string);
                        match name.as_deref() {
                            Some("file") => {
                                s.file_type = field.content_type().map(str::to_string);
                                s.file_len = field.bytes().await.unwrap().len();
                            }
                            Some("response_format") => s.response_format = Some(field.text().await.unwrap()),
                            _ => {}
                        }
                    }
                    log.lock().unwrap().push(s);
                    tokio::time::sleep(delay).await;
                    (status, Json(reply))
                }
            }),
        )
        .route("/whisper/health", get(|| async { Json(json!({"status": "ok"})) }));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    (format!("http://{addr}/whisper/inference"), seen)
}

/// An address where nothing listens.
async fn closed_url() -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    drop(listener);
    format!("http://{addr}/whisper/inference")
}

#[tokio::test]
async fn sends_the_file_with_the_token_and_cleans_the_text() {
    let (url, seen) = spawn_fake(StatusCode::OK, json!({"text": " Bonjour [BLANK_AUDIO]  tout le monde\n"}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, Some("secret")).unwrap();
    assert_eq!(client.transcribe(vec![1, 2, 3, 4]).await, Ok("Bonjour tout le monde".to_string()));
    let seen = seen.lock().unwrap()[0].clone();
    assert_eq!(seen.auth.as_deref(), Some("Bearer secret"));
    assert_eq!(seen.file_len, 4);
    assert_eq!(seen.file_type.as_deref(), Some("audio/mp4"));
    assert_eq!(seen.response_format.as_deref(), Some("json"));
}

#[tokio::test]
async fn silence_is_an_empty_text_not_an_error() {
    let (url, _) = spawn_fake(StatusCode::OK, json!({"text": " [BLANK_AUDIO]\n"}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Ok(String::new()));
}

#[tokio::test]
async fn failures_are_typed() {
    let (url, _) = spawn_fake(StatusCode::OK, json!({"error": "failed to read audio"}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, None).unwrap();
    assert!(matches!(client.transcribe(vec![0]).await, Err(TranscribeError::Malformed(m)) if m.contains("failed to read audio")));

    let (url, _) = spawn_fake(StatusCode::BAD_GATEWAY, json!({}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Err(TranscribeError::Unavailable));

    let (url, _) = spawn_fake(StatusCode::OK, json!({"text": "trop tard"}), Duration::from_secs(3)).await;
    let client = WhisperClient::new(&url, 1, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Err(TranscribeError::Timeout));

    let client = WhisperClient::new(&closed_url().await, 5, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Err(TranscribeError::Unavailable));
}

#[tokio::test]
async fn health_uses_the_health_path_next_to_inference() {
    let (url, _) = spawn_fake(StatusCode::OK, json!({}), Duration::ZERO).await;
    assert_eq!(WhisperClient::new(&url, 5, None, None).unwrap().health().await, TranscriptionHealth::Ok);
    assert_eq!(WhisperClient::new(&closed_url().await, 5, None, None).unwrap().health().await, TranscriptionHealth::Down);
}
```

Tests unitaires en bas de `server/src/transcription/whisper.rs` :

```rust
#[cfg(test)]
mod tests {
    use super::{clean_transcript, health_url};

    #[test]
    fn health_sits_next_to_inference() {
        assert_eq!(health_url("http://100.1.2.3:11435/whisper/inference"), "http://100.1.2.3:11435/whisper/health");
        assert_eq!(health_url("http://127.0.0.1:8178/inference/"), "http://127.0.0.1:8178/health");
        assert_eq!(health_url("http://127.0.0.1:8178"), "http://127.0.0.1:8178/health");
    }

    #[test]
    fn transcripts_are_trimmed_and_blank_markers_dropped() {
        assert_eq!(clean_transcript(" Salut.\n Ça va ?\n"), "Salut. Ça va ?");
        assert_eq!(clean_transcript(" [BLANK_AUDIO]\n"), "");
        assert_eq!(clean_transcript(""), "");
    }
}
```

- [ ] **Step 2: Lancer, ça doit échouer**

Run: `cd server && cargo test --test whisper_client_test`
Expected: FAIL à la compilation (`whisper` introuvable).

- [ ] **Step 3: Implémentation**

`server/Cargo.toml`, ligne `reqwest` de `[dependencies]` :

```toml
reqwest = { version = "0.12", default-features = false, features = ["json", "rustls-tls", "multipart"] }
```

`server/src/transcription/whisper.rs` :

```rust
//! Client of whisper.cpp's `whisper-server` (`POST /inference`), reached through the gate on tourllm
//! (`POST /whisper/inference`, same `AI_PROXY` and `AI_TOKEN` as Ollama).
use std::time::Duration;

use async_trait::async_trait;
use serde::Deserialize;

use super::{TranscribeError, Transcriber, TranscriptionHealth};

pub struct WhisperClient {
    client: reqwest::Client,
    url: String,
    health_url: String,
    token: Option<String>,
    timeout: Duration,
}

#[derive(Deserialize)]
struct InferenceResponse {
    text: Option<String>,
    error: Option<String>,
}

/// `…/inference` → `…/health` (whisper-server answers 200 once its model is loaded).
pub fn health_url(inference_url: &str) -> String {
    let trimmed = inference_url.trim_end_matches('/');
    let base = trimmed.strip_suffix("/inference").unwrap_or(trimmed);
    format!("{base}/health")
}

/// One line of text: whisper's segments joined, `[BLANK_AUDIO]` (silence) dropped.
pub fn clean_transcript(raw: &str) -> String {
    raw.replace("[BLANK_AUDIO]", " ").split_whitespace().collect::<Vec<_>>().join(" ")
}

fn map_reqwest(e: reqwest::Error) -> TranscribeError {
    if e.is_timeout() {
        TranscribeError::Timeout
    } else if e.is_decode() {
        TranscribeError::Malformed(e.to_string())
    } else {
        TranscribeError::Unavailable
    }
}

impl WhisperClient {
    /// `proxy` is `AI_PROXY` (Tailscale userspace proxy in production); environment proxy variables
    /// are ignored, as for Ollama. `token` (`AI_TOKEN`) goes as `Authorization: Bearer` to the gate.
    pub fn new(url: &str, timeout_secs: u64, proxy: Option<&str>, token: Option<&str>) -> anyhow::Result<Self> {
        let mut builder = reqwest::Client::builder().connect_timeout(Duration::from_secs(3)).no_proxy();
        if let Some(p) = proxy {
            builder = builder.proxy(reqwest::Proxy::all(p).map_err(|e| anyhow::anyhow!("AI_PROXY `{p}`: {e}"))?);
        }
        Ok(Self {
            client: builder.build()?,
            url: url.to_string(),
            health_url: health_url(url),
            token: token.map(str::to_string),
            timeout: Duration::from_secs(timeout_secs),
        })
    }

    fn authorized(&self, request: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        match &self.token {
            Some(token) => request.bearer_auth(token),
            None => request,
        }
    }
}

#[async_trait]
impl Transcriber for WhisperClient {
    async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError> {
        let file = reqwest::multipart::Part::bytes(audio)
            .file_name("voice.m4a")
            .mime_str("audio/mp4")
            .map_err(|e| TranscribeError::Malformed(e.to_string()))?;
        let form = reqwest::multipart::Form::new().part("file", file).text("response_format", "json");
        let resp = self
            .authorized(self.client.post(&self.url))
            .timeout(self.timeout)
            .multipart(form)
            .send()
            .await
            .map_err(map_reqwest)?;
        let status = resp.status();
        if status.is_server_error() {
            return Err(TranscribeError::Unavailable); // the gate's 502 while whisper-server restarts
        }
        if !status.is_success() {
            let text = resp.text().await.unwrap_or_default();
            return Err(TranscribeError::Malformed(format!("whisper returned {status}: {text}")));
        }
        let parsed: InferenceResponse = resp.json().await.map_err(map_reqwest)?;
        match parsed.text {
            Some(text) => Ok(clean_transcript(&text)),
            None => Err(TranscribeError::Malformed(parsed.error.unwrap_or_else(|| "no text in the response".into()))),
        }
    }

    async fn health(&self) -> TranscriptionHealth {
        let ok = self
            .authorized(self.client.get(&self.health_url))
            .timeout(Duration::from_secs(2))
            .send()
            .await
            .map(|r| r.status().is_success())
            .unwrap_or(false);
        if ok { TranscriptionHealth::Ok } else { TranscriptionHealth::Down }
    }
}
```

Dans `server/src/transcription/mod.rs` : `pub mod whisper;` (après `pub mod fake;`), les imports `use std::sync::Arc;` et `use crate::config::{Config, Secret};`, puis :

```rust
pub fn build_transcriber(config: &Config) -> anyhow::Result<Arc<dyn Transcriber>> {
    match &config.whisper_url {
        Some(url) => Ok(Arc::new(whisper::WhisperClient::new(
            url,
            config.whisper_timeout_secs,
            config.ai_proxy.as_deref(),
            config.ai_token.as_ref().map(Secret::expose),
        )?)),
        None => Ok(Arc::new(NoTranscriber)),
    }
}
```

`server/src/main.rs` : remplacer `transcriber: Arc::new(bijsender::transcription::NoTranscriber),` par `transcriber: bijsender::transcription::build_transcriber(&config)?,` ; après la construction de `state` :

```rust
    if !state.transcriber.enabled() {
        tracing::warn!("WHISPER_URL not set, voice messages are not transcribed");
    }
```

et dans le `tracing::info!(… "listening")`, ajouter `whisper = config.whisper_url.is_some(),`.

`server/.env.example`, après `AI_NUM_CTX` :

```
# Voice messages (#14): whisper-server on tourllm, behind the Ollama gate (same AI_PROXY and AI_TOKEN).
# Empty: voice messages work, without transcription.
# WHISPER_URL=http://100.64.0.10:11435/whisper/inference
WHISPER_TIMEOUT_SECS=300
# Voice audio files older than N days are deleted (message, transcript and summary kept). Empty or 0: kept forever.
VOICE_AUDIO_RETENTION_DAYS=
```

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test whisper_client_test && cargo test --lib transcription && cargo test`
Expected: PASS.

- [ ] **Step 5: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/Cargo.toml server/Cargo.lock server/src/transcription server/src/main.rs server/.env.example server/tests/whisper_client_test.rs
git commit -m "feat(server): whisper-server client through the gate (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 6: Messages `voice` : envoi, refus de modification, suppression

**Files:**
- Modify: `server/src/authz.rs` (`require_own_media`, `require_unused_own_voice`)
- Modify: `server/src/messages.rs` (`send_message`, `post_message`, `edit`, `delete`)
- Modify: `server/tests/common/mod.rs` (`send_voice`)
- Create: `server/tests/voice_messages_test.rs`

**Interfaces:**
- Consumes: `ErrorCode::NotEditable` (tâche 3), `state.transcriber.enabled()` (tâche 4), `TestApp::upload_voice` (tâche 3).
- Produces: `authz::require_unused_own_voice(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()>` ; `require_own_media` refuse désormais un vocal (photos et avatars) ; une ligne `voice_transcripts` (`pending`, ou `failed` sans service) créée dans la transaction du message ; `TestApp::send_voice(&self, s: &Session, conv: Uuid, media_id: Uuid) -> reqwest::Response`.

- [ ] **Step 1: Helper**

Dans `impl TestApp` de `server/tests/common/mod.rs` :

```rust
    /// Posts a voice message with `media_id` (fresh client_id); returns the raw response.
    pub async fn send_voice(&self, s: &Session, conv: uuid::Uuid, media_id: uuid::Uuid) -> reqwest::Response {
        self.auth_post(s, &format!("/conversations/{conv}/messages"))
            .json(&serde_json::json!({ "client_id": uuid::Uuid::new_v4(), "kind": "voice", "media_id": media_id }))
            .send()
            .await
            .unwrap()
    }
```

- [ ] **Step 2: Écrire les tests qui échouent**

`server/tests/voice_messages_test.rs` :

```rust
mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

/// Alice and Bob in a direct conversation.
async fn pair() -> (TestApp, Session, Session, Uuid) {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    (app, alice, bob, conv)
}

fn id_of(v: &Value) -> Uuid {
    v["id"].as_str().unwrap().parse().unwrap()
}

#[tokio::test]
async fn a_voice_message_starts_pending_with_its_duration() {
    let (app, alice, bob, conv) = pair().await;
    let since = app.cursor(&bob).await;
    let upload = app.upload_voice(&alice).await;
    let resp = app.send_voice(&alice, conv, id_of(&upload)).await;
    assert_eq!(resp.status(), 201);
    let msg: Value = resp.json().await.unwrap();
    assert_eq!(msg["kind"], "voice");
    assert_eq!(msg["body"], "");
    assert_eq!(msg["voice"], json!({"duration_ms": upload["duration_ms"], "status": "pending", "transcript": null, "summary": null, "audio_expired": false}));

    let (status, attempts): (String, i32) = sqlx::query_as("SELECT status, attempts FROM voice_transcripts WHERE message_id = $1")
        .bind(id_of(&msg)).fetch_one(&app.db).await.unwrap();
    assert_eq!((status.as_str(), attempts), ("pending", 0));

    let events = app.events_since(&bob, since).await;
    let new = events.iter().find(|e| e["type"] == "message.new").unwrap();
    assert_eq!(new["payload"]["message"]["voice"]["status"], "pending");
    // Bob can listen: the media is attached to a message of his conversation.
    let media = upload["id"].as_str().unwrap();
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap().status(), 200);
}

#[tokio::test]
async fn without_whisper_the_transcript_is_failed_at_once() {
    let (app, alice, _bob, conv) = pair().await;
    app.whisper.set_enabled(false);
    let upload = app.upload_voice(&alice).await;
    let msg: Value = app.send_voice(&alice, conv, id_of(&upload)).await.json().await.unwrap();
    assert_eq!(msg["voice"]["status"], "failed");
}

#[tokio::test]
async fn resending_the_same_client_id_creates_one_message() {
    let (app, alice, _bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let body = json!({"client_id": "vocal-1", "kind": "voice", "media_id": upload["id"]});
    let path = format!("/conversations/{conv}/messages");
    assert_eq!(app.auth_post(&alice, &path).json(&body).send().await.unwrap().status(), 201);
    assert_eq!(app.auth_post(&alice, &path).json(&body).send().await.unwrap().status(), 200);
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts").fetch_one(&app.db).await.unwrap();
    assert_eq!(n, 1);
}

#[tokio::test]
async fn voice_rules_are_enforced() {
    let (app, alice, bob, conv) = pair().await;
    let path = format!("/conversations/{conv}/messages");
    let send = |body: Value| app.auth_post(&alice, &path).json(&body).send();

    assert_error(send(json!({"client_id": "a", "kind": "voice"})).await.unwrap(), 400, "bad_request").await;
    let mine = app.upload_voice(&alice).await;
    assert_error(send(json!({"client_id": "b", "kind": "voice", "media_id": mine["id"], "body": "légende"})).await.unwrap(), 400, "bad_request").await;
    // Bob's recording cannot be posted by Alice.
    let his = app.upload_voice(&bob).await;
    assert_error(send(json!({"client_id": "c", "kind": "voice", "media_id": his["id"]})).await.unwrap(), 400, "bad_request").await;
    // A photo is not a voice recording, and a voice recording is not a photo nor an avatar.
    let photo = app.insert_media(alice.user_id).await;
    assert_error(send(json!({"client_id": "d", "kind": "voice", "media_id": photo})).await.unwrap(), 400, "bad_request").await;
    assert_error(send(json!({"client_id": "e", "kind": "image", "media_id": mine["id"]})).await.unwrap(), 400, "bad_request").await;
    let avatar = app.auth_patch(&alice, "/users/me").json(&json!({"avatar_media_id": mine["id"]})).send().await.unwrap();
    assert_error(avatar, 400, "bad_request").await;
    // A blank body is fine; a recording is used once.
    assert_eq!(send(json!({"client_id": "f", "kind": "voice", "media_id": mine["id"], "body": "  "})).await.unwrap().status(), 201);
    assert_error(send(json!({"client_id": "g", "kind": "voice", "media_id": mine["id"]})).await.unwrap(), 400, "bad_request").await;
    assert_error(send(json!({"client_id": "h", "kind": "sticker"})).await.unwrap(), 400, "bad_request").await;
}

#[tokio::test]
async fn voice_messages_cannot_be_edited() {
    let (app, alice, _bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let msg: Value = app.send_voice(&alice, conv, id_of(&upload)).await.json().await.unwrap();
    let resp = app.auth_patch(&alice, &format!("/messages/{}", msg["id"].as_str().unwrap())).json(&json!({"body": "texte"})).send().await.unwrap();
    assert_error(resp, 400, "not_editable").await;
}

#[tokio::test]
async fn voice_messages_take_replies_reactions_and_deletion() {
    let (app, alice, bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let msg: Value = app.send_voice(&alice, conv, id_of(&upload)).await.json().await.unwrap();
    let id = msg["id"].as_str().unwrap();

    let reply = json!({"client_id": Uuid::new_v4(), "kind": "text", "body": "bien reçu", "reply_to_id": id});
    assert_eq!(app.auth_post(&bob, &format!("/conversations/{conv}/messages")).json(&reply).send().await.unwrap().status(), 201);
    assert_eq!(app.auth_put(&bob, &format!("/messages/{id}/reactions/👍")).send().await.unwrap().status(), 204);

    let deleted: Value = app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert!(deleted["deleted_at"].is_string());
    assert!(deleted["voice"].is_null(), "no duration nor transcript left: {deleted}");
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts").fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 0, "the transcript goes with the message");
}
```

- [ ] **Step 3: Lancer, ça doit échouer**

Run: `cd server && cargo test --test voice_messages_test`
Expected: FAIL (`kind must be text or image`).

- [ ] **Step 4: `authz`**

Dans `server/src/authz.rs`, remplacer le SQL de `require_own_media` et sa doc :

```rust
/// The media must be an image (not a voice recording) uploaded by `user_id`: photos and avatars.
pub async fn require_own_media(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let owned: Option<(Uuid,)> = sqlx::query_as("SELECT id FROM media WHERE id = $1 AND owner_id = $2 AND duration_ms IS NULL")
```

(le reste inchangé), puis ajouter :

```rust
/// A voice recording uploaded by `user_id` and not attached to any message yet. Callers run inside an
/// `events::begin` transaction: its global lock makes the « not used yet » check race-free.
pub async fn require_unused_own_voice(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let ok: Option<(Uuid,)> = sqlx::query_as(
        "SELECT md.id FROM media md
         WHERE md.id = $1 AND md.owner_id = $2 AND md.duration_ms IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.media_id = md.id)",
    )
    .bind(media_id)
    .bind(user_id)
    .fetch_optional(conn)
    .await?;
    if ok.is_none() {
        return Err(AppError::bad_request("media_id must be a voice recording you uploaded and not sent yet"));
    }
    Ok(())
}
```

- [ ] **Step 5: `messages.rs`**

Imports : `error::{AppError, AppResult, ErrorCode},`.

Dans `send_message`, le `match req.kind.as_str()` devient :

```rust
    let (kind, body, media_id) = match req.kind.as_str() {
        "text" => ("text", validate_body(req.body.as_deref(), true)?, None),
        "image" => {
            let media_id = req.media_id.ok_or_else(|| AppError::bad_request("media_id is required for image messages"))?;
            ("image", validate_body(req.body.as_deref(), false)?, Some(media_id))
        }
        "voice" => {
            let media_id = req.media_id.ok_or_else(|| AppError::bad_request("media_id is required for voice messages"))?;
            if req.body.as_deref().is_some_and(|b| !b.trim().is_empty()) {
                return Err(AppError::bad_request("a voice message has no body"));
            }
            ("voice", String::new(), Some(media_id))
        }
        _ => return Err(AppError::bad_request("kind must be text, image or voice")),
    };
```

Dans `post_message`, remplacer le contrôle du média :

```rust
    if let Some(media_id) = msg.media_id {
        if msg.kind == "voice" {
            authz::require_unused_own_voice(&mut tx, media_id, msg.author_id).await?;
        } else {
            authz::require_own_media(&mut tx, media_id, msg.author_id).await?;
        }
    }
```

et, juste après le `let message = match inserted { … };` :

```rust
    let message = if message.kind == "voice" {
        let status = if state.transcriber.enabled() { "pending" } else { "failed" };
        sqlx::query("INSERT INTO voice_transcripts (message_id, status) VALUES ($1, $2)")
            .bind(message.id)
            .bind(status)
            .execute(&mut *tx)
            .await?;
        // Read back: the RETURNING above ran before the transcript row existed.
        sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
            .bind(message.id)
            .fetch_one(&mut *tx)
            .await?
    } else {
        message
    };
```

Mettre à jour la doc de `post_message` : « Core write path for text, image, voice and bot messages. »

Dans `edit`, avant `if current.kind != "text" && current.kind != "image"` :

```rust
    if current.kind == "voice" {
        return Err(AppError::new(ErrorCode::NotEditable, "voice messages cannot be edited"));
    }
```

Dans `delete`, la requête devient (le transcript part avec le message ; `voice` devient `null` car `media_id` est vidé) :

```rust
    let sql = format!(
        "WITH transcript AS (DELETE FROM voice_transcripts WHERE message_id = $1)
         UPDATE messages SET body = '', media_id = NULL, deleted_at = now() WHERE id = $1 RETURNING {MESSAGE_COLUMNS}"
    );
```

- [ ] **Step 6: Lancer les tests**

Run: `cd server && cargo test --test voice_messages_test && cargo test`
Expected: PASS (vérifier aussi `messages_test`, `conversations_test` et `auth_test` : un test qui attendait le texte `kind must be text or image` serait à aligner sur le nouveau message).

- [ ] **Step 7: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/src/authz.rs server/src/messages.rs server/tests/common/mod.rs server/tests/voice_messages_test.rs
git commit -m "feat(server): voice messages, not editable, transcript row per message (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 7: Tâche de transcription, essais et résumé

**Files:**
- Create: `server/src/transcription/worker.rs`
- Modify: `server/src/transcription/mod.rs` (`pub mod worker;`)
- Modify: `server/src/ai/context.rs` (`build_voice_summary_request`, `VOICE_SUMMARY_MAX_TOKENS`)
- Modify: `server/src/main.rs`
- Create: `server/tests/voice_transcription_test.rs`

**Interfaces:**
- Consumes: `voice_transcripts` (tâche 1), `state.transcriber` (tâche 4), `state.ai: Arc<dyn AiProvider>`, `events::{begin, emit, poke_conversation}`, `dto::{MessageDto, MESSAGE_COLUMNS}`.
- Produces: `transcription::worker::{RETRY_DELAYS_SECS: [i64; 3] = [60, 600, 3600], SUMMARY_MIN_MS: i32 = 60_000, IDLE_POLL: Duration, LEASE_MARGIN_SECS: u64 = 60, run_once(state: &AppState) -> AppResult<bool>, spawn_transcription_task(state: AppState)}` ; `ai::context::{VOICE_SUMMARY_MAX_TOKENS: u32 = 200, build_voice_summary_request(transcript: &str) -> AiRequest}`.

Déroulement d'un essai (`run_once`) : prendre la ligne `pending` due la plus ancienne en posant un bail (`attempts + 1`, `next_attempt_at = now() + WHISPER_TIMEOUT_SECS + 60 s`) ; lire le fichier ; transcrire ; résumer si > 60 s ; puis `done` + `message.updated`, ou nouvel essai plus tard, ou `failed` + `message.updated`. Un serveur arrêté au milieu laisse la ligne `pending` : elle redevient due à la fin du bail.

- [ ] **Step 1: Écrire les tests qui échouent**

`server/tests/voice_transcription_test.rs` :

```rust
mod common;

use bijsender::{ai::AiError, transcription::{worker::run_once, TranscribeError}};
use common::{Session, TestApp, BOT_ID};
use serde_json::Value;
use uuid::Uuid;

struct Sent {
    app: TestApp,
    alice: Session,
    id: Uuid,
}

/// Alice sends a voice message to Bob. `seconds`: the recorded duration, rewritten in the media row.
async fn sent_voice(seconds: Option<i32>) -> Sent {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let upload = app.upload_voice(&alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    if let Some(s) = seconds {
        sqlx::query("UPDATE media SET duration_ms = $2 WHERE id = $1").bind(media).bind(s * 1000).execute(&app.db).await.unwrap();
    }
    let msg: Value = app.send_voice(&alice, conv, media).await.json().await.unwrap();
    let id = msg["id"].as_str().unwrap().parse().unwrap();
    Sent { app, alice, id }
}

/// (status, transcript, summary, attempts, seconds until the next attempt)
async fn row(app: &TestApp, id: Uuid) -> (String, Option<String>, Option<String>, i32, f64) {
    sqlx::query_as(
        "SELECT status, transcript, summary, attempts, EXTRACT(EPOCH FROM next_attempt_at - now())::float8
         FROM voice_transcripts WHERE message_id = $1",
    )
    .bind(id).fetch_one(&app.db).await.unwrap()
}

async fn make_due(app: &TestApp, id: Uuid) {
    sqlx::query("UPDATE voice_transcripts SET next_attempt_at = now() WHERE message_id = $1").bind(id).execute(&app.db).await.unwrap();
}

fn updates(events: &[Value]) -> Vec<Value> {
    events.iter().filter(|e| e["type"] == "message.updated").map(|e| e["payload"]["message"].clone()).collect()
}

#[tokio::test]
async fn a_transcript_arrives_as_message_updated_without_edited_at() {
    let s = sent_voice(None).await;
    s.app.whisper.set_response(Ok("Salut, je serai là samedi.".into()));
    let since = s.app.cursor(&s.alice).await;
    assert!(run_once(&s.app.state).await.unwrap());
    assert!(!run_once(&s.app.state).await.unwrap(), "nothing left");

    let (status, transcript, summary, attempts, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript.as_deref(), summary, attempts), ("done", Some("Salut, je serai là samedi."), None, 1));
    assert_eq!(s.app.whisper.calls(), vec![common::VOICE_M4A.len()]);
    assert!(s.app.ai.calls().is_empty(), "under a minute: no summary");

    let updated = updates(&s.app.events_since(&s.alice, since).await);
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0]["voice"]["status"], "done");
    assert_eq!(updated[0]["voice"]["transcript"], "Salut, je serai là samedi.");
    assert!(updated[0]["edited_at"].is_null(), "not shown as edited");
}

#[tokio::test]
async fn over_a_minute_the_ai_writes_a_summary() {
    let s = sent_voice(Some(90)).await;
    s.app.whisper.set_response(Ok("Alors voilà, pour samedi on part à 8h, et on prend la voiture de Tom.".into()));
    s.app.ai.set_response(Ok("Départ samedi à 8h avec la voiture de Tom.".into()));
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, _, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!(status, "done");
    assert_eq!(summary.as_deref(), Some("Départ samedi à 8h avec la voiture de Tom."));
    let calls = s.app.ai.calls();
    assert_eq!(calls.len(), 1);
    assert!(calls[0].system.contains("deux phrases au plus"));
    assert!(calls[0].system.contains("langue du message"));
    assert_eq!(calls[0].messages[0].content, "Alors voilà, pour samedi on part à 8h, et on prend la voiture de Tom.");
}

#[tokio::test]
async fn a_failed_summary_still_gives_the_transcript() {
    let s = sent_voice(Some(90)).await;
    s.app.ai.set_response(Err(AiError::Unavailable));
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, transcript, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript.as_deref(), summary), ("done", Some("Transcription de test"), None));
}

#[tokio::test]
async fn silence_is_done_with_an_empty_text_and_no_summary() {
    let s = sent_voice(Some(90)).await;
    s.app.whisper.set_response(Ok(String::new()));
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, transcript, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript.as_deref(), summary), ("done", Some(""), None));
    assert!(s.app.ai.calls().is_empty());
}

#[tokio::test]
async fn failures_retry_after_1_min_10_min_1_h_then_fail() {
    let s = sent_voice(None).await;
    s.app.whisper.set_response(Err(TranscribeError::Unavailable));
    let since = s.app.cursor(&s.alice).await;
    for (attempt, delay) in [(1, 60.0), (2, 600.0), (3, 3600.0)] {
        assert!(run_once(&s.app.state).await.unwrap());
        let (status, _, _, attempts, next) = row(&s.app, s.id).await;
        assert_eq!((status.as_str(), attempts), ("pending", attempt));
        assert!((delay - 10.0..=delay + 1.0).contains(&next), "attempt {attempt}: next in {next} s");
        assert!(!run_once(&s.app.state).await.unwrap(), "not due yet");
        make_due(&s.app, s.id).await;
    }
    assert!(updates(&s.app.events_since(&s.alice, since).await).is_empty(), "no event while retrying");
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, transcript, _, attempts, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript, attempts), ("failed", None, 4));
    let updated = updates(&s.app.events_since(&s.alice, since).await);
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0]["voice"]["status"], "failed");
    make_due(&s.app, s.id).await;
    assert!(!run_once(&s.app.state).await.unwrap(), "failed is final");
}

#[tokio::test]
async fn an_attempt_cut_by_a_restart_resumes_after_its_lease() {
    let s = sent_voice(None).await;
    // What a crash leaves behind: one attempt counted, lease still running.
    sqlx::query("UPDATE voice_transcripts SET attempts = 1, next_attempt_at = now() + interval '5 minutes' WHERE message_id = $1")
        .bind(s.id).execute(&s.app.db).await.unwrap();
    assert!(!run_once(&s.app.state).await.unwrap(), "lease still running");
    sqlx::query("UPDATE voice_transcripts SET next_attempt_at = now() - interval '1 second' WHERE message_id = $1")
        .bind(s.id).execute(&s.app.db).await.unwrap();
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, _, _, attempts, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), attempts), ("done", 2));
}

#[tokio::test]
async fn a_deleted_voice_message_is_never_transcribed() {
    let s = sent_voice(None).await;
    assert_eq!(s.app.auth_delete(&s.alice, &format!("/messages/{}", s.id)).send().await.unwrap().status(), 200);
    let since = s.app.cursor(&s.alice).await;
    assert!(!run_once(&s.app.state).await.unwrap());
    assert!(s.app.whisper.calls().is_empty());
    assert!(updates(&s.app.events_since(&s.alice, since).await).is_empty());
}

#[tokio::test]
async fn saying_ia_in_a_voice_message_does_not_call_the_bot() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let group = app.create_group(&alice, "Famille", &[bot]).await;
    let upload = app.upload_voice(&alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    assert_eq!(app.send_voice(&alice, group, media).await.status(), 201);
    app.whisper.set_response(Ok("@ia tu en penses quoi ?".into()));
    assert!(run_once(&app.state).await.unwrap());
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let bot_messages: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE author_id = $1").bind(bot).fetch_one(&app.db).await.unwrap();
    assert_eq!(bot_messages, 0);
    assert!(app.ai.calls().is_empty());
}

#[tokio::test]
async fn without_whisper_nothing_is_attempted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.whisper.set_enabled(false);
    let upload = app.upload_voice(&alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.send_voice(&alice, conv, media).await;
    assert!(!run_once(&app.state).await.unwrap());
    assert!(app.whisper.calls().is_empty());
}
```

Test unitaire dans `server/src/ai/context.rs` (module `tests`) :

```rust
    #[test]
    fn voice_summary_prompt() {
        let req = build_voice_summary_request("On part samedi à 8h.");
        assert!(req.system.contains("deux phrases au plus"));
        assert!(req.system.contains("langue du message"));
        assert_eq!(req.messages.len(), 1);
        assert_eq!(req.messages[0].role, Role::User);
        assert_eq!(req.messages[0].content, "On part samedi à 8h.");
        assert_eq!(req.max_tokens, VOICE_SUMMARY_MAX_TOKENS);
        assert!(!req.system.contains("\n "), "no indentation after a line break");
    }
```

- [ ] **Step 2: Lancer, ça doit échouer**

Run: `cd server && cargo test --test voice_transcription_test`
Expected: FAIL à la compilation (`worker` introuvable).

- [ ] **Step 3: Consigne du résumé**

Dans `server/src/ai/context.rs`, après `SUMMARY_MAX_TOKENS` :

```rust
pub const VOICE_SUMMARY_MAX_TOKENS: u32 = 200;
```

et après `build_merge_request` :

```rust
/// Summary of a voice message longer than a minute (#14), shown instead of the full transcript.
pub fn build_voice_summary_request(transcript: &str) -> AiRequest {
    let system = "Tu résumes la transcription d'un message vocal. \
        Écris dans la langue du message, en deux phrases au plus. \
        Donne directement le contenu, sans introduction (pas de « Dans ce message ») ni commentaire."
        .to_string();
    AiRequest {
        system,
        messages: vec![AiMessage { role: Role::User, content: transcript.to_string() }],
        max_tokens: VOICE_SUMMARY_MAX_TOKENS,
    }
}
```

- [ ] **Step 4: La tâche**

`server/src/transcription/worker.rs` :

```rust
//! Background transcription of voice messages (#14): one job at a time, from `voice_transcripts`.
use std::time::Duration;

use serde_json::json;
use uuid::Uuid;

use crate::{
    ai::context,
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::AppResult,
    events::{self, EventType},
    state::AppState,
};

/// Waits before the 2nd, 3rd and 4th attempts. After the 4th failure the transcript is `failed`.
pub const RETRY_DELAYS_SECS: [i64; 3] = [60, 600, 3600];
/// Recordings longer than this also get a summary.
pub const SUMMARY_MIN_MS: i32 = 60_000;
/// Pause when nothing is due.
pub const IDLE_POLL: Duration = Duration::from_secs(5);
/// Added to `WHISPER_TIMEOUT_SECS` for the lease of a running attempt.
pub const LEASE_MARGIN_SECS: u64 = 60;

#[derive(Debug, sqlx::FromRow)]
struct Job {
    message_id: Uuid,
    attempts: i32,
    path: String,
    duration_ms: i32,
}

/// Takes the oldest due job and leases it: one attempt more, not due again before the lease ends.
/// A server stopped mid-attempt leaves the row `pending`; it becomes due when the lease ends.
async fn claim(state: &AppState) -> AppResult<Option<Job>> {
    let lease = (state.config.whisper_timeout_secs + LEASE_MARGIN_SECS) as f64;
    Ok(sqlx::query_as::<_, Job>(
        "WITH next AS (
             SELECT message_id FROM voice_transcripts
             WHERE status = 'pending' AND next_attempt_at <= now()
             ORDER BY next_attempt_at LIMIT 1
             FOR UPDATE SKIP LOCKED
         )
         UPDATE voice_transcripts vt
         SET attempts = vt.attempts + 1, next_attempt_at = now() + make_interval(secs => $1), updated_at = now()
         FROM next, messages m JOIN media md ON md.id = m.media_id
         WHERE vt.message_id = next.message_id AND m.id = vt.message_id
         RETURNING vt.message_id, vt.attempts, md.path, COALESCE(md.duration_ms, 0) AS duration_ms",
    )
    .bind(lease)
    .fetch_optional(&state.db)
    .await?)
}

/// The transcript, and the summary when the recording is long enough and the AI answered.
async fn attempt(state: &AppState, job: &Job) -> anyhow::Result<(String, Option<String>)> {
    let audio = state.media.get(&job.path).await?;
    let transcript = state.transcriber.transcribe(audio).await?;
    let summary = if job.duration_ms > SUMMARY_MIN_MS && !transcript.is_empty() {
        // Same semaphore as @ia and the unread summary (inside the provider).
        match state.ai.complete(context::build_voice_summary_request(&transcript)).await {
            Ok(answer) => Some(answer.content),
            Err(error) => {
                tracing::warn!(%error, message_id = %job.message_id, "voice summary failed, transcript kept");
                None
            }
        }
    } else {
        None
    };
    Ok((transcript, summary))
}

/// Stores the final state and emits `message.updated` (edited_at untouched). Does nothing when the
/// message was deleted meanwhile (its transcript row is gone).
async fn finish(state: &AppState, message_id: Uuid, status: &str, transcript: Option<&str>, summary: Option<&str>) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let updated = sqlx::query(
        "UPDATE voice_transcripts SET status = $2, transcript = $3, summary = $4, updated_at = now()
         WHERE message_id = $1 AND status = 'pending'",
    )
    .bind(message_id)
    .bind(status)
    .bind(transcript)
    .bind(summary)
    .execute(&mut *tx)
    .await?;
    if updated.rows_affected() == 0 {
        return Ok(());
    }
    let message = sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
        .bind(message_id)
        .fetch_one(&mut *tx)
        .await?;
    events::emit(&mut tx, Some(message.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    tx.commit().await?;
    events::poke_conversation(state, message.conversation_id).await;
    Ok(())
}

async fn retry_later(state: &AppState, message_id: Uuid, delay_secs: i64) -> AppResult<()> {
    sqlx::query(
        "UPDATE voice_transcripts SET next_attempt_at = now() + make_interval(secs => $2), updated_at = now()
         WHERE message_id = $1 AND status = 'pending'",
    )
    .bind(message_id)
    .bind(delay_secs as f64)
    .execute(&state.db)
    .await?;
    Ok(())
}

/// Runs one due transcription, if any; returns whether there was one. Public for the tests.
pub async fn run_once(state: &AppState) -> AppResult<bool> {
    let Some(job) = claim(state).await? else { return Ok(false) };
    match attempt(state, &job).await {
        Ok((transcript, summary)) => finish(state, job.message_id, "done", Some(&transcript), summary.as_deref()).await?,
        Err(error) => {
            let n = job.attempts.max(1) as usize;
            tracing::warn!(%error, message_id = %job.message_id, attempt = n, "voice transcription failed");
            match RETRY_DELAYS_SECS.get(n - 1) {
                Some(&delay) => retry_later(state, job.message_id, delay).await?,
                None => finish(state, job.message_id, "failed", None, None).await?,
            }
        }
    }
    Ok(true)
}

/// Started from `main` when a transcription service is configured. Not a `spawn_background` task:
/// graceful shutdown must not wait for a 5-minute transcription; the lease brings it back.
pub fn spawn_transcription_task(state: AppState) {
    tokio::spawn(async move {
        loop {
            match run_once(&state).await {
                Ok(true) => {}
                Ok(false) => tokio::time::sleep(IDLE_POLL).await,
                Err(error) => {
                    tracing::error!(%error, "transcription pass failed");
                    tokio::time::sleep(IDLE_POLL).await;
                }
            }
        }
    });
}
```

`server/src/transcription/mod.rs` : `pub mod worker;`.

`server/src/main.rs`, après `app::spawn_king_task(state.clone());` :

```rust
    if state.transcriber.enabled() {
        bijsender::transcription::worker::spawn_transcription_task(state.clone());
    }
```

(Le `if !state.transcriber.enabled() { warn }` de la tâche 5 peut devenir le `else` de ce `if`.)

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test --test voice_transcription_test && cargo test --lib ai::context && cargo test`
Expected: PASS.

- [ ] **Step 6: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/src/transcription server/src/ai/context.rs server/src/main.rs server/tests/voice_transcription_test.rs
git commit -m "feat(server): background transcription with retries and summary over a minute (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 8: Vocaux dans le contexte de l'IA et dans les notifications

**Files:**
- Modify: `server/src/ai/context.rs` (`ContextMessage`, `format_line`, tests)
- Modify: `server/src/ai/mod.rs` (`load_recent`)
- Modify: `server/src/push/fanout.rs` (`build_alert`, `new_message`, tests)
- Modify: `server/tests/voice_transcription_test.rs` (deux tests de bout en bout)

**Interfaces:**
- Consumes: `media::audio::format_duration` (tâche 2), `run_once` (tâche 7), `MessageDto.voice` (tâche 1).
- Produces: `ContextMessage.voice_duration_ms: Option<i32>`, `ContextMessage.voice_transcript: Option<String>` (texte seulement si `done`) ; `build_alert(author, conversation_kind, conversation_title, message_kind, body, voice_duration_ms: Option<i64>) -> (String, String)`.

- [ ] **Step 1: Écrire les tests qui échouent**

Dans les tests de `server/src/ai/context.rs`, le helper `msg` gagne `voice_duration_ms: None, voice_transcript: None,` et on ajoute :

```rust
    #[test]
    fn voice_lines_show_duration_and_transcript_when_ready() {
        let mut v = msg(6, "Alice", "");
        v.kind = "voice".into();
        v.voice_duration_ms = Some(42_000);
        assert_eq!(format_line(&v).unwrap(), "[2026-09-30 14:05] Alice: [vocal 0:42]");
        v.voice_transcript = Some("On part samedi à 8h.".into());
        assert_eq!(format_line(&v).unwrap(), "[2026-09-30 14:05] Alice: [vocal 0:42] On part samedi à 8h.");
        v.voice_transcript = Some("   ".into());
        assert_eq!(format_line(&v).unwrap(), "[2026-09-30 14:05] Alice: [vocal 0:42]", "silence");
        v.voice_transcript = Some("x".repeat(1500));
        assert!(format_line(&v).unwrap().ends_with('…'));
    }
```

Dans les tests de `server/src/push/fanout.rs`, ajouter `, None` en dernier argument des quatre appels existants à `build_alert`, et :

```rust
    #[test]
    fn voice_body_shows_the_duration() {
        assert_eq!(build_alert("Alice", "direct", None, "voice", "", Some(42_000)).1, "🎤 Message vocal (0:42)");
        assert_eq!(build_alert("Alice", "direct", None, "voice", "", None).1, "🎤 Message vocal (0:00)");
    }
```

Dans `server/tests/voice_transcription_test.rs`, ajouter :

```rust
#[tokio::test]
async fn ia_reads_the_transcript_of_earlier_voice_messages() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let group = app.create_group(&alice, "Famille", &[bot]).await;
    let upload = app.upload_voice(&alice).await;
    let duration = bijsender::media::audio::format_duration(upload["duration_ms"].as_i64().unwrap());
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.send_voice(&alice, group, media).await;
    app.whisper.set_response(Ok("On part samedi à 8h.".into()));
    assert!(run_once(&app.state).await.unwrap());
    app.send_text(&alice, group, "@ia on part quand ?").await;
    app.wait_bot_messages(group, 1).await;
    let prompt = &app.ai.calls().last().unwrap().messages[0].content;
    assert!(prompt.contains(&format!("Alice: [vocal {duration}] On part samedi à 8h.")), "{prompt}");
}

#[tokio::test]
async fn the_push_says_voice_message_and_the_transcript_sends_none() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let token = app.auth_post(&bob, "/devices/push-token").json(&serde_json::json!({ "apns_token": "tok-bob" })).send().await.unwrap();
    assert_eq!(token.status(), 204);
    let conv = app.create_direct(&alice, bob.user_id).await;
    let upload = app.upload_voice(&alice).await;
    let duration = bijsender::media::audio::format_duration(upload["duration_ms"].as_i64().unwrap());
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.send_voice(&alice, conv, media).await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].alert.as_ref().unwrap().body, format!("🎤 Message vocal ({duration})"));
    assert!(run_once(&app.state).await.unwrap());
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.push.sent().len(), 1, "no new notification when the transcript arrives");
}
```

- [ ] **Step 2: Lancer, ça doit échouer**

Run: `cd server && cargo test --lib ai::context push::fanout && cargo test --test voice_transcription_test`
Expected: FAIL à la compilation (champs `voice_duration_ms` inconnus, mauvais nombre d'arguments).

- [ ] **Step 3: Contexte de l'IA**

`ContextMessage` gagne :

```rust
    /// `voice` messages: the recorded length.
    pub voice_duration_ms: Option<i32>,
    /// `voice` messages: the transcript, only once it is `done`.
    pub voice_transcript: Option<String>,
```

Dans `format_line`, le `match m.kind.as_str()` gagne, avant `_ =>` :

```rust
        "voice" => {
            let duration = crate::media::audio::format_duration(m.voice_duration_ms.unwrap_or(0) as i64);
            match m.voice_transcript.as_deref().map(str::trim).filter(|t| !t.is_empty()) {
                Some(text) => format!("[vocal {duration}] {}", truncate(text, MAX_LINE_CHARS)),
                None => format!("[vocal {duration}]"),
            }
        }
```

Mettre à jour la doc de `format_line` : « `[…] Alice: [vocal 0:42] texte` for voice messages (their summary is not used). »

Dans `server/src/ai/mod.rs`, la requête de `load_recent` devient :

```rust
        "SELECT m.seq, m.author_id, u.display_name AS author_name, m.kind, m.body, m.created_at, (m.deleted_at IS NOT NULL) AS deleted,
                md.duration_ms AS voice_duration_ms,
                CASE WHEN vt.status = 'done' THEN vt.transcript END AS voice_transcript
         FROM messages m JOIN users u ON u.id = m.author_id
         LEFT JOIN media md ON md.id = m.media_id AND m.kind = 'voice'
         LEFT JOIN voice_transcripts vt ON vt.message_id = m.id
         WHERE m.conversation_id = $1 AND {seq_filter}
         ORDER BY m.seq DESC LIMIT $3"
```

- [ ] **Step 4: Notifications**

Dans `server/src/push/fanout.rs`, `build_alert` devient :

```rust
/// (title, body) of the notification for a new message. `voice_duration_ms`: for `voice` messages.
pub fn build_alert(
    author: &str,
    conversation_kind: &str,
    conversation_title: Option<&str>,
    message_kind: &str,
    body: &str,
    voice_duration_ms: Option<i64>,
) -> (String, String) {
    let title = match (conversation_kind, conversation_title) {
        ("group", Some(t)) => format!("{author} dans {t}"),
        _ => author.to_string(),
    };
    let body = match message_kind {
        "image" => "📷 Photo".to_string(),
        "voice" => format!("🎤 Message vocal ({})", crate::media::audio::format_duration(voice_duration_ms.unwrap_or(0))),
        _ if body.chars().count() > BODY_MAX_CHARS => {
            let mut b: String = body.chars().take(BODY_MAX_CHARS).collect();
            b.push('…');
            b
        }
        _ => body.to_string(),
    };
    (title, body)
}
```

Et l'appel dans `new_message` :

```rust
    let voice_ms = message.voice.as_ref().map(|v| v.0.duration_ms);
    let (title, body) = build_alert(&author_name, &conv_kind, conv_title.as_deref(), &message.kind, &message.body, voice_ms);
```

(Pas de recherche de mention dans un vocal : `message.body` est vide, `crate::mentions::mentioned` ne trouve rien.)

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test --lib ai::context push::fanout && cargo test --test voice_transcription_test && cargo test`
Expected: PASS (dont `ai_test`, `push_test`).

- [ ] **Step 6: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/src/ai server/src/push/fanout.rs server/tests/voice_transcription_test.rs
git commit -m "feat(server): voice messages in the AI context and push body (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 9: Conservation des fichiers audio (`VOICE_AUDIO_RETENTION_DAYS`)

**Files:**
- Create: `server/src/media/retention.rs`
- Modify: `server/src/media/mod.rs` (`pub mod retention;`)
- Modify: `server/src/app.rs` (`spawn_retention_task`)
- Create: `server/tests/voice_retention_test.rs`

**Interfaces:**
- Consumes: `Config.voice_audio_retention_days` (tâche 4), `410 gone` (tâche 3), `run_once` (tâche 7).
- Produces: `media::retention::expire_voice_audio(state: &AppState, days: u32) -> AppResult<u64>` (nombre de fichiers expirés).

- [ ] **Step 1: Écrire les tests qui échouent**

`server/tests/voice_retention_test.rs` :

```rust
mod common;

use bijsender::{media::retention::expire_voice_audio, transcription::worker::run_once};
use common::{assert_error, Session, TestApp};
use uuid::Uuid;

/// Alice sends a voice message in `conv`, transcribed; returns its media id.
async fn voice(app: &TestApp, alice: &Session, conv: Uuid) -> Uuid {
    let upload = app.upload_voice(alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    assert_eq!(app.send_voice(alice, conv, media).await.status(), 201);
    assert!(run_once(&app.state).await.unwrap());
    media
}

async fn backdate(app: &TestApp, media: Uuid, days: i32) {
    sqlx::query("UPDATE media SET created_at = now() - make_interval(days => $2) WHERE id = $1")
        .bind(media).bind(days).execute(&app.db).await.unwrap();
}

async fn file_exists(app: &TestApp, media: Uuid) -> bool {
    let path: String = sqlx::query_scalar("SELECT path FROM media WHERE id = $1").bind(media).fetch_one(&app.db).await.unwrap();
    app.media_dir.path().join(path).exists()
}

#[tokio::test]
async fn audio_is_kept_forever_by_default() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = voice(&app, &alice, conv).await;
    backdate(&app, media, 4000).await;
    assert_eq!(expire_voice_audio(&app.state, app.state.config.voice_audio_retention_days).await.unwrap(), 0);
    assert!(file_exists(&app, media).await);
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap().status(), 200);
}

#[tokio::test]
async fn old_audio_expires_and_the_transcript_stays() {
    let app = TestApp::spawn_with(|c| c.voice_audio_retention_days = 30).await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let old = voice(&app, &alice, conv).await;
    let recent = voice(&app, &alice, conv).await;
    backdate(&app, old, 31).await;
    backdate(&app, recent, 29).await;

    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 1);
    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 0, "once only");
    assert!(!file_exists(&app, old).await);
    assert!(file_exists(&app, recent).await);
    assert_error(app.auth_get(&bob, &format!("/media/{old}")).send().await.unwrap(), 410, "gone").await;
    assert_error(app.auth_get(&alice, &format!("/media/{old}")).send().await.unwrap(), 410, "gone").await;
    assert_eq!(app.auth_get(&bob, &format!("/media/{recent}")).send().await.unwrap().status(), 200);

    let messages = app.messages(&bob, conv).await;
    assert_eq!(messages[0]["voice"]["audio_expired"], true);
    assert_eq!(messages[0]["voice"]["status"], "done");
    assert_eq!(messages[0]["voice"]["transcript"], "Transcription de test");
    assert!(messages[0]["voice"]["duration_ms"].as_i64().unwrap() > 0);
    assert_eq!(messages[1]["voice"]["audio_expired"], false);
}

#[tokio::test]
async fn photos_never_expire() {
    let app = TestApp::spawn_with(|c| c.voice_audio_retention_days = 1).await;
    let alice = app.register("Alice").await;
    let photo = app.insert_media(alice.user_id).await;
    backdate(&app, photo, 400).await;
    assert_eq!(expire_voice_audio(&app.state, 1).await.unwrap(), 0);
}
```

- [ ] **Step 2: Lancer, ça doit échouer**

Run: `cd server && cargo test --test voice_retention_test`
Expected: FAIL à la compilation (`retention` introuvable).

- [ ] **Step 3: Implémentation**

`server/src/media/retention.rs` :

```rust
//! `VOICE_AUDIO_RETENTION_DAYS` (#14): deletes old voice audio files, keeps the messages.
use crate::{error::AppResult, state::AppState};

/// Deletes the audio files of voice recordings older than `days` and marks them expired. `0` keeps
/// everything (the default). The message, its duration, transcript and summary stay; the apps learn
/// it from `voice.audio_expired` or a 410 (no event). A file that cannot be deleted is only logged.
pub async fn expire_voice_audio(state: &AppState, days: u32) -> AppResult<u64> {
    if days == 0 {
        return Ok(0);
    }
    let paths: Vec<(String,)> = sqlx::query_as(
        "UPDATE media SET expired_at = now()
         WHERE duration_ms IS NOT NULL AND expired_at IS NULL
           AND created_at < now() - make_interval(days => $1::int)
         RETURNING path",
    )
    .bind(days as i32)
    .fetch_all(&state.db)
    .await?;
    for (path,) in &paths {
        if let Err(error) = state.media.delete(path).await {
            tracing::warn!(%error, key = %path, "expired voice file not deleted");
        }
    }
    Ok(paths.len() as u64)
}
```

`server/src/media/mod.rs` : `pub mod retention;`.

`server/src/app.rs`, dans la boucle de `spawn_retention_task`, après le `match` de `purge_old_events` :

```rust
            match crate::media::retention::expire_voice_audio(&state, state.config.voice_audio_retention_days).await {
                Ok(n) if n > 0 => tracing::info!(expired = n, "voice audio files deleted"),
                Ok(_) => {}
                Err(e) => tracing::error!(error = %e, "voice audio expiry failed"),
            }
```

et sa doc : « Daily purge of events older than the retention window, and of voice audio files past `VOICE_AUDIO_RETENTION_DAYS`. Called from main only. »

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test voice_retention_test && cargo test`
Expected: PASS.

- [ ] **Step 5: Clippy et commit**

```bash
cd server && cargo clippy --all-targets -- -D warnings && cd ..
git add server/src/media server/src/app.rs server/tests/voice_retention_test.rs
git commit -m "feat(server): delete voice audio after VOICE_AUDIO_RETENTION_DAYS, keep transcripts (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 10: Contrat d'API (fixtures et doc) et README du serveur

**Files:**
- Create: `contract/fixtures/upload_voice.json`, `contract/fixtures/voice_message_pending.json`, `contract/fixtures/voice_message.json`
- Modify: `server/tests/contract_test.rs`
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`
- Modify: `server/README.md`

**Interfaces:**
- Consumes: tout ce qui précède. Les clients du plan 2 décodent ces trois fixtures.

- [ ] **Step 1: Fixtures**

`contract/fixtures/upload_voice.json` :

```json
{"id":"6f5e4d3c-2b1a-4f0e-9d8c-7b6a5f4e3d2c","width":0,"height":0,"size":17370,"mime":"audio/mp4","duration_ms":42000}
```

`contract/fixtures/voice_message_pending.json` :

```json
{"id":"a0000000-0000-4000-8000-000000000007","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":6,"author_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","kind":"voice","body":"","media_id":"6f5e4d3c-2b1a-4f0e-9d8c-7b6a5f4e3d2c","reply_to_id":null,"client_id":"7d6e5f4a-3b2c-4d1e-8f9a-0b1c2d3e4f5a","created_at":"2026-09-30T15:05:00.5Z","edited_at":null,"deleted_at":null,"voice":{"duration_ms":42000,"status":"pending","transcript":null,"summary":null,"audio_expired":false}}
```

`contract/fixtures/voice_message.json` :

```json
{"id":"a0000000-0000-4000-8000-000000000008","conversation_id":"c0000000-0000-4000-8000-00000000000a","seq":7,"author_id":"8a1f7c2e-3b4d-4e5f-9a6b-7c8d9e0f1a2b","kind":"voice","body":"","media_id":"7a6b5c4d-3e2f-4a1b-8c9d-0e1f2a3b4c5d","reply_to_id":null,"client_id":"8e7f6a5b-4c3d-4e2f-9a0b-1c2d3e4f5a6b","created_at":"2026-09-30T15:06:00Z","edited_at":null,"deleted_at":null,"voice":{"duration_ms":90000,"status":"done","transcript":"Je serai là samedi vers 19h avec les desserts, et je ramène aussi des boissons pour tout le monde.","summary":"Léa arrive samedi vers 19h avec les desserts et des boissons.","audio_expired":false}}
```

- [ ] **Step 2: Scénario du contrat (le test échoue tant qu'il manque)**

Dans `server/tests/contract_test.rs`, ajouter `use common::VOICE_M4A;` aux imports (ou `common::{Session, TestApp, BOT_ID, VOICE_M4A}`), puis :

```rust
#[tokio::test]
async fn voice_upload_and_messages_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let part = reqwest::multipart::Part::bytes(VOICE_M4A.to_vec()).file_name("vocal.m4a").mime_str("audio/mp4").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "voice").part("file", part);
    let upload = json_of(app.auth_post(&w.lea, "/media").multipart(form).send().await.unwrap(), 201).await;
    assert_matches_fixture("upload_voice", &upload);
    let media_id: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    // Over a minute, so that a summary is made and its type checked.
    sqlx::query("UPDATE media SET duration_ms = 90000 WHERE id = $1").bind(media_id).execute(&app.db).await.unwrap();

    let send = json!({"client_id": Uuid::new_v4(), "kind": "voice", "media_id": media_id});
    let sent = json_of(app.auth_post(&w.lea, &format!("/conversations/{}/messages", w.group)).json(&send).send().await.unwrap(), 201).await;
    assert_matches_fixture("voice_message_pending", &sent);

    app.whisper.set_response(Ok("Je serai là samedi vers 19h avec les desserts.".into()));
    app.ai.set_response(Ok("Léa arrive samedi vers 19h avec les desserts.".into()));
    assert!(bijsender::transcription::worker::run_once(&app.state).await.unwrap());
    let done = app.messages(&w.tom, w.group).await.last().unwrap().clone();
    assert_eq!(done["voice"]["status"], "done");
    assert!(done["voice"]["summary"].is_string());
    assert_matches_fixture("voice_message", &done);
}
```

Run: `cd server && cargo test --test contract_test`
Expected: PASS (si une fixture ne correspond pas, le message du test nomme la clé fautive ; corriger la fixture, pas le serveur).

- [ ] **Step 3: Contrat écrit**

Dans `docs/superpowers/research/2026-09-30-server-api.md` :

1. `### GET /health (public)` : remplacer la ligne de réponse par
   `200 (or 503 if DB down): {"status":"ok|degraded|down","db":"ok|down","ai":"<ok|down|disabled>","transcription":"ok|down|off","version":string,"started_at":string}`, et ajouter : « `transcription` (#14) : `off` sans `WHISPER_URL`, `down` quand whisper-server ne répond pas ; il ne change jamais `status`. Absent d'un serveur antérieur au 2026-10. »
2. `### POST /media` : `purpose` accepte `voice` (« `message` (default), `avatar` or `voice` ») et ajouter les puces :
   - « `purpose=voice` (#14) : AAC dans un conteneur MP4 (`.m4a`, MP4 fragmenté accepté, comme `MediaRecorder` dans un navigateur), au plus 5 Mio (413 `media_too_large`) et 5:05 (400 `audio_too_long`). Autre chose : 400 `invalid_audio`. Stocké tel quel, jamais réencodé. 201 : `{"id","width":0,"height":0,"size":int,"mime":"audio/mp4","duration_ms":int}`. Le média ne sert qu'à un message `voice` (ni photo, ni avatar), une seule fois. »
   - La réponse 201 d'une photo gagne `"duration_ms":null`.
3. `### GET /media/{id} and GET /media/{id}/thumb` : remplacer « 200 body = JPEG bytes. Headers: `Content-Type: image/jpeg` » par « 200 body = the file (`Content-Type` = the media's type: `image/jpeg`, or `audio/mp4` for a voice recording, which has no thumbnail: `/thumb` serves the same file) », puis ajouter : « Every media answers `Accept-Ranges: bytes`. One `Range: bytes=a-b` (or `a-`, or `-n`) gives 206 with `Content-Range: bytes a-b/len`; a range starting past the end (or `-0`) gives 416 with `Content-Range: bytes */len` and no body; several ranges or a malformed header give the whole file (200). A voice recording whose file expired (`VOICE_AUDIO_RETENTION_DAYS`) gives 410 `gone`. »
4. `### POST /conversations/{id}/messages` : `kind` devient `"text"|"image"|"voice"`, et ajouter : « `voice` (#14) : `media_id` obligatoire, un vocal (`POST /media` `purpose=voice`) envoyé par l'auteur et pas encore utilisé ; `body` absent ou blanc (stocké `""`), sinon 400 `bad_request`. La réponse et `message.new` portent `voice.status = "pending"` (`"failed"` d'emblée sans service de transcription). Pas de recherche de mention (`@ia`, `@nom`) dans un vocal. Notification : « 🎤 Message vocal (0:42) ». »
5. `### PATCH /messages/{id}` : ajouter « A `voice` message: 400 `not_editable`. »
6. `### DELETE /messages/{id}` : ajouter « A deleted voice message has `voice: null`; its transcript is deleted. »
7. `## 3. DTOs` : MessageDto gagne `"voice":VoiceDto|null` et `kind` `"text"|"image"|"system"|"voice"` ; ajouter la ligne
   « - VoiceDto (#14) : `{"duration_ms":int,"status":"pending"|"done"|"failed","transcript":string|null,"summary":string|null,"audio_expired":bool}`. `null` pour tout autre message. `transcript` : texte dès `done` (`""` = aucune parole détectée) ; `summary` : seulement pour plus de 60 s, quand l'IA l'a fait (sinon afficher la transcription entière) ; `audio_expired` : fichier effacé, `GET /media/{id}` répond 410, afficher « Audio expiré » et la transcription. Durée affichée `m:ss`, arrondie à la seconde la plus proche. Un serveur antérieur au 2026-10 omet `voice`. » ; UploadResp gagne `"duration_ms":int|null`.
8. Tableau des événements : la ligne `message.updated` devient « `message.updated` (edit, delete, and a voice transcript that is ready or failed: `edited_at` unchanged) ».
9. Tableau des codes d'erreur : ajouter `invalid_audio` | 400 | voice upload not AAC in MP4 ; `audio_too_long` | 400 | voice upload over 5:05 ; `not_editable` | 400 | PATCH of a voice message ; `gone` | 410 | audio of a voice message expired.
10. Nouvelle section avant « ## 3. DTOs », `### Voice messages (#14)` :
    « Transcription on tourllm (whisper-server, `WHISPER_URL`), in the background, one at a time: up to 4 attempts, the next one 1 min, 10 min then 1 h after a failure; then `failed`. Over 60 s, the AI also writes a summary (two sentences at most, in the language of the message). Each final state emits `message.updated` with the full MessageDto. Settings: `WHISPER_URL`, `WHISPER_TIMEOUT_SECS` (300), `VOICE_AUDIO_RETENTION_DAYS` (empty or 0: keep audio forever). »

- [ ] **Step 4: README du serveur**

Dans `server/README.md`, après la section `## IA`, ajouter :

```markdown
## Messages vocaux

Spec : `docs/superpowers/specs/2026-10-12-voice-messages-design.md` (#14).

- `POST /media` avec `purpose=voice` : `.m4a` (AAC), 5 Mio et 5:05 au plus, stocké tel quel.
- Transcription par une tâche de fond (`src/transcription/worker.rs`) qui appelle `whisper-server`
  sur la tour par la porte Ollama : `WHISPER_URL` (ex. `http://<ip-tailscale>:11435/whisper/inference`),
  même `AI_PROXY` et `AI_TOKEN`. Sans `WHISPER_URL`, les vocaux marchent sans transcription (`/health`
  répond `"transcription": "off"`).
- `WHISPER_TIMEOUT_SECS` (défaut 300) : environ 25 s par minute de vocal sur la tour.
- `VOICE_AUDIO_RETENTION_DAYS` : vide ou 0 (défaut), les fichiers audio sont gardés ; sinon la tâche
  quotidienne efface ceux des vocaux plus anciens (transcription et résumé gardés, `GET /media/{id}` → 410).
- Fixture de test : `tests/fixtures/voice-2s.m4a` (et sa version fragmentée), générée par `say`,
  `afconvert -f m4af -d aac@44100 -b 48000 -c 1` et `ffmpeg -movflags frag_keyframe+empty_moov`.
```

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: PASS (`every_fixture_is_checked_against_the_server` compris).

- [ ] **Step 6: Commit**

```bash
git add contract/fixtures server/tests/contract_test.rs docs/superpowers/research/2026-09-30-server-api.md server/README.md
git commit -m "docs(contract): voice messages, uploads, ranges and transcription (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 11: Tour : service Whisper et route dans la porte

La route de la porte ci-dessous a été essayée avec Caddy 2.11 et deux faux serveurs avant d'écrire ce plan : 401 sans secret, 200 avec, `GET /whisper/health` 200, `GET /whisper/inference` et `POST /inference` 403, 5,5 Mo accepté et 6,5 Mo refusé (413) sur `/whisper/inference`, 5 Mo toujours refusé sur `/api/chat`, `Authorization` retiré avant le serveur.

**Files:**
- Create: `deploy/home/install-whisper.sh`, `deploy/home/bije-whisper.service`
- Modify: `deploy/home/ollama-gate.Caddyfile`
- Modify: `deploy/home/check-ollama-gate.sh`
- Modify: `deploy/checks/fake_ollama.py`
- Modify: `deploy/tests/ollama_gate_test.sh`
- Modify: `deploy/lib.sh` (`render_env`), `deploy/tests/lib_test.sh`
- Modify: `deploy/README.md`

**Interfaces:**
- Consumes: `WhisperClient` (tâche 5) appelle `POST <gate>/whisper/inference` et `GET <gate>/whisper/health`.
- Produces: service `bije-whisper` (`127.0.0.1:8178`), variable Caddy `BIJE_WHISPER_UPSTREAM` (défaut `127.0.0.1:8178`), `.env` de production avec `WHISPER_URL`, `WHISPER_TIMEOUT_SECS`, `VOICE_AUDIO_RETENTION_DAYS`.

- [ ] **Step 1: Faux serveur et tests de la porte (ils échouent)**

`deploy/checks/fake_ollama.py` : la docstring dit aussi « and like whisper-server on /inference and /health », et le choix de la réponse devient :

```python
        if self.path == "/api/tags":
            payload = {"models": [{"name": "qwen3.5:27b"}]}
        elif self.path == "/inference":
            payload = {"text": " ok"}
        elif self.path == "/health":
            payload = {"status": "ok"}
        else:
            payload = {"message": {"role": "assistant", "content": "ok"}, "done": True}
```

Dans `deploy/tests/ollama_gate_test.sh` :

- `local` gagne `wh wh_pid` ; après `up="$(free_port)"; gate="$(free_port)"`, ajouter `wh="$(free_port)"`.
- Après le lancement du faux Ollama :

```bash
  python3 "$DEPLOY_DIR/checks/fake_ollama.py" "$wh" "$TMP/whisper.log" &
  wh_pid=$!
```

- Ajouter `BIJE_WHISPER_UPSTREAM="127.0.0.1:$wh"` à la ligne `env … "$run"` de la porte, et à la boucle d'attente la condition `&& [ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "http://127.0.0.1:$wh/")" != 000 ]`.
- Après le contrôle `porte : corps de plus de 4 Mo refusé`, ajouter :

```bash
  code="$(head -c 5500000 /dev/zero | curl -s -o /dev/null -w '%{http_code}' -m 10 -H "Authorization: Bearer $token" -F "file=@-;filename=v.m4a" "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : Whisper accepte 5,5 Mo" eq "$code" 200
  code="$(head -c 6500000 /dev/zero | curl -s -o /dev/null -w '%{http_code}' -m 10 -H "Authorization: Bearer $token" -F "file=@-;filename=v.m4a" "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : Whisper refuse plus de 6 Mo" eq "$code" 413
  # From here on, the fake Whisper log must hold only the authorized calls.
  : >"$TMP/whisper.log"
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -F "file=@$DEPLOY_DIR/../server/tests/fixtures/voice-2s.m4a" -F response_format=json "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : POST /whisper/inference avec secret transmis" eq "$code" 200
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -F "file=@$DEPLOY_DIR/../server/tests/fixtures/voice-2s.m4a" "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : POST /whisper/inference sans secret refusé" eq "$code" 401
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d x "http://127.0.0.1:$gate/inference")"
  check "porte : /inference sans préfixe refusé" eq "$code" 403
  check "porte : Whisper reçoit /inference sans le secret" eq "$(cat "$TMP/whisper.log")" "POST /inference auth=None"
```

- Dans `kill`/`wait` de fin, ajouter `"$wh_pid"`.

Run: `deploy/tests/run.sh`
Expected: FAIL sur les contrôles Whisper (403 au lieu de 200).

- [ ] **Step 2: Caddyfile**

`deploy/home/ollama-gate.Caddyfile` : l'en-tête dit « Only the Bije server (shared secret) gets through, and only to POST /api/chat and GET /api/tags (Ollama), POST /whisper/inference and GET /whisper/health (whisper-server, voice messages #14). » ; remplacer le bloc `request_body { max_size 4MB }` et la suite par :

```caddyfile
	# A voice message is at most 5 MiB (the server checks it): 6 MB on the Whisper path, 4 MB elsewhere.
	@whisper_path path /whisper/inference
	@not_whisper_path not path /whisper/inference
	request_body @not_whisper_path {
		max_size 4MB
	}
	request_body @whisper_path {
		max_size 6MB
	}

	@unauthorized not header Authorization "Bearer {$BIJE_AI_TOKEN}"
	@allowed expression `({method} == "POST" && {path} == "/api/chat") || ({method} == "GET" && {path} == "/api/tags")`
	@whisper expression `({method} == "POST" && {path} == "/whisper/inference") || ({method} == "GET" && {path} == "/whisper/health")`

	# route keeps the written order (Caddy would otherwise sort directives): secret, allow lists, refusal.
	route {
		respond @unauthorized 401
		reverse_proxy @allowed {$BIJE_OLLAMA_UPSTREAM:127.0.0.1:11434} {
			# Ollama rejects unknown Host headers when it listens on loopback only.
			header_up Host {upstream_hostport}
			header_up -Authorization
		}
		# whisper-server (bije-whisper.service) serves /inference and /health on 127.0.0.1:8178.
		route @whisper {
			uri strip_prefix /whisper
			reverse_proxy {$BIJE_WHISPER_UPSTREAM:127.0.0.1:8178} {
				header_up -Authorization
			}
		}
		respond 403
	}
```

Run: `deploy/tests/run.sh`
Expected: les contrôles de la porte passent, sauf « contrôles complets OK » tant que `check-ollama-gate.sh` n'est pas à jour (il passe déjà s'il ne teste pas encore Whisper).

- [ ] **Step 3: Contrôle de la porte**

Dans `deploy/home/check-ollama-gate.sh`, après la création de `HDR` :

```bash
WAV="$(mktemp)"
trap 'rm -f "$HDR" "$WAV"' EXIT
# One second of silence, 16 kHz mono: whisper-server (--convert) reads WAV too.
python3 - "$WAV" <<'PY'
import sys, wave
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(16000)
    w.writeframes(b"\0\0" * 16000)
PY
```

(supprimer l'ancien `trap 'rm -f "$HDR"' EXIT`), et avant le verdict final :

```bash
# Whisper (voice messages, #14), behind the same secret.
expect 401 "sans secret, Whisper refusé" POST /whisper/inference -F "file=@$WAV" -F response_format=json
expect 403 "avec le secret, GET /whisper/inference refusé" GET /whisper/inference -H @"$HDR"
expect 403 "avec le secret, POST /inference sans préfixe refusé" POST /inference -H @"$HDR" -F "file=@$WAV"
expect 200 "avec le secret, santé de Whisper" GET /whisper/health -H @"$HDR"
text="$(curl -sS -m 120 -H @"$HDR" -F "file=@$WAV" -F response_format=json "$URL/whisper/inference" 2>&1)"
if grep -q '"text"' <<<"$text"; then pass "avec le secret, Whisper transcrit"; else fail "avec le secret, Whisper : $text"; fi
```

Mettre à jour l'en-tête : « Never starts a generation; transcribes one second of silence. »

Run: `deploy/tests/run.sh`
Expected: `ALL OK` (avec Caddy installé ; sinon « skip - porte »).

- [ ] **Step 4: Service et script d'installation**

`deploy/home/bije-whisper.service` :

```ini
[Unit]
Description=Bije: Whisper transcription of voice messages (whisper.cpp whisper-server, 127.0.0.1:8178, CPU)
Wants=network-online.target
After=network-online.target

[Service]
ExecStart=/opt/bije-whisper/bin/whisper-server --host 127.0.0.1 --port 8178 -m /opt/bije-whisper/models/ggml-large-v3-turbo-q5_0.bin -t 16 -mc 0 -l auto --convert
# --convert runs ffmpeg and writes a temporary WAV in the working directory.
WorkingDirectory=/var/lib/bije-whisper
StateDirectory=bije-whisper
DynamicUser=yes
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
# Below Ollama's priority: a transcription can wait, an @ia answer is awaited.
Nice=5
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
```

`deploy/home/install-whisper.sh` (exécutable, `chmod 755`) :

```bash
#!/usr/bin/env bash
# Installs or updates the Whisper service on tourllm (voice messages, #14,
# docs/superpowers/specs/2026-10-12-voice-messages-design.md). Run as root from a copy of deploy/home/:
#   sudo ./install-whisper.sh
# Builds whisper.cpp's whisper-server at a pinned tag (static, CPU), downloads the model and installs
# bije-whisper.service on 127.0.0.1:8178. The Ollama gate forwards POST /whisper/inference to it: run
# install-ollama-gate.sh afterwards.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TAG=v1.9.5                 # bump on purpose, then re-run this script
MODEL=large-v3-turbo-q5_0  # about 550 MB; measured choice, see the spec
ROOT=/opt/bije-whisper
PORT=8178
die() { echo "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "à lancer avec sudo"
[ -f "$HERE/bije-whisper.service" ] || die "fichier manquant : $HERE/bije-whisper.service"

apt-get install -y build-essential cmake ffmpeg git curl

install -d -m 755 "$ROOT" "$ROOT/bin" "$ROOT/models"
[ -d "$ROOT/src/.git" ] || git clone https://github.com/ggml-org/whisper.cpp.git "$ROOT/src"
git -C "$ROOT/src" fetch --tags --force origin
git -C "$ROOT/src" -c advice.detachedHead=false checkout --force "$TAG"
# Static: with shared libraries the program crashed at start (spec, « Compilation »). CPU only: the
# graphics card stays with gemma.
cmake -S "$ROOT/src" -B "$ROOT/src/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_BUILD_TESTS=OFF -DGGML_CUDA=OFF
cmake --build "$ROOT/src/build" --config Release -j "$(nproc)" --target whisper-server
install -m 755 "$ROOT/src/build/bin/whisper-server" "$ROOT/bin/whisper-server"

[ -s "$ROOT/models/ggml-$MODEL.bin" ] || sh "$ROOT/src/models/download-ggml-model.sh" "$MODEL" "$ROOT/models"
[ -s "$ROOT/models/ggml-$MODEL.bin" ] || die "modèle absent : $ROOT/models/ggml-$MODEL.bin"

install -m 644 "$HERE/bije-whisper.service" /etc/systemd/system/bije-whisper.service
systemctl daemon-reload
systemctl enable bije-whisper
systemctl restart bije-whisper
# Loading the model takes a few seconds.
code=000
for _ in $(seq 1 60); do
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 2 "http://127.0.0.1:$PORT/health")"
  [ "$code" = 200 ] && break
  sleep 1
done
[ "$code" = 200 ] || die "whisper-server ne répond pas sur 127.0.0.1:$PORT/health ($code) : journalctl -u bije-whisper -n 50"
echo "Whisper $TAG prêt sur 127.0.0.1:$PORT. Ensuite : sudo ./install-ollama-gate.sh (route /whisper/inference)."
```

Vérification à faire une fois sur la tour (pas en CI) : si `/health` répond 404 avec ce tag, prendre le dernier tag stable de whisper.cpp qui a la route `GET /health` dans `examples/server/server.cpp`, changer `TAG` et relancer.

Run: `bash -n deploy/home/install-whisper.sh && (command -v shellcheck >/dev/null && shellcheck deploy/home/install-whisper.sh deploy/home/check-ollama-gate.sh || true)`
Expected: aucune erreur.

- [ ] **Step 5: `.env` de production**

Dans `deploy/lib.sh`, `render_env`, après `AI_NUM_CTX=16384` :

```
WHISPER_URL=http://${OLLAMA_TS_IP}:11435/whisper/inference
WHISPER_TIMEOUT_SECS=300
VOICE_AUDIO_RETENTION_DAYS=
```

Dans `deploy/tests/lib_test.sh`, après les contrôles existants de `ENV_OUT` :

```bash
check "render_env : WHISPER_URL par la porte" grep -q '^WHISPER_URL=http://.*:11435/whisper/inference$' <<<"$ENV_OUT"
check "render_env : délai de Whisper" grep -qx 'WHISPER_TIMEOUT_SECS=300' <<<"$ENV_OUT"
check "render_env : audio gardé par défaut" grep -qx 'VOICE_AUDIO_RETENTION_DAYS=' <<<"$ENV_OUT"
```

- [ ] **Step 6: README du déploiement**

Dans `deploy/README.md`, après la section « Porte Ollama (tourllm) », ajouter :

```markdown
## Service Whisper (tourllm, messages vocaux)

Transcription des vocaux (#14) : `whisper-server` de whisper.cpp (tag figé dans `install-whisper.sh`),
modèle `ggml-large-v3-turbo-q5_0`, sur le processeur (16 threads, langue détectée), à côté d'Ollama.
Écoute sur `127.0.0.1:8178` seulement ; la porte transmet `POST /whisper/inference` et
`GET /whisper/health` (même secret, corps jusqu'à 6 Mo). Environ 25 s par minute de vocal.

- Installation ou mise à jour (avant la porte, qui vérifie aussi Whisper) :
  `. deploy/deploy.env && scp deploy/home/{install-whisper.sh,bije-whisper.service} "$HOME_SSH":/tmp/`
  puis `ssh -t "$HOME_SSH" sudo /tmp/install-whisper.sh`. Ensuite, recopier et relancer la porte
  (section précédente) : `check-ollama-gate` doit afficher « Whisper transcrit ».
- Fichiers : `/opt/bije-whisper/{src,bin,models}`, service `bije-whisper`, `journalctl -u bije-whisper -n 50`.
- Côté serveur Bije (`~/bije/shared/.env`) : `WHISPER_URL=http://<ip-tailscale>:11435/whisper/inference`,
  `WHISPER_TIMEOUT_SECS=300`, `VOICE_AUDIO_RETENTION_DAYS=` (vide : audio gardé ; un nombre de jours : les
  fichiers plus anciens sont effacés, la transcription reste). Un `.env` déjà en place ne change pas tout
  seul : ajouter ces trois lignes à la main (ou `deploy/bootstrap.sh --rewrite-env`), puis redémarrer le
  Service `bije` et lancer `deploy/verify.sh`. Sans `WHISPER_URL`, les vocaux marchent sans transcription.
```

- [ ] **Step 7: Lancer les tests et commit**

Run: `deploy/tests/run.sh`
Expected: `ALL OK`.

```bash
chmod 755 deploy/home/install-whisper.sh
git add deploy/home deploy/checks/fake_ollama.py deploy/tests/ollama_gate_test.sh deploy/lib.sh deploy/tests/lib_test.sh deploy/README.md
git commit -m "feat(deploy): whisper-server on tourllm behind the gate (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

### Task 12: `deploy/verify.sh` : un vocal de bout en bout

**Files:**
- Modify: `deploy/verify.sh`
- Modify: `deploy/remote/delete-probe-user.sh`
- Modify: `deploy/README.md` (section « Vérifier »)

**Interfaces:**
- Consumes: `/health` `transcription` (tâche 4), `POST /media` `purpose=voice` (tâche 3), message `voice` (tâche 6), transcription (tâche 7), fixture `server/tests/fixtures/voice-2s.m4a` (tâche 2).
- `delete-probe-user.sh` supprime désormais aussi les conversations dont la sonde est le seul humain : ses messages référencent l'utilisateur (`messages.author_id` sans `ON DELETE`), sinon sa suppression échoue.

- [ ] **Step 1: Nettoyage de la sonde**

Dans `deploy/remote/delete-probe-user.sh`, juste après le contrôle `is_probe` :

```bash
# Conversations where the probe is the only human (verify.sh's voice group): their messages reference
# the probe and would block its deletion. Messages, members and transcripts go with them (cascade).
sql "DELETE FROM conversations c
     WHERE EXISTS (SELECT 1 FROM members m WHERE m.conversation_id = c.id AND m.user_id = '$id')
       AND NOT EXISTS (SELECT 1 FROM members m JOIN users u ON u.id = m.user_id
                       WHERE m.conversation_id = c.id AND u.id <> '$id' AND u.kind = 'human')" >/dev/null
```

et compléter l'en-tête : « … with the media it uploaded and the conversations where it is the only human ».

- [ ] **Step 2: Étape vocale de `verify.sh`**

Dans `deploy/verify.sh`, l'en-tête gagne « Sends a voice message and waits for its transcript (skipped when /health says transcription off). » ; après l'étape 3 (PNG) et avant l'étape 4 (WebSocket) :

```bash
# 3b. A voice message goes through the proxy, the gate and Whisper on tourllm (#14), at most 60 s.
# Skipped when the server has no WHISPER_URL. The group and the recording go with the probe user.
transcription="$(jq -r '.transcription // "absent"' <<<"$health")"
if [ "$transcription" = off ] || [ "$transcription" = absent ]; then
  echo "--   vocal non testé (transcription : $transcription)"
else
  VOICE_FILE="$DEPLOY_DIR/../server/tests/fixtures/voice-2s.m4a"
  group="$(curl -sS -m 15 -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' \
    -d '{"kind":"group","title":"Sonde vocal","member_ids":[]}' "$BIJE_URL/conversations" | jq -r '.conversation.id // empty' || true)"
  voice_id="$(curl -sS -m 60 -H "authorization: Bearer $TOKEN" -F purpose=voice -F "file=@$VOICE_FILE;type=audio/mp4" \
    "$BIJE_URL/media" | jq -r '.id // empty' || true)"
  [ -n "$voice_id" ] && MEDIA_UPLOADED=1
  sent=""
  if [ -n "$group" ] && [ -n "$voice_id" ]; then
    sent="$(curl -sS -m 15 -H "authorization: Bearer $TOKEN" -H 'content-type: application/json' \
      -d "$(jq -n --arg m "$voice_id" '{client_id: "verify-voice", kind: "voice", media_id: $m}')" \
      "$BIJE_URL/conversations/$group/messages" || true)"
  fi
  msg_seq=""
  [ -z "$sent" ] || msg_seq="$(jq -r '.seq // empty' <<<"$sent" 2>/dev/null || true)"
  if [ -z "$msg_seq" ]; then
    fail "vocal : envoi impossible (groupe ${group:-?}, média ${voice_id:-?}, réponse $(head -c 200 <<<"$sent"))"
  else
    voice_status=pending
    for _ in $(seq 1 20); do
      sleep 3
      voice_status="$(curl -sS -m 15 -H "authorization: Bearer $TOKEN" \
        "$BIJE_URL/conversations/$group/messages?before=$((msg_seq + 1))&limit=1" | jq -r '.messages[0].voice.status // "absent"' || true)"
      [ "$voice_status" = pending ] || break
    done
    if [ "$voice_status" = done ]; then pass "vocal transcrit par la tour"; else fail "vocal : transcription « $voice_status » après 60 s (bije-whisper, porte, WHISPER_URL ?)"; fi
  fi
fi
```

(`set -euo pipefail` : chaque appel réseau finit par `|| true`, un échec devient un `KO`, pas une sortie brutale.)

- [ ] **Step 3: README**

Dans `deploy/README.md`, section « Vérifier », la puce `deploy/verify.sh` mentionne : « … envoi d'un vocal et attente de sa transcription (60 s au plus ; sauté quand `/health` dit `"transcription": "off"`) … ».

- [ ] **Step 4: Vérifier**

Run: `bash -n deploy/verify.sh deploy/remote/delete-probe-user.sh && (command -v shellcheck >/dev/null && shellcheck deploy/verify.sh deploy/remote/delete-probe-user.sh || true) && deploy/tests/run.sh`
Expected: aucune erreur, `ALL OK`.

Contrôle local facultatif (serveur lancé avec `cargo run` sur une base locale, sans `WHISPER_URL`) : `BIJE_URL=http://127.0.0.1:8080 SKIP_RATE_LIMIT=1 WS_MINUTES=0 EXPECT_AI=disabled INVITE_CMD='cd server && cargo run -q -- invite' CLEANUP_CMD=true deploy/verify.sh` doit afficher « vocal non testé (transcription : off) ». Le vrai passage se fait après le déploiement, quand la tour est prête.

- [ ] **Step 5: Commit**

```bash
git add deploy/verify.sh deploy/remote/delete-probe-user.sh deploy/README.md
git commit -m "feat(deploy): verify.sh sends a voice message and waits for its transcript (#14)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01MfKRtSMYHswYm255yAxypd"
```

---

## Fin du plan

- `cd server && cargo test && cargo clippy --all-targets -- -D warnings` et `deploy/tests/run.sh` verts.
- PR vers `develop` : « Messages vocaux, plan 1 : serveur et tour (#14) ». Le corps dit que rien ne change pour les utilisateurs tant que le plan 2 (les quatre clients, et `docs/fonctionnalites.md`) n'est pas livré, et rappelle la mise en place sur la tour (`install-whisper.sh`, puis la porte) et les trois lignes à ajouter au `.env` de production.
