# Recherche alwaysdata pour le déploiement de bijsender (2026-09-30)

Sources : documentation officielle https://help.alwaysdata.com/ (nouvelle arborescence `/en/docs/...`, anciennes URLs `/en/sites/...` souvent en 404 via le fetcher mais référencées par les moteurs de recherche).

Avertissement de méthode : les pages ont été lues via un outil qui résume le contenu ; les citations sont fidèles au résumé, pas toujours mot pour mot. Les points marqués **[non documenté]** n'apparaissent dans aucune page lue. Les points marqués **[à vérifier]** viennent d'un extrait de recherche ou d'un article de blog (les pages du blog répondaient 404 à la lecture directe).

## 0. Résumé décisionnel

- Un binaire Rust se déploie comme site de type "User program" (HTTP) : la commande est lancée par alwaysdata, qui fournit `IP` et `PORT` en variables d'environnement. L'IP est en IPv6.
- Un "Service" (Advanced > Services) sert aux processus de fond (ex. tailscaled). Commande, répertoire de travail, variables d'environnement et commande de monitoring sont configurables. Le nombre maximum de services n'est pas documenté.
- Sortant : "all of the ports are open without any filtering" (journalisé). APNs et Ollama/Tailscale ne sont donc pas bloqués par la plateforme.
- Pas de root ni sudo, même en Private Cloud selon la page SSH (contradiction avec d'autres pages, voir section 9).
- Tailscale : aucune doc ni note alwaysdata. Techniquement faisable en userspace, à tester.

## 1. Site "User program"

Doc : https://help.alwaysdata.com/en/docs/web-hosting/sites/http-servers/user-program/ et https://help.alwaysdata.com/en/docs/web-hosting/languages/rust/configuration/

- Création : Web > Sites > type "User program". Champs : Name, Addresses, Type, Command, Working directory, Environment.
- Démarrage : alwaysdata exécute la "Command" (ex. `/home/<compte>/myapp/hello`) et la garde en vie ; le process doit écouter sur l'IP et le port fournis.
- IP/port : la page Rust dit "You can reference these values through the `IP`/`HOST` and `PORT` environment variables". Les anciens noms `ALWAYSDATA_HTTPD_IP` / `ALWAYSDATA_HTTPD_PORT` sont supprimés depuis la migration 2020 : https://help.alwaysdata.com/en/docs/technical-specifications/migrations/2020-software-architecture/ ("you must use `PORT` and `IP`"). Ce même document précise que l'IP interne est désormais en **IPv6** et est aussi donnée dans le texte d'aide de la commande du site. Ces variables ne sont définies que quand le process tourne sous le serveur HTTP, pas en SSH (donc en test SSH, fixer `IP`/`PORT` à la main).
- Conséquence code : le serveur axum doit parser `IP` comme IPv6 (`[::1]`-style, ex. `SocketAddr::new(ip.parse()?, port)`), ne pas supposer IPv4.
- Redémarrage : bouton Restart, ou automatique quand la config du site change ; SIGTERM par défaut, champ "Hot restart" pour un autre signal : https://help.alwaysdata.com/en/docs/web-hosting/sites/restart-a-site/ . API disponible.
- "Idle time" : paramètre d'arrêt pour inactivité ; à 0 on tente d'éviter l'arrêt mais "no guarantee" : https://help.alwaysdata.com/en/docs/web-hosting/sites/misc/ . Pour un serveur WebSocket/push qui doit tourner 24/7, un site User program peut donc être arrêté ; voir recommandation ci-dessous.
- Logs : `/home/<compte>/admin/logs/sites/` (ajouter stdout/stderr du programme ; erreur "connection to upstream" si le programme ne démarre pas ou n'écoute pas sur la bonne IP/port) : https://help.alwaysdata.com/en/docs/web-hosting/sites/troubleshooting/connection-to-upstream/
- WebSockets : pris en charge par le reverse proxy (alproxy). Délai d'inactivité de 300 s côté proxy, à contrer par des pings toutes les ~30 s **[à vérifier, extrait du blog "Hold on to your socks", https://blog.alwaysdata.com/2023/03/14/hold-on-to-your-socks-high-speed-data-stream-hosting-with-websockets/]**. Le même article recommande, pour un outil long à exécuter en continu, de créer un **Service** plus un site de type **Reverse proxy** pour l'accès web.
- Timeouts de requête HTTP hors WebSocket : **[non documenté]**.

## 2. Services

Doc : https://help.alwaysdata.com/en/docs/web-hosting/services/

- Différence avec un site : un service est un process "headless", toujours actif, redémarré automatiquement s'il s'arrête ; pas de routage HTTP par le proxy. Sur Public Cloud il s'exécute sur des serveurs distincts des serveurs SSH/HTTP.
- Déclaration : Advanced > Services. Champs : Command, Working directory, Environment variables, Monitoring command (optionnelle, ex. `nc -z services-<compte>.alwaysdata.net 8300` ; une erreur déclenche le redémarrage).
- La commande doit tourner au premier plan ("not fork and leave").
- Ports : plage 8300-8499. Public Cloud : accessibles via `services-<compte>.alwaysdata.net`, IPv6 uniquement. Private Cloud : plage non exposée à Internet par défaut, exposable par règle de pare-feu ; d'autres ports sont utilisables.
- Redémarrage : SIGHUP envoyé au restart ; désactivation automatique si échecs répétés rapprochés (délai exact **[non documenté]**).
- Logs : `/home/<compte>/admin/logs/services/`.
- Limites de ressources par service : **[non documenté]** hormis "fair use" sur Public Cloud. Limites CPU/RAM/disque par compte configurables uniquement sur Private Cloud (RAM dépassée : un process, pas forcément le plus gros, est tué) : https://help.alwaysdata.com/en/docs/technical-specifications/system-resources-alerts-and-limitations/
- Plusieurs services simultanés : la doc n'indique aucune limite de nombre, et le formulaire permet d'en créer plusieurs ("available on all our paid plans"). Deux services (app + tailscaled) semblent donc possibles **[à confirmer auprès de l'admin]**.
- Architecture conseillée : Service = binaire bijsender (port 8300-8499 ou port au choix) + site "Reverse proxy" vers ce port ; c'est ce que décrit le blog. Correspond à ce que dit l'ami ("reverse proxy vers une IP et un port").

## 3. HTTPS / TLS, en-têtes, taille des corps

- Let's Encrypt automatique pour toute adresse pointant vers les serveurs alwaysdata (vérification HTTP, certificat DV 90 jours, tentative toutes les 30 min pendant 24 h puis quotidienne) : https://help.alwaysdata.com/en/docs/web-hosting/sites/ssl-tls/lets-encrypt/
- DNS pour un domaine hébergé ailleurs (ex. `bije.pariente.org`) : créer un **CNAME** `bije` vers `<compte>.alwaysdata.net` (recommandé car le serveur peut changer) ; à la racine, A/AAAA/ALIAS vers l'IP HTTP visible dans Advanced > Server status. Puis déclarer l'adresse dans Web > Sites : https://help.alwaysdata.com/en/docs/web-hosting/sites/use-external-addresses/
- Le certificat wildcard manuel n'est possible que si les DNS sont chez alwaysdata ; inutile ici.
- En-têtes ajoutés par le reverse proxy : `X-Forwarded-Proto` et `X-Real-IP` (IP du client) : https://help.alwaysdata.com/en/docs/web-hosting/sites/http-stack/ . `X-Forwarded-For` : **[non documenté]** ; on ignore s'il écrase une valeur fournie par le client. Recommandation : n'utiliser que `X-Real-IP` (et le tester avec un client qui envoie `X-Real-IP` forgé).
- Taille maximale du corps de requête : **[non documenté]** (recherche sans résultat). Tester un upload de 20 MiB de bout en bout.
- HTTP/2 côté client : **[non documenté]** (non nécessaire).
- Cloudflare devant alwaysdata : mode Flexible seulement (https://help.alwaysdata.com/en/docs/web-hosting/sites/ssl-tls/misc/), non pertinent.

## 4. PostgreSQL

Doc : https://help.alwaysdata.com/en/docs/web-hosting/databases/postgresql/

- Versions proposées : 16, 17 et 18.
- Hôte : `postgresql-<compte>.alwaysdata.net`, port 5432 (pgBouncer en 5433). Identifiants dans Databases > PostgreSQL.
- Création : uniquement via l'interface d'administration ou l'API (https://help.alwaysdata.com/en/docs/web-hosting/databases/). On choisit "full privileges" ou "read-only" à la création. Noms de base et d'utilisateur visibles de tous les comptes du serveur (contenu privé).
- Extensions : hstore, pgcrypto, PostGIS, etc. ; plperl, pgrouting, postgis_raster sur demande au support. Extensions nécessaires à sqlx (migrations) : à lister ; `pgcrypto`/`uuid-ossp`, à vérifier.
- Connexions simultanées : max 50 par utilisateur sur Public Cloud (dimensionner le pool sqlx en conséquence, ex. 10). Pour pgBouncer (5433) : attention aux prepared statements de sqlx en mode transaction ; utiliser 5432.
- Accès externe (hors compte) : non détaillé ; l'app tourne sur le compte donc pas nécessaire.

## 5. Tailscale et tunnels

- Aucune doc ni note communautaire alwaysdata sur Tailscale trouvée (recherches web et pages officielles). Les guides "VPN" (IPsec/OpenVPN/WireGuard) sont réservés aux offres Dedicated/Gold et passent par le support : https://help.alwaysdata.com/en/docs/development/vpn/ . Non utilisable par un utilisateur simple.
- `tailscaled --tun=userspace-networking` ne requiert ni root ni `/dev/net/tun`, et expose `--socks5-server` / `--outbound-http-proxy-listen` (doc Tailscale : https://tailscale.com/kb/1112/userspace-networking). Rien dans la doc alwaysdata ne l'interdit. Il faudra : télécharger le tarball statique Tailscale (x86_64) dans `$HOME`, `--statedir`/`--state` dans `$HOME`, `--socket` dans `$HOME` (pas `/var/run`), l'exécuter comme Service (premier plan), faire `tailscale up --authkey=...` avec la clé d'auth une fois. **[à tester, non documenté côté alwaysdata]**
- Sortant : "All of the ports are open without any filtering" (mais chaque connexion est journalisée et peut être bloquée temporairement en cas d'abus) : https://help.alwaysdata.com/en/docs/technical-specifications/network/ . UDP 41641 et DERP sur 443 ne sont donc pas bloqués par la plateforme. Avec un pare-feu Private Cloud configurable, il pourrait avoir des règles propres au serveur : à confirmer.
- Entrant : "Users cannot listen to any port, only the necessary ones are open" (même page). Tailscale en sortant seul n'a pas besoin d'entrant (connexion directe si NAT traversal ou via relais DERP).
- Tunnel SSH inverse (`ssh -R` depuis la maison) : la doc SSH (https://help.alwaysdata.com/en/docs/web-hosting/remote-access/ssh/) ne mentionne ni port forwarding, ni `AllowTcpForwarding`, ni `GatewayPorts` : **[non documenté]**. Comme "les utilisateurs ne peuvent écouter sur aucun port", `-R` avec écoute sur `0.0.0.0` est probablement impossible ; un `-R 127.0.0.1:11434` marche au mieux sur l'hôte SSH, qui peut être un autre serveur que celui du Service/site (Public Cloud : services et SSH sur des serveurs distincts). Approche fragile.
- Autre option sans Tailscale : exposer Ollama en HTTPS à la maison derrière un reverse proxy avec jeton (Bearer) et redirection de port ; hors périmètre alwaysdata, mais le sortant libre le permet.

## 6. Réseau sortant en général

- Tous les ports sortants ouverts, sans filtrage (https://help.alwaysdata.com/en/docs/technical-specifications/network/) : `api.push.apple.com:443` en HTTP/2 et Ollama sont donc accessibles. Rien dans la doc ne parle de HTTP/2 ou ALPN ; tester depuis le compte (`curl --http2 -I https://api.push.apple.com`). Apple APNs requiert TLS 1.2+ et ALPN h2.
- Fail2ban : ~50 échecs de connexion en 10 min provoquent un blocage de 10 min (sur les connexions entrantes du compte).
- IPv6 : les services sont en IPv6 sur Public Cloud ; le sortant est supposé dual-stack **[non documenté]**.

## 7. Environnement, secrets, disque, sauvegardes

- Variables d'environnement : champ "Environment" des sites (format `CLE=valeur` par ligne) et des services (Environment variables) ; `PATH` inclut les chemins locaux des langages (`~/.local/bin` etc.) même en non-interactif (migration 2020).
- Secrets : placer la clé `.p8` dans `/home/<compte>/` hors de `www/`, avec `chmod 600`, et référencer le chemin par variable d'environnement. Ne pas utiliser `/tmp` (partagé, lisible par défaut) : https://help.alwaysdata.com/en/docs/web-hosting/remote-access/misc/ . Attention : l'environnement du site est lisible par quiconque a accès à l'admin du compte.
- Disposition : `/home/<compte>/` (home persistant, contient `admin/logs/`, `admin/backup/`). SSH non chrooté : accès à tout le compte.
- Quota disque : dépend de l'offre **[non documenté dans les pages lues]** ; dépassement = arrêt possible (Apache ne peut plus écrire ses logs).
- Sauvegardes : quotidiennes, fichiers + bases + mails, stockées dans un datacenter distinct, n'entrent pas dans le quota ; rétention 30 jours sur Dedicated, Gold et X-Large Public Cloud (3 jours en gratuit) : https://help.alwaysdata.com/en/docs/web-hosting/backups/ . La mention "Backups: 30 rolling days" figure aussi sur les offres Max : https://help.alwaysdata.com/en/docs/admin-billing/billing/private-cloud-prices/ . La taille de 20 MiB par média augmente vite le volume ; tout le dossier média est sauvegardé (dans le home).
- Restauration : Advanced > Restore backups dans l'interface ; ou fichiers lisibles dans `/home/<compte>/admin/backup/<date>/` ; pour PostgreSQL : `zstdcat /home/<compte>/admin/backup/<date>/postgresql/<base>.sql.zst | psql -h postgresql-<compte>.alwaysdata.net -U <user> -W -d <base>`.

## 8. OS, glibc, Rust

- OS : Debian x64 (https://help.alwaysdata.com/en/docs/technical-specifications/architecture/). La migration 2024 passe de Debian 10 à **Debian 12 (Bookworm)** (https://help.alwaysdata.com/en/docs/technical-specifications/migrations/2024-software-architecture/), donc glibc 2.36 si la migration est faite sur le compte (à vérifier avec `ldd --version`).
- Rust : page https://help.alwaysdata.com/en/docs/web-hosting/languages/rust/configuration/ : "Rust itself doesn't need installation"; `cargo` 1.78 fourni ; "You can compile applications locally or elsewhere before deployment". Rust 1.78 est probablement trop ancien pour les dépendances récentes (edition 2024, MSRV).
- Recommandation : compiler hors du serveur, cible `x86_64-unknown-linux-gnu` avec `cargo zigbuild --target x86_64-unknown-linux-gnu.2.36` (glibc plafonnée) ou cible `x86_64-unknown-linux-musl` (binaire statique, plus simple ; attention à la perf de l'allocateur musl et à openssl : préférer rustls). Autre option : rustup en tant qu'utilisateur dans `$HOME` (installation sans root normalement possible ; non documenté et limites CPU/RAM/disque à surveiller). Copier le binaire par `scp`/`rsync`.

## 9. Private Cloud / VPS

- Sauvegardes 30 jours glissants, IP dédiée et pare-feu configurable (https://help.alwaysdata.com/en/docs/technical-specifications/configure-firewall/) : ces éléments de l'ami correspondent à une offre **Private Cloud (Dedicated/Gold/Max)**, pas à Public Cloud.
- Sur Private Cloud : plage 8300-8499 des services non exposée sauf règle de pare-feu ; limites CPU/RAM/disque configurables ; Docker et VPN (IPsec/OpenVPN/WireGuard) possibles via le support ; Memcached/Redis/Elasticsearch disponibles.
- Root : **sources contradictoires**. La page "Which plan to choose?" (https://help.alwaysdata.com/en/docs/admin-billing/billing/choose-its-paas/) dit que Private Cloud donne un contrôle complet du serveur ; la page tarifs Max liste "Root access included" ; la page SSH (https://help.alwaysdata.com/en/docs/web-hosting/remote-access/ssh/) dit "All of our offers are managed ones, it is not possible to gain root access". Les offres sont "managées" : alwaysdata administre le système. À traiter comme : pas de root pour l'utilisateur, sauf confirmation du titulaire du compte.
- Une demande au support (ticket) permet probablement d'installer un paquet système ou d'ouvrir un port (Private Cloud).

## 10. Plan de déploiement proposé (Private Cloud)

1. Base PostgreSQL + utilisateur via l'interface ; `DATABASE_URL` vers `postgresql-<compte>.alwaysdata.net:5432`.
2. Service `bijsender` : commande vers le binaire, répertoire de travail `/home/<compte>/bijsender`, variables d'environnement (secrets, chemin `.p8`, dossier média), port 8300-8499 ; site Reverse proxy `bije.pariente.org` vers ce port. Ou site User program avec `IP`/`PORT` (risque d'arrêt pour inactivité).
3. Service `tailscaled` userspace avec `--socks5-server=localhost:1055` ; l'app utilise ce proxy uniquement pour l'URL d'Ollama (client HTTP séparé, pas de proxy global pour APNs).
4. CNAME `bije` vers `<compte>.alwaysdata.net` chez le gestionnaire DNS de pariente.org.

## Recommandation Ollama

Tailscale userspace avec proxy SOCKS5/HTTP en Service, plutôt que `ssh -R` : sortant libre, aucune écoute entrante requise, reconnexion automatique, et l'adresse MagicDNS/IP 100.x reste stable. Le tunnel SSH inverse dépend d'options sshd non documentées et d'un éventuel hôte SSH distinct du Service.

## Questions à poser à l'administrateur du compte

1. Quelle offre exacte (Dedicated, Gold, Max, X-Large Public Cloud) ? Sinon les sauvegardes 30 jours, le pare-feu et le nombre de services ne sont pas garantis.
2. Quel est le quota disque, et la limite RAM/CPU du compte ? Existe-t-il une limite au nombre de services ?
3. Peut-on avoir deux Services (binaire + tailscaled) qui tournent en permanence ? Un Service peut-il ouvrir un socket Unix/TCP en loopback (`127.0.0.1:1055`) ?
4. Le serveur autorise-t-il un utilisateur à lancer un binaire statique téléchargé (Tailscale) et à écrire son socket/état dans `$HOME` ? (aucun `noexec` sur le home ?)
5. Quelle version de glibc et de Debian sur ce serveur (`ldd --version`, `cat /etc/os-release`) ? Et `rustup` est-il installable ?
6. `X-Forwarded-For` est-il écrasé ou ajouté par le proxy ? Quelle taille maximale de corps (upload 20 MiB) et quel timeout de requête ? Le délai d'inactivité WebSocket est-il bien de 300 s ?
7. Le reverse proxy peut-il cibler un port autre que 8300-8499 ? L'adresse est-elle IPv6 uniquement ?
8. Le sortant est-il bien non filtré sur ce serveur (règles de pare-feu sortant définies par l'admin) ? UDP 41641 et HTTP/2 vers `api.push.apple.com` fonctionnent-ils depuis le compte ?
9. `AllowTcpForwarding` et `GatewayPorts` sur le SSH ; et l'hôte SSH est-il sur le même serveur que les Services ?
10. Root/sudo : le titulaire du compte peut-il demander au support l'installation d'un paquet ou l'ouverture d'un port ?
11. Extensions PostgreSQL disponibles pour les migrations sqlx (pgcrypto, uuid-ossp ?) et version choisie (16, 17 ou 18) ; PostgreSQL 5432 direct est-il utilisable ?
12. La politique de rétention s'applique-t-elle aux fichiers média volumineux (quota de sauvegarde) ?
