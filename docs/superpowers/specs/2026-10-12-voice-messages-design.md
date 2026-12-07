# Messages vocaux, transcrits et résumés par l'IA (#14)

Date : 2026-10-12. Statut : validé à l'oral (quatre parties), à relire avant le plan.

## Objectif

Enregistrer et écouter des vocaux dans l'app, sur l'iPhone, le Mac, le web et Android. Chaque vocal est transcrit
sur la tour (Whisper), et un vocal long reçoit en plus un résumé fait par l'IA. La transcription sert à deux choses :

- la lire au lieu d'écouter : elle s'affiche sous la bulle, et le résumé la remplace au-delà d'une minute ;
- l'IA en tient compte : `@ia` et le résumé des non-lus voient ce qui a été dit.

Décisions (2026-10-12) :

1. Transcription affichée **et** donnée à l'IA.
2. Enregistrement simple, par un toucher (pas de « maintenir pour parler » en v1).
3. Durée maximale : 5 minutes.
4. Transcription sur la tour, sur le processeur, par un service à côté d'Ollama (pas sur l'appareil, pas en
   alternance avec gemma sur la carte graphique).
5. Livraison en deux plans : serveur et tour, puis les quatre clients ensemble.
6. Les fichiers audio sont gardés par défaut ; une durée de conservation se règle dans le `.env` du serveur.

Hors périmètre v1 : forme d'onde, geste « maintenir pour parler », vitesse de lecture, envoi d'un fichier audio
existant, texte joint à un vocal, modification d'un vocal, traduction.

## Ce que voient les utilisateurs

### Enregistrer

- Le bouton micro est à droite du champ de saisie quand il est vide ; dès qu'on tape du texte, il laisse la place
  au bouton Envoyer.
