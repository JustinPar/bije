# Relais des notifications pour tous les serveurs

Date : 2026-12-27. Statut : livré (écarts en fin de document). Issue #13. Livré avec le multi-serveur (#4), dans la même release.

## Objectif

Une notification iPhone ou Mac passe par Apple (APNs), une notification Android par Google (FCM). Les deux
n'acceptent que les demandes signées avec les clés de l'éditeur de l'app. Aujourd'hui, seul le serveur de
l'instance de référence a ces clés : les serveurs auto-hébergés n'envoient aucune notification aux apps.

Décision (#13) : **tous les serveurs passent par un relais unique**, l'instance de référence comprise. Les clés APNs
et FCM ne sont plus que sur le relais. **Le contenu est chiffré de bout en bout** entre le serveur et l'appareil : le
relais ne lit ni nom, ni conversation, ni aperçu.

Le Web Push ne change pas : chaque serveur garde sa clé VAPID.

## Le relais

- Un petit service sans base de données : le binaire `bije-relay`, dans un crate `relay/` du dépôt, qui réutilise le
  code d'envoi APNs et FCM du serveur (déplacé dans un crate partagé). Image Docker à part, déployable sur Railway ou
  ailleurs. Variables : clés APNs (`.p8`, id de clé, équipe, bundle) et compte de service FCM, `RELAY_SECRET`.
- Adresse publique fixe, intégrée au serveur comme valeur par défaut de `PUSH_RELAY_URL` (à choisir par
  l'exploitant du dépôt, voir « À décider »). Un serveur peut la changer, ou couper les notifications mobiles avec
  `PUSH_RELAY_URL=off`.
- Routes :
  - `POST /v1/servers` `{ "public_url" }` : enregistre un serveur. Le relais vérifie que la demande vient bien de ce
    serveur (défi : il appelle `<public_url>/.well-known/bije-relay/<nonce>`, qui doit répondre le jeton reçu) puis
    rend un **jeton de serveur**, signé HMAC avec `RELAY_SECRET` (`server = public_url`, date). Rien n'est stocké.
  - `POST /v1/push` (jeton de serveur) : `{ "platform": "apns"|"apns_sandbox"|"fcm", "token", "key_id", "payload" }`,
    `payload` = le contenu chiffré (base64, 3 Ko au plus), plus `kind` (`message` | `silent`), `collapse_id`,
    `priority`. Le relais construit la notification et l'envoie. Il renvoie à l'émetteur les erreurs d'Apple et de
    Google (jeton expiré, etc.) pour que le serveur oublie l'appareil.
  - `GET /health`.
- Limites contre les abus : débit par serveur (en mémoire), taille du contenu, liste de serveurs refusés
  (`RELAY_DENY`). Aucun journal de contenu ; les journaux ne gardent que le serveur, la plateforme et le résultat.

## Le chiffrement

- À l'enregistrement de son jeton de notification sur un serveur (`POST /auth/push-token`), l'app envoie aussi une
  **clé publique X25519** (`push_key`, base64) et son identifiant court (`key_id`). La paire de clés est propre à
  l'appareil et au compte, gardée dans le trousseau partagé avec l'extension de notification (iPhone, Mac) ou par le
  Keystore (Android).
- Le serveur chiffre le contenu de chaque notification pour cette clé : boîte scellée (libsodium `crypto_box_seal`,
  X25519 + XSalsa20-Poly1305), le même format côté serveur (Rust, crate `crypto_box` ou `dryoc`) et côté apps
  (CryptoKit/libsodium Swift, Tink ou lazysodium Android) ; des vecteurs de test partagés dans `contract/cases/`
  garantissent la compatibilité.
- Contenu chiffré (JSON) : `server` (l'adresse du serveur), `conversation_id`, `message_id`, `title`, `body`, `badge`
  facultatif, `kind`, et ce que la notification porte aujourd'hui (ce qui sert à ouvrir la bonne conversation).
- Le relais n'envoie à Apple que : `mutable-content: 1`, un texte de repli (« Nouveau message »), `key_id`, et le
  contenu chiffré. **L'extension de notification** (nouvelle cible iPhone et Mac) trouve la clé du compte par
  `key_id`, déchiffre, et affiche le vrai titre et le vrai texte ; elle calcule aussi la pastille de l'icône (somme
  des comptes, #4). Si le déchiffrement échoue : « Nouveau message sur Bije ».
- Android : message FCM de type *data* ; le service de réception déchiffre et affiche la notification.

## Côté serveur Bije

- Les appareils qui ont envoyé une `push_key` reçoivent leurs notifications **par le relais**, chiffrées.
- Les appareils sans `push_key` (anciennes versions des apps) : envoi direct comme aujourd'hui, seulement si le
  serveur a encore ses propres clés APNs et FCM (instance de référence pendant la transition) ; sinon rien.
- Au premier démarrage avec un relais configuré, le serveur s'enregistre (`POST /v1/servers`) et garde son jeton de
  serveur ; il sert `/.well-known/bije-relay/<nonce>` pour le défi.
- `GET /health` ajoute `push: "relay" | "direct" | "off"`.

## Migration de l'instance de référence

1. Les apps (iPhone, Mac, Android) savent déchiffrer et envoient leur `push_key`.
2. Le relais est mis en ligne avec les clés.
3. Le serveur passe par le relais pour les appareils qui ont une `push_key`, en direct pour les autres.
4. Quand plus aucun envoi direct n'a eu lieu pendant deux semaines (le serveur le compte et l'écrit dans ses
   journaux), on retire les clés du serveur.

## Confidentialité

Le relais voit : quel serveur notifie quel jeton d'appareil, quand, et la taille du message chiffré. Il ne voit ni
l'expéditeur, ni la conversation, ni le texte. Apple et Google voient la même chose, plus le texte de repli. À écrire
dans la politique de confidentialité du site vitrine et des serveurs.

## À décider

- **Adresse et hébergement du relais** : un sous-domaine stable que l'exploitant du dépôt contrôle (par exemple
  `push.<son domaine>`), sur Railway ou chez le futur hébergeur de la production. Elle est écrite dans chaque serveur
  par défaut : la changer plus tard demande une mise à jour des serveurs.

## Tests

- Relais : enregistrement (défi réussi, raté, jeton falsifié), envoi APNs et FCM (faux services), erreurs renvoyées,
  limites.
- Chiffrement : vecteurs partagés (`contract/cases/push_seal.json`) lus par les tests du serveur, de BijeKit et du kit
  Android.
- Serveur : choix relais, direct ou rien selon l'appareil et la configuration ; enregistrement au démarrage ; défi.
- Apps : déchiffrement et affichage, repli si échec, compte trouvé par `key_id`, pastille additionnée.

## Écarts avec ce qui est fait

- Route d'enregistrement du jeton : `POST /devices/push-token`, qui reçoit aussi `apns_sandbox` (le relais doit savoir si un
  jeton APNs vient d'une build de développement) et `computes_badge` (#4).
- Chiffrement côté apps : pas de bibliothèque externe. iOS implémente `crypto_box_seal_open` dans BijeKit (HSalsa20,
  XSalsa20, Poly1305, BLAKE2b ; X25519 de CryptoKit), pour éviter un paquet peu maintenu et un binaire dans l'extension ;
  Android utilise Bouncy Castle (pur JVM, testable en tests unitaires). Les deux ouvrent les vecteurs partagés.
- Le jeton de serveur délivré par le relais est gardé dans la base du serveur (`push_relay`, migration
  `0046_push_relay.sql`) et renouvelé s'il est refusé ; nouvel essai pas plus d'une fois par minute après un échec.
- `PUSH_RELAY_URL` n'a pas encore d'adresse par défaut (`DEFAULT_PUSH_RELAY_URL = None`) : à renseigner quand le domaine
  du relais sera choisi. D'ici là, aucun serveur n'utilise le relais.
- Si le relais échoue (autre chose qu'un jeton d'appareil invalide) et que le serveur a ses propres clés, il envoie en
  direct, en clair.
- Les apps déduisent le compte du `key_id` et ignorent un contenu dont le `server` ne correspond pas à ce compte ; une
  clé inconnue n'affiche rien.
- Relais : défi d'enregistrement restreint (port 443, adresses publiques seulement, erreur générique), limites par
  hôte, par adresse IP et par jeton d'appareil.

