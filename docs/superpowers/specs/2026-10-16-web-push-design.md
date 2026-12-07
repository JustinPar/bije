# Notifications web avec l'onglet fermé (Web Push)

Date : 2026-10-16. Statut : décidé dans le cadre de #70 (lot 2), livré sans plan séparé, serveur et web dans une
même PR. Les apps (iPhone, Mac, Android) ne changent pas.

## Objectif

Le web n'affiche aujourd'hui des notifications que si l'onglet est ouvert (spec web, section 7). Avec Web Push, un
message reçu alors que l'onglet est fermé (ou le navigateur ouvert sans Bije) arrive comme une notification du
système, avec les mêmes règles et les mêmes textes que les push des apps. Un clic ouvre Bije sur la conversation.

## Décisions

1. **Protocole standard, sans service tiers.** Web Push (RFC 8030), chiffrement `aes128gcm` (RFC 8291) et
   identification VAPID (RFC 8292). Le serveur l'implémente avec `ring`, déjà présent (ECDH P-256, HKDF,
   AES-128-GCM, signature ES256) : pas de nouvelle dépendance, pas de clé d'API. Le service de push est celui du
   navigateur (Google pour Chrome et Edge, Mozilla, Apple pour Safari).
2. **Clé VAPID générée par le serveur.** Au démarrage, le serveur lit la clé privée dans `WEB_PUSH_KEY_PATH`
   (PKCS#8, PEM), par défaut `secrets/web-push-vapid.pem` relatif au dossier de travail (en production :
   `~/bije/shared/secrets/`). Si le fichier n'existe pas, il le crée (droits 600). Aucune étape manuelle, mais la clé
   doit être conservée : la perdre invalide les abonnements (le web se réabonne seul au chargement suivant, voir 6).
   `WEB_PUSH_SUBJECT` (contact exigé par les services de push) vaut `PUBLIC_URL` par défaut.
3. **Un abonnement par appareil, comme les jetons APNs et FCM.** Nouvelle colonne `devices.web_push` (migration
   additive) : l'abonnement du navigateur (`endpoint` et clés `p256dh`, `auth`), en JSON. Il part avec l'appareil
   (déconnexion, révocation, suppression du compte) et compte dans `has_push` de `GET /devices`.
4. **API, par ajout seulement.**
   - `GET /devices/web-push-key` : `{"public_key": "<base64url>"}` (clé publique VAPID, à passer à
     `pushManager.subscribe`) ; 503 `web_push_unavailable` si le serveur n'a pas de clé.
   - `POST /devices/push-token` accepte un troisième cas, `{"web_push": {"endpoint", "keys": {"p256dh", "auth"}}}`
     (le `toJSON()` de l'abonnement). Toujours un seul des trois. Doublon : retiré de tous les autres appareils qui
     l'avaient, quel que soit le compte (contrairement aux jetons APNs et FCM, retirés de mes seuls appareils). Le
     service worker affiche tout push reçu : un navigateur partagé où un compte est parti sans se déconnecter
     (cookies effacés) recevrait sinon les messages de ce compte. L'abonnement contient ses clés secrètes
     (`p256dh`, `auth`) : personne ne peut couper les push d'un autre avec.
   - `DELETE /devices/push-token` : retire les jetons et l'abonnement de l'appareil appelant (204).
   - Contre la falsification de requêtes (le serveur appelle l'adresse donnée), `endpoint` doit être en `https://`
     sur un service de push connu : `*.googleapis.com`, `*.push.services.mozilla.com`, `*.push.apple.com`,
     `*.notify.windows.com`. `WEB_PUSH_ALLOW_ANY_ENDPOINT=true` lève la règle, pour les tests seulement.
5. **Mêmes règles d'envoi que les autres push** (`push/fanout.rs`, inchangé sur le fond) : membres au moment de
   l'envoi, pas l'auteur, pas le bot, sourdine respectée sauf mention par un humain, rien pour un appareil actif sur
   le WebSocket (40 s), lignes système jamais notifiées. Mêmes titre et texte. Contenu chiffré :
   `{"type":"message","title","body","conversation_id","seq","message_id"}`, `TTL` 24 h, `Urgency: high`.
   Pas de push silencieux après une lecture : les navigateurs imposent d'afficher une notification par push reçu.
   Une réponse 404 ou 410 du service de push efface l'abonnement, de même qu'un 403 (abonnement fait pour une autre
   clé VAPID, RFC 8292 §4.2), sauf si la réponse parle de notre jeton (« BadJwtToken », « ExpiredJwtToken »
   d'Apple : notre faute, l'abonnement reste).
6. **Côté web.** Un service worker (`/sw.js`, fichier statique du site) affiche la notification (`tag` = id du
   message, donc une seule notification si l'onglet en a déjà montré une) et, au clic, passe au premier plan un
   onglet Bije ouvert (qui ouvre la conversation sur le message, #50) ou en ouvre un sur `/c/{id}`. L'abonnement suit
   la permission : après « Activer les notifications », puis à chaque chargement si la permission est accordée
   (nouvel abonnement si la clé du serveur a changé). À la déconnexion et à la suppression du compte, le navigateur se
   désabonne avant l'appel au serveur ; de même au chargement sans session (401) et quand la session meurt. Une notification push d'un message lu (ici ou ailleurs) est fermée par l'onglet
   ouvert, avec la règle de #82 ; onglet fermé, elle reste (pas de push silencieux).

## Hors périmètre

- Pastille chiffrée (`setAppBadge`), installation en application (manifeste) : pas demandés.
- Safari sur iPhone n'accepte Web Push que pour un site ajouté à l'écran d'accueil ; le web vise l'ordinateur et
  l'iPhone a son app.

## Tests

- Serveur : chiffrement vérifié contre l'exemple de la RFC 8291 (annexe A), aller-retour chiffrement et déchiffrement,
  signature VAPID vérifiée, envoi vers un faux service de push local (en-têtes, 410 qui efface) ; tests d'intégration
  des routes et des règles d'envoi avec le faux expéditeur.
- Web : Vitest pour l'abonnement (clé changée, non pris en charge, désabonnement) ; Playwright : l'abonnement est
  enregistré auprès du serveur (navigateur simulé), et le service worker affiche la notification d'un push livré par
  Chrome (`ServiceWorker.deliverPushMessage` du protocole DevTools).
- Vérification manuelle avec un vrai service de push : voir la PR.
