# Aperçu des liens et liens sans `http(s)://` (#121)

Source des décisions : issue #121 (qui reprend #78). Ce document fixe les règles exactes ; en cas d'écart, l'issue fait foi pour le besoin, ce document pour le détail.

## 1. Livraison en deux PR

1. **Liens sans schéma** (clients seulement) : `www.exemple.fr` et `exemple.fr/page` deviennent cliquables sur iPhone/Mac, web et Android. Aucun changement d'API.
2. **Aperçu des liens** (serveur + clients) : carte OpenGraph générée par le serveur, sous la bulle.

## 2. Reconnaissance des liens sans schéma

Appliquée à l'affichage par les trois analyseurs de markdown en ligne, et plus tard par le serveur pour choisir l'URL de la carte. Le texte stocké ne change pas.

Un lien sans schéma commence à un caractère `c` (hors code, hors lien existant) si :

1. `c` est une lettre ou un chiffre ASCII ;
2. le caractère précédent n'est ni une lettre, ni un chiffre, ni `@`, `.`, `/`, `-`, `:` (évite le milieu d'un e-mail ou d'un mot).

Le candidat va jusqu'au prochain espace (ou la fin du span en cours, par exemple la fin d'un gras). On retire ensuite, comme pour les liens `http(s)://` actuels, la ponctuation finale (`.` `,` `;` `:` `!` `?` `'` `"`) et une `)` non équilibrée.

L'hôte est le début du candidat jusqu'au premier `/`, `?`, `#` ou `:`. Il est valide si :

- il a au moins deux libellés séparés par `.`, chacun de 1 à 63 caractères `[A-Za-z0-9-]`, sans `-` au début ni à la fin ;
- le dernier libellé (TLD) n'a que des lettres ;
- **et** soit l'hôte commence par `www.` (casse ignorée) avec au moins trois libellés, soit le TLD (en minuscules) est dans la liste : `com`, `org`, `net`, `fr`, `eu`, `be`, `ch`, `ca`, `io`, `dev`, `app`, `info`, `me`, `co`, `ai`, `uk`, `de`.

Le lien ouvre `https://` + le candidat tel que tapé, s'il se lit comme une URL avec un hôte. Le texte affiché ne change pas.

Limites assumées : pas de noms de domaine accentués (`café.fr` reste du texte), pas d'autres TLD. Les cas de test partagés sont dans `contract/cases/links.json`, lus par les tests des trois clients (et du serveur en partie 2).

## 3. Aperçu des liens

Voir l'issue #121 : choix serveur, tâche en arrière-plan après l'envoi et l'édition, première URL du message, cache `link_previews`, `messages.link_preview_id`, champ optionnel `link_preview` dans le message, image passée par le pipeline médias, protection SSRF, interrupteur `LINK_PREVIEWS_ENABLED`, carte identique sur les trois clients. Le plan de la partie 2 détaille les noms et les étapes.

### Sites qui bloquent les robots (#135)

Le serveur demande la page en s'annonçant `BijeBot/1.0 (+https://bije.pariente.org)`. Certains sites, surtout de presse, renvoient alors une page d'attente anti-robot (« Client Challenge », « Just a moment... ») ou un statut 401, 402, 403, 429 ou 503. Dans ce cas, une seule seconde tentative s'annonce comme le robot d'aperçu de Facebook (`facebookexternalhit/1.1`), que ces sites laissent passer ; l'image est demandée avec le même User-Agent que la page. Choix assumé : on emprunte l'accès que ces sites donnent à Meta, mais seulement après un refus du robot déclaré.

Une page d'attente se reconnaît à son titre ou à des marqueurs (Fastly, Datadome, Cloudflare, Imperva, PerimeterX), uniquement si elle n'a ni `og:title` ni `twitter:title` : de vrais articles chargent les mêmes scripts anti-robot. Si la seconde tentative est aussi refusée, pas de carte, ligne `empty` (pas de nouvel essai avant 7 jours). Certains sites vérifient l'adresse IP des robots (Libération, par Datadome) : pas de carte chez eux. Les listes sont dans `server/src/link_preview/parse.rs`.

### Repli oEmbed (#138)

Quand la page n'a ni `og:title` ni `twitter:title`, le serveur cherche une réponse oEmbed (JSON seulement) :

- pour une courte liste de sites dont la page ne donne rien mais dont l'oEmbed est public et sans clé (TikTok), l'oEmbed est demandé directement, sans charger la page ; en cas d'échec, flux normal ;
- sinon, si la page déclare `<link rel="alternate" type="application/json+oembed">`, cet oEmbed est lu.

Champs : `title` (sinon `author_name`) → titre, `author_name` → description, `provider_name` → nom du site, `thumbnail_url` (ou `url` pour le type `photo`) → image. Réponse plafonnée à 64 Kio, par le même `Fetcher` (protection SSRF). Pas de registre complet `oembed.com`, pas de fournisseur à clé (Instagram). Liste dans `server/src/link_preview/oembed.rs`.