- Un toucher sur le micro lance l'enregistrement. La barre de saisie devient : point rouge, durée qui défile,
  boutons « Supprimer », « ⏸ » (pause et réécoute avant d'envoyer) et « Envoyer ».
- À 5:00, l'enregistrement s'arrête tout seul ; il reste à envoyer ou supprimer.
- Un vocal de moins d'une seconde n'est pas envoyé.
- La première fois, l'app demande l'accès au micro. En cas de refus, un message dit comment l'autoriser dans les
  réglages du système.
- Un vocal peut être une réponse (citation), on peut y réagir et le supprimer, comme les autres messages. Il ne
  se modifie pas.

### Écouter

- La bulle montre un bouton ▶︎, une barre de progression et la durée (« 0:42 »). Toucher la barre déplace la
  lecture.
- Un seul vocal joue à la fois ; en lancer un autre arrête le premier. Quitter la conversation arrête la lecture.

### Lire

- Sous la bulle, « Transcription… » tant qu'elle n'est pas prête, puis le texte.
- Au-delà d'une minute : « ✨ Résumé : … » et un lien « Voir la transcription » qui déplie le texte entier.
- En cas d'échec définitif : « Transcription indisponible ». Le vocal s'écoute normalement.

### Ailleurs

- Notification et aperçu dans la liste : « 🎤 Message vocal (0:42) ».
- `@ia` et le résumé des non-lus : « [vocal 0:42] transcription… » quand elle est prête, « [vocal 0:42] » sinon.

## Serveur

### Format audio

AAC dans un conteneur MP4 (`audio/mp4`, extension `.m4a`), mono, 48 kbit/s : 5 minutes font environ 1,8 Mo. C'est
le seul format que les quatre clients savent tous lire. L'iPhone, le Mac et Android l'enregistrent nativement ; sur
le web, `MediaRecorder` le produit dans Chrome, Edge et Safari. Firefox ne sait pas : il lit les vocaux mais n'en
enregistre pas.

Le serveur ne réencode pas (pas de ffmpeg sur alwaysdata). Il **vérifie** puis stocke tel quel :

- conteneur MP4 (boîte `ftyp`) avec une piste audio AAC (`mp4a`) ;
- durée lue dans `mvhd` (ou `mdhd` de la piste) : au plus 5:05 (marge pour les arrondis des clients) ;
- au plus 5 Mo.

Refus : `400 invalid_audio` (pas un m4a AAC lisible), `400 audio_too_long`, `413` au-delà de la taille.

### Envoi

- `POST /media` (route existante, multipart) accepte un champ `purpose=voice`. La réponse est celle d'une photo,
  plus `duration_ms`. Les champs `width` et `height` valent 0 pour un vocal.
- Migration (prochain numéro libre ; `0009` est réservé aux personnalités de l'IA si elles passent avant) :
  - `media.duration_ms INTEGER NULL`, `media.expired_at TIMESTAMPTZ NULL` ;
  - contrainte `messages.kind` étendue à `'voice'` ;
  - table `voice_transcripts` (ci-dessous).
- `POST /conversations/{id}/messages` avec `kind = "voice"` : `media_id` obligatoire, d'un vocal appartenant à
  l'auteur et pas encore utilisé ; `body` vide (un texte blanc est accepté et enregistré vide). Sinon `400`.
- `PATCH` d'un message `voice` : `400 not_editable`.
- `GET /media/{id}` gère `Range` (réponse `206`, `Accept-Ranges: bytes`, `Content-Range`) pour tous les médias.
  Safari et `AVPlayer` en ont besoin pour lire et se déplacer dans l'audio.
- Suppression d'un vocal, suppression de compte : même traitement que les photos.

### Conservation des fichiers audio

`VOICE_AUDIO_RETENTION_DAYS` dans le `.env` : vide ou `0` (défaut), les fichiers sont gardés pour toujours, comme les
photos. Avec un nombre de jours, la tâche de ménage quotidienne (celle de `EVENT_RETENTION_DAYS`) efface le fichier
des vocaux plus anciens et marque `media.expired_at`. Le message, sa durée, sa transcription et son résumé restent.
`GET /media/{id}` répond alors `410 gone`, et `voice.audio_expired` vaut `true` : les clients remplacent le lecteur
par « Audio expiré » et affichent la transcription entière. Pas d'événement à l'expiration : les clients l'apprennent
au prochain chargement du message ou au `410`.

### Transcription

Table `voice_transcripts` :

| Colonne | Rôle |
|---|---|
| `message_id` | clé, référence `messages(id)` (`ON DELETE CASCADE`) |
| `status` | `pending`, `done`, `failed` |
| `transcript` | texte, nul tant que pas `done` |
| `summary` | résumé, seulement si la durée dépasse 60 s |
| `attempts` | nombre d'essais |
| `next_attempt_at` | prochain essai |
| `updated_at` | |

Déroulement :

1. À l'envoi d'un vocal, une ligne `pending` est créée dans la même transaction que le message.
2. Une tâche de fond (lancée au démarrage depuis `main`, comme `spawn_retention_task`) prend les lignes dont
   `next_attempt_at` est passé, une à la fois, et envoie l'audio au service Whisper (`WHISPER_URL`).
3. Si le vocal dure plus de 60 s, elle demande ensuite un résumé à gemma (consigne courte : 2 phrases au plus,
   dans la langue du vocal). La demande passe par le même sémaphore que les autres appels à l'IA.
4. Résultat enregistré, `status = done`, puis événement `message.updated` pour la conversation. `edited_at` ne
   change pas : le message n'apparaît pas « modifié ».
5. Échec (tour injoignable, délai dépassé, réponse sans texte) : nouvel essai 1 minute, 10 minutes puis 1 heure
   plus tard, soit 4 essais en tout. Après le quatrième échec, `status = failed` et `message.updated`.
6. Une transcription vide (silence) est un succès avec un texte vide ; les clients affichent « (aucune parole
   détectée) ».
7. Le résumé qui échoue n'empêche pas la transcription : `done` sans `summary`, les clients montrent la
   transcription entière.

Sans `WHISPER_URL`, les vocaux marchent et passent directement à `failed`, sans essai.

Délais : 300 s pour la transcription (`WHISPER_TIMEOUT_SECS`, voir la mesure), le délai habituel de l'IA pour le résumé.

### API (ajouts seulement)

`MessageDto` gagne `voice` :

```json
"voice": { "duration_ms": 42000, "status": "done", "transcript": "…", "summary": null, "audio_expired": false }
```

`null` pour les autres types. Les anciennes apps lisent `kind` comme une chaîne : un vocal y apparaît comme une bulle
vide, le temps qu'elles soient mises à jour. Le contrat (`docs/superpowers/research/2026-09-30-server-api.md`) et
`contract/fixtures/` (message vocal en attente et fait, réponse de `POST /media`) sont mis à jour.

### IA et notifications

- `ai/context.rs` : une ligne `voice` devient « [vocal 0:42] transcription » (tronquée comme les autres lignes),
  ou « [vocal 0:42] » si elle n'est pas prête. Le résumé du vocal n'est pas utilisé : l'IA lit le texte.
- `push/fanout.rs` : corps « 🎤 Message vocal (0:42) ». Pas de nouvelle notification quand la transcription arrive.
- Les mentions (`@ia`, `@nom`) ne sont pas cherchées dans une transcription : parler de « ia » dans un vocal ne
  déclenche rien.

### Santé

`/health` gagne `"transcription": "ok" | "down" | "off"` (`off` sans `WHISPER_URL`), sans changer `status`.

## Tour : service Whisper

- `whisper.cpp`, son serveur HTTP `whisper-server`, modèle `ggml-large-v3-turbo-q5_0` (environ 550 Mo), sur le
  processeur. La carte graphique reste à gemma.
- Langue détectée automatiquement. Écoute sur `127.0.0.1` seulement ; `ffmpeg` installé sur la tour pour
  `--convert`.
- Service systemd `bije-whisper` dans `deploy/home/`, avec un script d'installation (compilation, modèle, service)
  sur le modèle de `install-ollama-gate.sh`.
- Passerelle existante (`ollama-gate.Caddyfile`) : deux règles de plus, `POST /whisper/inference` et
  `GET /whisper/health` (pour `/health` du serveur) vers `whisper-server`, limite de corps 6 Mo sur ce chemin. Même secret (`AI_TOKEN`), même adresse Tailscale.
- Côté serveur Bije : `WHISPER_URL` (par exemple `http://100.64.0.10:11435/whisper/inference`), qui passe par
  `AI_PROXY` et envoie `AI_TOKEN`.
- `check-ollama-gate.sh` vérifie aussi le chemin Whisper (401 sans secret, 200 avec un court fichier).

**Mesure (2026-10-12)** sur la tour (i9-14900KF, 32 threads, gemma chargée sur la carte graphique), vocal français
de 45 s, `whisper-cli` compilé en statique :

| Modèle | 8 threads | 16 threads | 24 threads |
|---|---|---|---|
| `large-v3-turbo-q5_0` | 22,5 s | 16,4 s (11,6 s en `-l fr -mc 0`) | 13,9 s |
| `medium-q5_0` | 17,9 s | 12,6 s | 10,8 s |
| `large-v3-q5_0` | | 24,7 s | |

Choix : `large-v3-turbo-q5_0`, 16 threads (la moitié de la machine, le reste pour Ollama et le système), langue
détectée, `--max-context 0` (pas de reprise du texte précédent, plus rapide et moins de répétitions). Environ 25 s
par minute de vocal, donc un peu plus de 2 minutes pour 5 minutes : `WHISPER_TIMEOUT_SECS` vaut 300 par défaut.
Qualité : texte quasi parfait (ponctuation, « 19h », « 150 euros ») ; une phrase à cheval sur la limite des 30 s a
sauté avec les trois modèles « large », pas avec `medium` : à surveiller sur de vrais vocaux, l'option VAD de
`whisper.cpp` est la piste si ça se répète.

Compilation : sans `sudo` sur la tour, `whisper.cpp` se construit avec zig (`zig cc`), cmake et ninja téléchargés,
en **statique** (`-DBUILD_SHARED_LIBS=OFF` : en partagé, chaque bibliothèque embarque sa propre libc++ et le
programme plante au lancement). `ffmpeg` : binaire statique téléchargé, pour `--convert`.

## Clients

Comportement commun : arrêt à 5:00, refus sous une seconde, un seul vocal joué à la fois, lecture arrêtée en
quittant la conversation, envoi qui suit la file des photos (relance hors ligne, `client_id`).

### iPhone et Mac

- Enregistrement : `AVAudioRecorder` (`kAudioFormatMPEG4AAC`, 44,1 kHz, mono, 48 kbit/s), session audio
  `.playAndRecord` le temps de l'enregistrement.
- Lecture : le fichier est téléchargé (`GET /media/{id}` avec le jeton, gardé en cache ; un `410` signale l'audio expiré) puis lu par `AVAudioPlayer`. Plus simple et plus sûr qu'`AVPlayer` avec un en-tête `Authorization`, option non documentée d'`AVURLAsset` ; un vocal pèse au plus 5 Mo.
- `NSMicrophoneUsageDescription` dans `project.yml` ; sur Mac, l'autorisation « audio-input » dans les
  entitlements.
- BijeKit : décodage de `voice`, colonnes dans la base locale (migration GRDB, curseur remis à zéro), aperçu
  « 🎤 Message vocal (0:42) », envoi comme une photo.

### Android

- Enregistrement : `MediaRecorder` (`MPEG_4`, `AAC`, mono, 48 kbit/s).
- Lecture : Media3 ExoPlayer, avec l'en-tête `Authorization` et les requêtes partielles.
- Permission `RECORD_AUDIO`, demandée au premier toucher sur le micro.
- Kit : même logique que BijeKit, base locale en version suivante (curseur remis à zéro).

### Web

- Enregistrement : `MediaRecorder` avec `audio/mp4` ; si `MediaRecorder.isTypeSupported('audio/mp4')` est faux, le
  micro est masqué et une infobulle sur l'emplacement l'explique (« Ton navigateur ne sait pas enregistrer de
  vocal. Chrome, Edge et Safari le savent. »).
- Lecture : `<audio>`, le cookie de session suffit.

## Tests

- Serveur :
  - validation : vrai m4a, faux fichier renommé, trop long, trop gros ;
  - `Range` : `206`, en-têtes, plage invalide (`416`) ;
  - message `voice` : média obligatoire, d'un autre utilisateur refusé, corps non vide refusé, modification refusée ;
  - transcription avec un faux Whisper : réussite, résumé au-delà de 60 s, échec du résumé seul, trois échecs puis
    `failed`, reprise après redémarrage, silence ;
  - conservation : sans réglage rien n'est effacé ; avec un nombre de jours, fichier effacé, `410`,
    `audio_expired`, transcription gardée ;
  - contexte de l'IA et corps de la notification ;
  - contrat : fixtures relues par `contract_test.rs`.
- Fixture : un m4a de 2 secondes (`contract/fixtures/voice.m4a` ou dans `server/tests/fixtures/`).
- Clients : logique (décodage, aperçu, formatage de la durée, état de la transcription) sur les quatre ; un parcours
  Playwright (enregistrement simulé par un faux `MediaRecorder`, envoi, transcription qui arrive par
  `message.updated`) ; un test UI iPhone (bulle vocale, transcription affichée).
- `deploy/verify.sh` : envoi d'un vocal de test, attente de sa transcription (60 s au plus), nettoyage.

## Documentation

- `docs/fonctionnalites.md` : nouvelle ligne « Messages vocaux, transcription et résumé (#14) », remplie dans le
  plan 2.
- `deploy/README.md` et `server/.env.example` : `WHISPER_URL`, `WHISPER_TIMEOUT_SECS`, `VOICE_AUDIO_RETENTION_DAYS`.

## Livraison

1. **Plan 1, serveur et tour** : migration, validation audio, `Range`, type `voice`, transcription et résumé,
   conservation réglable,
   contexte de l'IA, notifications, `/health`, service Whisper et passerelle, contrat. Fusionnable seul : sans
   client, rien ne change pour les utilisateurs.
2. **Plan 2, les quatre clients**, dans une même PR, avec `docs/fonctionnalites.md`.

## Questions ouvertes

Aucune.
