# Bije — déploiement (alwaysdata)

Le serveur tourne sur le compte alwaysdata « Dedicated » `moncompte` (Debian 12, x86_64), derrière le
reverse proxy d'alwaysdata qui termine le HTTPS (Let's Encrypt) pour `https://bije.pariente.org`.
L'IA (Ollama, `gemma4:31b`) tourne sur le serveur de la maison et se joint par Tailscale.

```
iPhone ──HTTPS──▶ proxy alwaysdata ──HTTP──▶ 127.0.0.1:8300   Service « bije » (~/bije/current/server)
                                                  │  par ai/bridge.mjs (Node.js), AI_PROXY (Ollama seulement)
                                                  ▼
                                     127.0.0.1:8301   Service « tailscaled » (userspace)
                                                  │  tailnet
                                                  ▼
                                     serveur maison 100.64.0.10:11435   porte Caddy (secret) ──▶ 127.0.0.1:11434 Ollama
Service « bije » ──HTTP/2──▶ api.push.apple.com   (en direct, jamais par le proxy)
```

## Arborescence sur le serveur

Exemple avec le compte actuel (`/home/moncompte`) ; ailleurs, remplacer par `$HOME`.

```
/home/moncompte/bije/
  releases/<date>-<build>/   server, ai/ (programme d'IA), web/, BUILD_ID, scripts (release.sh, verify-remote.sh, …)
  current -> releases/…      release servie
  previous                   release précédente (retour arrière)
  shared/.env                configuration de production (chmod 600, jamais commitée)
  shared/media/              photos (dans le home : couvert par les sauvegardes)
  shared/secrets/AuthKey_S52CQLGGRK.p8   clé APNs (chmod 600)
  shared/secrets/fcm-service-account.json   clé du compte de service Firebase, push Android (chmod 600)
  shared/secrets/web-push-vapid.pem   clé VAPID des notifications web (Web Push), créée par le serveur (chmod 600)
  shared/secrets/ai-settings.key   ouvre la clé du fournisseur d'IA enregistrée dans « Mon serveur », créée par le serveur (chmod 600)
  tailscale/                 binaires Tailscale, état (state/), socket
```

## Prérequis sur le Mac

- `cp deploy/deploy.env.example deploy/deploy.env`, puis ajuster (aucun secret dedans, ignoré par git).
- Connexion SSH par clé : `ssh -o BatchMode=yes moncompte@ssh-moncompte.alwaysdata.net true` passe sans mot de passe.
- `brew install zig jq`, `cargo install cargo-zigbuild --locked` ; `python3` (celui de macOS suffit).

## Bannière SSH : pas de rsync, valeurs marquées

Le `~/.bash_profile` du compte (il appartient à son propriétaire) affiche une bannière ASCII « BOT SORARE »
et un aide-mémoire sur **stdout** à chaque session SSH, y compris `ssh hôte true` et `ssh hôte 'commande'`,
avant la sortie de la commande elle-même. Deux conséquences, et les scripts sont écrits pour fonctionner
quel que soit le contenu des dotfiles :

- **Pas de rsync.** rsync parle son protocole sur la sortie standard de SSH, que la bannière corrompt
  (« unexpected tag 25 … error in rsync protocol data stream »). Les fichiers passent par `sftp -b -`
  (`sftp_batch` dans `lib.sh`), dont le sous-système ne lance pas les dotfiles : `deploy.sh` crée le
  dossier de la release, y dépose le binaire, `BUILD_ID` et `remote/*.sh`, puis fait un `chmod` par SSH.
  `bootstrap.sh` envoie la clé APNs de la même façon. Le `.env` passe par l'entrée standard de SSH (le mot
  de passe n'est jamais écrit sur le Mac) et son empreinte SHA-256 est relue avant de remplacer l'ancien.
- **Valeurs marquées.** Une sortie distante n'est jamais lue en entier. Toute valeur que le Mac exploite
  (`BUILD_ID` de `check`, build restauré par le retour arrière, `readlink current`, sonde d'espace disque,
  lien d'invitation, sorties de `delete-probe-user.sh` et de `verify-remote.sh rate-limit-key`) est
  imprimée sur le serveur sous la forme `__BIJE__<clé>=<valeur>` et extraite par ce marqueur
  (`remote_value` / `marked_value` dans `lib.sh`). Les autres appels SSH jettent leur stdout.

Les tests (`deploy/tests/run.sh`) tournent tous avec un faux ssh qui imprime une bannière piégée.
Optionnel, avec l'accord du propriétaire du compte : protéger la bannière dans `~/.bash_profile` par
`[[ $- == *i* ]] && …` (ou `[[ $- == *i* ]] || return` avant elle), pour qu'elle ne s'affiche qu'en
session interactive.

## Migrations et retour arrière

**Migrations additives uniquement (pas de DROP/RENAME dans la même release).** Un retour arrière relance
le binaire précédent sur une base que la nouvelle release a peut-être déjà migrée. Le serveur tolère les
migrations appliquées qu'il ne connaît pas (`set_ignore_missing` dans `db::migrate`), mais le binaire N-1
doit encore fonctionner sur le schéma N : ajouter des tables, des colonnes nullables ou avec défaut, des
index ; supprimer ou renommer seulement dans une release ultérieure, une fois l'ancien code retiré.

Exemple (`0020_animated_images.sql`, GIF animés, #13) : après un retour arrière, le binaire précédent sert la
miniature (`/thumb`) d'une animation avec le `Content-Type` de l'animation (image/gif ou image/webp) au lieu de
image/jpeg. Sans gravité : les décodeurs reconnaissent le format à son contenu. (Cette note n'est pas dans le
fichier `.sql`, dont la somme de contrôle ne doit jamais changer une fois la migration appliquée.)

## Vérification en direct (`deploy/verify.sh`)

La dernière étape de `verify.sh` envoie 15 connexions ratées avec des `X-Forwarded-For` et `X-Real-IP`
forgés. Elle vérifie qu'un 429 arrive **et** que la clé journalisée par le serveur pour ce 429
(`rate_limited key=<ip>`, niveau info, lue dans `~/admin/logs/services/<YYYY>/` par
`verify-remote.sh rate-limit-key`) est l'adresse publique du Mac (`api.ipify.org`, ou `OPERATOR_IP=…`),
et pas `127.0.0.1` (un seul seau pour toute la famille). **Elle bloque l'adresse de l'opérateur sur
`/auth/login` et `/auth/register` pendant environ 1 minute** (10 essais, puis 1 toutes les 6 s) ; les
autres clients ne sont pas touchés. `SKIP_RATE_LIMIT=1` la saute.

## DNS

`pariente.org` est hébergé chez **Cloudflare**. Bije utilise un enregistrement **A** (pas de CNAME) :

| Nom | Type | Valeur | Statut du proxy |
|---|---|---|---|
| `bije` | A | `185.31.41.120` | **DNS only** (nuage gris) |

Le proxy Cloudflare (nuage orange) doit rester désactivé :

- il masquerait l'IP du client à la limitation de débit du serveur ;
- il coupe les requêtes de plus de 100 s, ce qui casse les longs résumés IA ;
- il complique l'émission Let's Encrypt côté alwaysdata.

Vérifier : `dig +short @1.1.1.1 bije.pariente.org` doit afficher `185.31.41.120`.

## Site (admin alwaysdata)

Web > Sites > Ajouter un site :

- Adresses : `bije.pariente.org`
- Type : **Reverse proxy**
- URL distante : `http://127.0.0.1:8300`
- Onglet SSL : certificat Let's Encrypt automatique, « Forcer HTTPS » coché.

Le certificat Let's Encrypt (CN=bije.pariente.org) a été émis quelques minutes après la création du site.

En-têtes posés par le proxy (mesurés le 2026-10-01) :

- le proxy n'envoie **pas** `X-Real-IP` et supprime celui qu'un client enverrait ;
- il **ajoute** l'IP réelle du client à la **fin** de `X-Forwarded-For` ;
- le pair vu par le serveur est `127.0.0.1` ;
- il envoie aussi `via: 2.0 alproxy, …` et `x-forwarded-proto: https`.
- il ne pose **pas** `Strict-Transport-Security` (mesuré le 2026-10-23) : le serveur l'envoie lui-même sur le
  site web (#312).

Le serveur indexe donc sa limitation de débit sur la **dernière** entrée de `X-Forwarded-For`, et seulement
quand la connexion vient du proxy local.

Taille de corps : 20 Mio sont reçus en entier, et 25 Mio renvoient 200. Pas de délai maximal de requête
côté proxy (un résumé IA long passe).
« Demander à l'IA » peut ainsi tenir une requête jusqu'à 360 s (deux appels, chacun `AI_QUEUE_TIMEOUT_SECS` +
`AI_TIMEOUT_SECS`) ; les apps attendent 400 s. Relever ces variables au-delà de 2 × (60 + 120) s fait abandonner les
apps avant le serveur (voir `server/README.md`).

Repli si le proxy ne joint pas `127.0.0.1` : site de type **Programme utilisateur**, commande
`$HOME/bije/current/server`, répertoire de travail `$HOME/bije/shared`, temps
d'inactivité 0 (chemins absolus : `<home>/bije/…`). alwaysdata fournit alors `IP` (IPv6) et `PORT`, que le
serveur utilise à la place de `BIND_ADDR`. Dans ce cas, pas de Service « bije » ; `deploy.sh` fonctionne
pareil (SIGTERM, le site relance le programme).

## Constats plateforme

- Debian 12, glibc 2.36, python3 3.9.24, rsync présent (mais inutilisable à cause de la bannière SSH, voir plus haut).
- APNs joignable en HTTP/2.
- `pkgs.tailscale.com` joignable. Tailscale en mode userspace déjà validé : proxy `127.0.0.1:8301` →
  serveur maison `100.64.0.10:11434`.
- Le compte a un **quota disque de groupe**, relevé le 2026-10-01 à environ 8 Go presque plein (dont 2,9 Go de logs
  alwaysdata non supprimables). Augmenté depuis : 8,8 Go utilisés sur 14,65 Go au 2026-10-06 (relevé de Jérémy). Le seuil de l'alerte disque en dépend : voir « Alerte disque », « Changer le seuil ».
- Le test d'écriture de 64 Mo conditionne chaque déploiement.

Relevés par `deploy/remote/probe.sh` et la sonde `deploy/checks/echo_headers.py`.

Relevé du 2026-10-01 :

```
   _______    ______   ________         ______    ______   _______    ______   _______   ________ 
  /       \  /      \ /        |       /      \  /      \ /       \  /      \ /       \ /        |
  $$$$$$$  |/$$$$$$  |$$$$$$$$/       /$$$$$$  |/$$$$$$  |$$$$$$$  |/$$$$$$  |$$$$$$$  |$$$$$$$$/ 
  $$ |__$$ |$$ |  $$ |   $$ |         $$ \__$$/ $$ |  $$ |$$ |__$$ |$$ |__$$ |$$ |__$$ |$$ |__    
  $$    $$< $$ |  $$ |   $$ |         $$      \ $$ |  $$ |$$    $$< $$    $$ |$$    $$< $$    |   
  $$$$$$$  |$$ |  $$ |   $$ |          $$$$$$  |$$ |  $$ |$$$$$$$  |$$$$$$$$ |$$$$$$$  |$$$$$/    
  $$ |__$$ |$$ \__$$ |   $$ |         /  \__$$ |$$ \__$$ |$$ |  $$ |$$ |  $$ |$$ |  $$ |$$ |_____ 
  $$    $$/ $$    $$/    $$ |         $$    $$/ $$    $$/ $$ |  $$ |$$ |  $$ |$$ |  $$ |$$       |
  $$$$$$$/   $$$$$$/     $$/           $$$$$$/   $$$$$$/  $$/   $$/ $$/   $$/ $$/   $$/ $$$$$$$$/ 


`p` pour naviguer vers le dossier de prod
`new_branch` pour créer une branche de déploiement
`git pull origin master` pour puller vers la branche en cours
`deploy_script` pour redéployer l'application
`restart_server` pour redémarrer le serveur

`logs` pour afficher les logs de l'application
`hlogs` pour afficher les logs http (pages visitées)

== système
PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"
VERSION_ID="12"
arch: x86_64
ldd (Debian GLIBC 2.36-9+deb12u14) 2.36
== home et quota
HOME=/home/moncompte
/dev/md5        1.8T  926G  832G  53% /home
rw,nosuid,nodev,noatime,inode64,logbufs=8,logbsize=32k,sunit=256,swidth=256,grpquota
probe=ok
avail=851458
used=6636
-- quota (si l'outil existe)
-- plus gros dossiers du home (Mo)
2914	/home/moncompte/admin
1033	/home/moncompte/.vscode-server
614	/home/moncompte/autre-projet
73	/home/moncompte/bije
exec-ok
== outils
bash       /usr/bin/bash
curl       /usr/bin/curl
rsync      /usr/bin/rsync
python3    /usr/bin/python3
psql       /usr/bin/psql
zstdcat    /usr/bin/zstdcat
zstd       /usr/bin/zstd
pkill      /usr/bin/pkill
pgrep      /usr/bin/pgrep
ldd        /usr/bin/ldd
sha256sum  /usr/bin/sha256sum
tar        /usr/bin/tar
find       /usr/bin/find
curl 7.88.1 (x86_64-pc-linux-gnu) libcurl/7.88.1 OpenSSL/3.0.22 zlib/1.2.13 brotli/1.0.9 zstd/1.5.4 libidn2/2.3.3 libpsl/0.21.2 (+libidn2/2.3.3) libssh2/1.10.0 nghttp2/1.52.0 librtmp/2.3 OpenLDAP/2.5.13
curl : HTTP2 OK
Python 3.9.24
psql (PostgreSQL) 18.6
== sortant
APNs : HTTP/2 403
pkgs.tailscale.com : 200
== processus et sauvegardes
187523 bash
209433 bash
209614 head
4102423 bash
4102464 bash
4102519 sh
4102529 node
4102620 node
4102659 node
4102728 bash
4178419 bash
2026-09-30
2026-10-01
latest
apache
http
sites
uwsgi
--- en-têtes vus derrière le proxy
{"peer":"127.0.0.1","headers":[["host","127.0.0.1:8300"],["user-agent","curl/8.7.1"],["accept","*/*"],["x-forwarded-for","203.0.113.10, 198.51.100.50"],["via","2.0 alproxy, 1.1 bije.pariente.org"],["x-forwarded-proto","https"],["x-forwarded-host","bije.pariente.org"],["x-forwarded-server","bije.pariente.org"],["connection","Keep-Alive"]]}
--- corps de 20 Mio
{"received": 20971520}
```

## Node.js (programme d'IA)

Toute l'IA passe par un petit programme Node.js que le serveur lance lui-même (`ai/README.md`). Il faut **Node.js 22.13 ou
plus récent**, même avec Ollama.

- Sur alwaysdata, le choisir avec `NODEJS_VERSION=24` dans `~/bije/shared/.env` (le réglage du compte, Environnement ›
  Node.js, vaut pour tous ses programmes). Ailleurs, `AI_NODE=/chemin/vers/node` donne un autre Node.js que celui
  du `PATH`.
- Contrôle : `cd ~/bije/shared && ~/bije/current/server ai-check` répond `ok` (`verify-remote.sh` le fait aussi).
- **Une release dont l'IA ne démarrerait pas est refusée** avant la bascule (`release.sh activate`) : l'ancienne reste en
  service et l'administrateur est prévenu. Une fois Node.js réglé, `rm ~/bije/autodeploy/last-tag` fait réessayer la
  même release au passage suivant.
- Le contrôle porte sur l'IA en service : celle choisie dans « Mon serveur », sinon celle de `.env`. Sans aucune des deux,
  rien n'est vérifié.
- `~/bije/shared/secrets/ai-settings.key` ouvre la clé du fournisseur enregistrée dans la base. Perdu : ressaisir la clé.

## Tailscale (lien vers Ollama)

Tailscale tourne sur le compte en mode *userspace* (sans root ni `/dev/net/tun`), comme Service, et
expose un proxy HTTP sur `127.0.0.1:8301`. Seul le client Ollama du serveur l'utilise (`AI_PROXY`,
`http://` uniquement) ; APNs sort en direct.

Dans les commandes ci-dessous, `<home>` est le résultat de `echo $HOME` sur le compte (le champ
Commande d'un Service alwaysdata exige un chemin absolu : remplace `<home>` par ce résultat).

- Installation ou mise à jour des binaires (ne garde que `tailscale` et `tailscaled`, supprime les
  extractions complètes restées d'un essai manuel et affiche l'espace libéré) :
  `. deploy/deploy.env && ssh "$DEPLOY_USER@$DEPLOY_HOST" 'bash -s' < deploy/tailscale/install.sh`,
  puis « Redémarrer » le Service `tailscaled`.
- Service `tailscaled` (Avancé > Services) :
  - Commande : `<home>/bije/tailscale/current/tailscaled --tun=userspace-networking --state=<home>/bije/tailscale/state --socket=<home>/bije/tailscale/tailscaled.sock --port=0 --outbound-http-proxy-listen=127.0.0.1:8301`
  - Répertoire de travail : `<home>/bije/tailscale`
  - Monitoring : `curl -s -o /dev/null -m 3 http://127.0.0.1:8301/`
- Politique du tailnet : `deploy/tailscale/policy.sh` affiche l'extrait à fusionner (le nœud
  alwaysdata ne joint que la porte Ollama, port 11435 du serveur maison (voir « Porte Ollama (tourllm) »), vérifié par le bloc `tests`). Attention :
  la fusion remplace « tout vers tout ». Vérifier que les règles des autres membres, des appareils
  partagés et des exit nodes sont conservées. Si un nœud `bije-alwaysdata` sans tag existe déjà,
  le supprimer dans l'admin avant de rejoindre avec la clé tagguée.
- Nœud et tag : le nœud `bije-alwaysdata` a été enregistré une fois (« registration ») et étiqueté
  `tag:llm` dans l'admin Tailscale, donc aucune ré-enregistrement avec clé d'auth ne sera nécessaire
  quand la Service redémarre. Pour réenregistrer depuis zéro (par ex., après avoir supprimé le nœud
  dans l'admin) : arrêter la Service `tailscaled`, supprimer le fichier `<home>/bije/tailscale/state`,
  puis relancer `~/bije/tailscale/current/tailscale --socket="$HOME/bije/tailscale/tailscaled.sock" up --auth-key=<clé-tagguée> --hostname=bije-alwaysdata --advertise-tags=tag:llm`.
- État : `~/bije/tailscale/current/tailscale --socket="$HOME/bije/tailscale/tailscaled.sock" status`.

Repli (si Tailscale ne tient pas) : tunnel SSH inverse lancé depuis le serveur maison. Il suppose que le
SSH d'alwaysdata autorise le *port forwarding* (non documenté) et que l'hôte SSH est la machine du
Service (vrai sur une offre Dedicated, à vérifier avec `hostname` dans les deux). Sur le serveur maison
(remplace `<compte>` et `<hôte-ssh>` par `DEPLOY_USER` et `DEPLOY_HOST` de `deploy.env`) :

```
sudo apt install autossh
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/bije-tunnel.service <<'UNIT'
[Unit]
Description=Bije: reverse SSH tunnel to alwaysdata for Ollama (fallback)
After=network-online.target
[Service]
Environment=AUTOSSH_GATETIME=0
ExecStart=/usr/bin/autossh -M 0 -N -o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o ExitOnForwardFailure=yes -R 127.0.0.1:8302:100.64.0.10:11435 <compte>@<hôte-ssh>
Restart=always
RestartSec=10
[Install]
WantedBy=default.target
UNIT
loginctl enable-linger "$USER"
systemctl --user daemon-reload && systemctl --user enable --now bije-tunnel
```

puis, dans `~/bije/shared/.env` du serveur : `AI_URL=http://127.0.0.1:8302` et supprimer la ligne `AI_PROXY` (garder `AI_TOKEN` : `127.0.0.1:8302` est lui aussi joignable par les autres comptes de la machine, seul le secret protège Ollama),
et redémarrer le Service `bije`. La clé SSH du serveur maison doit être autorisée sur le compte alwaysdata.

## Préchargement du modèle (serveur maison)

`ollama-warmup.service` (oneshot, au démarrage) attend l'API Ollama et charge `gemma4:31b` avec
`num_ctx 16384` et `keep_alive 30m`, les mêmes valeurs que le serveur. Sans lui, la première requête
après un redémarrage paie ~95 s de chargement à froid, trop près du délai de 120 s.
`OLLAMA_KEEP_ALIVE` ne suffit pas : il ne charge rien au démarrage et le serveur envoie son propre
`keep_alive` à chaque requête.

- Fichiers : `deploy/home/ollama-warmup.sh` → `/usr/local/bin/ollama-warmup`,
  `deploy/home/ollama-warmup.service` → `/etc/systemd/system/`.
- Contrôle : `journalctl -u ollama-warmup -n 5` et `ollama ps`.
- `gemma4:31b` demande Ollama ≥ 0.40 (mise à jour : `curl -fsSL https://ollama.com/install.sh | sh`,
  `OLLAMA_HOST` reste dans `ollama.service.d/override.conf`). Après une mise à jour d'Ollama, un ancien
  modèle peut planter au chargement (segfault, HTTP 500) : le retélécharger avec `ollama pull`.
- `ollama ps` et `/api/ps` n'indiquent pour `gemma4:31b` que son petit modèle de brouillon (~2 Go) ;
  `nvidia-smi` montre la vraie occupation (~23 Go).
- IA lente ou 504 : si le modèle tourne sur le CPU (`size_vram` à 0 pour un modèle classique,
  `nvidia-smi` en échec), le module NVIDIA manque pour le noyau démarré. Voir #80.

## Porte Ollama (tourllm)

La machine alwaysdata (`simplebo1`) est partagée avec d'autres comptes et son `127.0.0.1` aussi :
n'importe quel compte peut joindre le proxy Tailscale `127.0.0.1:8301`. Le nœud alwaysdata ne joint
donc pas Ollama directement, mais une porte Caddy sur tourllm (`<ip-tailscale>:11435`) qui exige le
secret (`AI_TOKEN` côté serveur) et ne transmet que `POST /api/chat` et `GET /api/tags` à
`127.0.0.1:11434`. Sans secret : 401 ; autre route : 403. Ollama reste ouvert aux membres du tailnet
sur 11434 (tests depuis le Mac). Spec : `docs/superpowers/specs/2026-10-04-ollama-gate-design.md`.

- Installation ou mise à jour (depuis le Mac, `HOME_SSH` de `deploy.env`) :
  `. deploy/deploy.env && scp deploy/home/{ollama-gate.Caddyfile,ollama-gate-run.sh,check-ollama-gate.sh,bije-ollama-gate.service,install-ollama-gate.sh} "$HOME_SSH":/tmp/`
  puis `ssh -t "$HOME_SSH" sudo /tmp/install-ollama-gate.sh`. Au premier passage, le script installe
  Caddy (dépôt apt officiel, son service par défaut est désactivé), génère le secret et l'affiche : le ranger dans
  le gestionnaire de mots de passe. Pour le relire : `sudo sed -n 's/^BIJE_AI_TOKEN=//p' /etc/bije/ollama-gate.env`.
  Ollama doit écouter sur `127.0.0.1:11434` (`OLLAMA_HOST=0.0.0.0` convient, pas l'adresse Tailscale seule).
- Fichiers : `/etc/bije/ollama-gate.env` (600 : `BIJE_AI_TOKEN`, `BIJE_GATE_ADDR`),
  `/etc/bije/ollama-gate.Caddyfile`, `/usr/local/bin/bije-ollama-gate` (vérifie le secret puis lance
  Caddy), `/usr/local/bin/check-ollama-gate`, service `bije-ollama-gate`.
- Contrôle : `sudo check-ollama-gate http://<ip-tailscale>:11435` sur tourllm (lit le secret dans
  `/etc/bije/ollama-gate.env`), `journalctl -u bije-ollama-gate -n 20`.
- Rotation du secret : `sudo /tmp/install-ollama-gate.sh --rotate` (après avoir recopié les fichiers),
  puis `deploy/bootstrap.sh --rewrite-env` sur le Mac, redémarrage du Service `bije` et
  `deploy/verify.sh`. Entre les deux, `@ia` répond « indisponible ».
- Risque accepté : un autre compte de la machine peut appeler `127.0.0.1:8300` en direct et y forger
  `X-Forwarded-For`. Cela ne touche que la limitation de débit par IP de `/auth` (la clé serait fausse),
  pas l'accès aux données, qui exige un jeton de session.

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
  Si `WHISPER_URL` est retiré plus tard, les transcriptions déjà en attente restent `pending` (le worker n'est pas
  démarré) ; pour les clore : `UPDATE voice_transcripts SET status='failed' WHERE status='pending';`.

## Recherche de GIF (Klipy)

La clé Klipy est un secret : elle ne va que dans `~/bije/shared/.env` du serveur (`KLIPY_API_KEY=…`), jamais dans le
dépôt. En production, Justin l'a ajoutée à la main dans ce fichier ; elle y est conservée (`bootstrap.sh` ne touche
pas à un `.env` déjà présent).

- Mise en service : ajouter la ligne à la main, puis `ssh … '<home>/bije/current/release.sh restart'` et
  `deploy/verify.sh`. Sans elle, les apps affichent « Recherche de GIF indisponible pour le moment » et le journal du
  serveur dit `KLIPY_API_KEY not set, no GIF search` au démarrage.
- `deploy/bootstrap.sh --rewrite-env` réécrit le `.env` : exporter `KLIPY_API_KEY` dans le terminal du Mac avant de le
  lancer, sinon la ligne revient vide (et la clé posée à la main est perdue).
- La clé de test permet 100 appels par heure. Si elle ne suffit plus, demander la clé de production (gratuite, sans
  limite) sur le Partner Panel de Klipy et remplacer la valeur.

## Notifications web (Web Push)

Rien à installer ni à payer : le serveur parle le protocole Web Push standard et s'identifie avec sa propre clé
VAPID (#70, spec `docs/superpowers/specs/2026-10-16-web-push-design.md`).

- Clé : au premier démarrage, le serveur crée `~/bije/shared/secrets/web-push-vapid.pem` (chmod 600 ; chemin
  relatif au dossier de travail du service, modifiable par `WEB_PUSH_KEY_PATH`). Elle est couverte par les
  sauvegardes du home. La garder : une nouvelle clé oblige chaque navigateur à se réabonner, ce que le site fait seul
  au chargement suivant (les onglets fermés d'ici là ne reçoivent rien).
- Contact (`WEB_PUSH_SUBJECT`, facultatif) : par défaut `PUBLIC_URL` (`https://bije.pariente.org`), accepté par
  Google, Mozilla et Apple. Une adresse `mailto:` convient aussi.
- Vérifier après le déploiement : le journal ne dit pas `web push key unusable`, et
  `ls -l ~/bije/shared/secrets/web-push-vapid.pem` montre `-rw-------` (`verify-remote.sh` le vérifie quand la clé existe).
- `WEB_PUSH_ALLOW_ANY_ENDPOINT` reste absent en production (tests seulement) : avec un `PUBLIC_URL` en `https`, il
  empêche le serveur de démarrer, comme `KLIPY_ALLOW_PRIVATE` (#302).

## Exploitant (pages légales)

`/confidentialite.html`, `/support.html` et `/conditions.html` sont servies par le serveur lui-même (modèles
`server/legal/`, inclus dans le binaire) et nomment l'exploitant à partir de deux variables (#5) :

- `OPERATOR_NAME` : la personne ou l'association qui exploite le serveur. Absente : « l'exploitant de ce serveur ».
- `OPERATOR_CONTACT` : une adresse e-mail (devient un lien `mailto:`) ou une adresse web `https://…`. Absente : les
  pages ne donnent aucun contact, et le serveur écrit `OPERATOR_CONTACT not set` au démarrage.

Les deux font partie de l'installation. Comme la clé Klipy, leurs valeurs ne vont que dans `~/bije/shared/.env` du
serveur, jamais dans le dépôt (public) :

- Mise en service : ajouter les deux lignes à la main, entre apostrophes droites, par exemple
  `OPERATOR_NAME='Prénom Nom'` et `OPERATOR_CONTACT='adresse@exemple.fr'` (dotenvy refuse un espace hors guillemets ;
  pour une apostrophe dans le nom, utiliser ’), puis `ssh … '<home>/bije/current/release.sh restart'` et
  `deploy/verify.sh`. Vérifier : `curl -s https://<serveur>/support.html | grep -i contact`.
- `deploy/bootstrap.sh --rewrite-env` réécrit le `.env` : exporter `OPERATOR_NAME` et `OPERATOR_CONTACT` dans le
  terminal du Mac avant de le lancer, sinon les lignes reviennent vides.
- Ces pages ne viennent plus du site web (`web/public/`) : un serveur sans site (`WEB_DIR` absent) les sert aussi.

## Service « bije » (admin alwaysdata)

Dans les commandes ci-dessous, `<home>` est le résultat de `echo $HOME` sur le compte (le champ Commande d'un Service alwaysdata exige un chemin absolu : remplace `<home>` par ce résultat).

Avancé > Services > Ajouter un service :

- Commande : `<home>/bije/current/server`
- Répertoire de travail : `<home>/bije/shared` (le serveur y lit `.env`)
- Variables d'environnement : aucune
- Monitoring : `curl -fsS -m 3 -o /dev/null http://127.0.0.1:8300/health/live`

Le Service relance le serveur quand il s'arrête. Le bouton « Redémarrer » envoie SIGTERM : le serveur s'arrête proprement et le Service redémarre en sous 1 s. Après des échecs rapprochés, alwaysdata peut désactiver le Service : le réactiver dans l'admin une fois la cause corrigée. Logs du serveur : `~/admin/logs/services/<AAAA>/<id-du-service>-<AAAA-MM-JJ>.log` (un fichier par service et par jour ; chaque ligne commence par `[date] [pid] STDOUT: ` suivi du JSON du serveur).

## Première installation

1. `deploy/bootstrap.sh` : dossiers, clé APNs, `shared/.env` (demande le mot de passe PostgreSQL).
2. `deploy/deploy.sh stage` : construit, envoie et active la release sans redémarrer.
3. Créer le Service « bije » (ci-dessus), puis `deploy/deploy.sh check`.
4. Créer dans l'app un groupe qui ne contient que l'exploitant (et ses modérateurs), puis le choisir comme groupe de
   modération : `server moderation-group '<nom>'` (voir « Signalements et exclusions »).

## Déployer

    deploy/deploy.sh

Construit sur le Mac (`deploy/build.sh` : Rust 1.98.1, `cargo zigbuild`, glibc ≤ 2.36, arbre `server/`
propre), envoie `releases/<date>-<build>/`, vérifie sur le serveur que le binaire démarre
(`server version`, `ldd`), bascule `current`, envoie SIGTERM (arrêt propre en 30 s au plus, puis le Service
relance), et attend que `https://bije.pariente.org/health` annonce le nouveau build **et** une nouvelle
heure de démarrage. Sinon : retour automatique à la release précédente. Garde les 5 dernières releases. (Retour arrière testé et validé en production.)

- Retour arrière à la main : `ssh … '<home>/bije/current/release.sh rollback'`.
- Changer la configuration : éditer `<home>/bije/shared/.env` sur le serveur (ou `deploy/bootstrap.sh --rewrite-env`),
  puis `ssh … '<home>/bije/current/release.sh restart'`.
- Les migrations `sqlx` s'appliquent au démarrage du serveur.

## Déploiement automatique (GitHub → alwaysdata)

Chaque push sur `main` qui touche `server/` ou `deploy/` lance `.github/workflows/server.yml` :
`cargo test` (PostgreSQL 16 de test), tests des scripts, compilation (`deploy/build.sh`), archive
(`deploy/package.sh`), puis release GitHub `server-<build id>` (10 gardées). Les pull requests sont
testées mais jamais publiées.

Sur le serveur, la tâche planifiée lance `~/bije/current/autodeploy.sh` toutes les 2 minutes : il
installe une seule fois la release `server-*` la plus récente (téléchargement avec un jeton en lecture
seule, somme SHA-256, `release.sh activate`, attente de `/health`, retour arrière automatique). GitHub
n'a aucun accès au serveur.

- Journal : `~/bije/autodeploy/autodeploy.log` (`tail -f` pour suivre un déploiement).
- Sortie : un passage qui ne change rien n'affiche rien ; chaque événement (nouvelle release, « Déployé »,
  retour arrière, échec, jeton refusé…) affiche une ligne `autodeploy: …`. La sortie de la tâche planifiée
  est donc le flux des événements : si l'admin propose d'envoyer la sortie par e-mail, chaque e-mail est
  un événement. Un même échec n'est signalé qu'une fois, et « nouvelle release » une fois par release.
- Notification (optionnelle) : `NOTIFY_CMD` dans `~/bije/shared/autodeploy.env`, une commande shell qui
  reçoit chaque ligne d'événement sur son entrée standard, sans `GITHUB_TOKEN` dans son environnement,
  60 s au plus. Son échec n'arrête jamais un déploiement (sa sortie est ignorée : la tester à la main).
  Exemple : `NOTIFY_CMD='curl -fsS -m 20 --data-binary @- https://ntfy.sh/<sujet-secret>'`.
  Attention : `deploy/autodeploy-setup.sh` réécrit ce fichier (la remettre après un renouvellement du jeton).
- Pause : `touch ~/bije/autodeploy/disabled` ; reprise : `rm ~/bije/autodeploy/disabled`.
- Une release en échec est annulée puis ignorée ; seule une release plus récente est installée. Pour la
  retenter : `rm ~/bije/autodeploy/last-tag`.
- `deploy/deploy.sh` reste utilisable à la main ; les deux partagent le verrou `~/bije/deploy.lock`. Un
  build manuel plus récent n'est pas remplacé par une release déjà traitée.
- Jeton : GitHub > Settings > Developer settings > Fine-grained tokens, repo `bijsender` seul,
  permission « Contents: Read-only », expiration 1 an. Installer ou renouveler : `deploy/autodeploy-setup.sh`
  (il lance un premier passage en arrière-plan sur le serveur, détaché de la session SSH, et affiche la
  fin du journal après 5 s ; la suite se lit avec `tail -f`).
  Jeton expiré : le journal le dit une fois (« GitHub refuse l'accès… »).

Tâche planifiée (admin alwaysdata, Avancé > Tâches planifiées > Ajouter) :

- Type : exécuter une commande
- Commande : `/home/moncompte/bije/current/autodeploy.sh`
- Fréquence : `*/2 * * * *` (si l'admin refuse 2 minutes : la plus courte proposée)

## Invitations

Les invitations se font dans l'app (iPhone, Mac, Android, web) : Réglages › « Inviter quelqu'un » (`POST /invites`,
au plus 20 en cours par compte ; le serveur retient qui a invité qui, `server reports` l'affiche). Pour l'exploitant,
la commande reste possible ; depuis le Mac,

    deploy/invite.sh <utilisations> <jours>

affiche `https://bije.pariente.org/invite/<code>`, à envoyer ; le lien ou le code se colle dans l'écran
d'accueil de l'app.

### Signalements et exclusions (#3)

Un message signalé dans l'app est posté par bije_app dans le groupe de modération, à examiner sous 24 h (règle de
l'App Store). Les commandes se lancent sur le serveur, dans `~/bije/shared` (pour son `.env`) :

    ssh <compte>@<hôte> "cd ~/bije/shared && ~/bije/current/server moderation-group 'Modération'"
    ssh <compte>@<hôte> "cd ~/bije/shared && ~/bije/current/server reports"
    ssh <compte>@<hôte> "cd ~/bije/shared && ~/bije/current/server delete-message <id du message>"
    ssh <compte>@<hôte> "cd ~/bije/shared && ~/bije/current/server remove-user '<nom>'"

Choisir ce groupe fait partie de l'installation (le serveur écrit un `warn` à chaque démarrage tant qu'il ne l'est
pas). Un serveur neuf le crée tout seul avec le premier compte (« Modération », ce compte seul) ; la production avait
déjà ses comptes, rien n'y change. Il ne doit contenir que l'exploitant (et ses modérateurs) : ses membres lisent les messages signalés. Aucun autre
groupe ne le remplace, pas même celui de l'alerte disque ; sans lui, les signalements sont seulement enregistrés et
écrits dans les logs. `moderation-group` sans argument affiche le groupe actuel, `off` le retire. Détails :
`server/README.md`, section Modération.

### Mot de passe oublié

Il n'y a ni e-mail ni « mot de passe oublié » dans l'app. L'exploitant donne un nouveau mot de passe :

    ssh <compte>@<hôte> "cd ~/bije/shared && ~/bije/current/server reset-password '<nom ou id>'"

La commande affiche le nouveau mot de passe une seule fois (trois groupes de quatre, ex. `k7mq-x3vd-9tnp`) : le
transmettre en privé à la personne. Ses appareils déjà connectés le restent ; elle se connecte au nouveau avec son nom
et ce mot de passe. Railway : `/app/server reset-password '<nom>'` dans un terminal du serveur (`railway ssh`).

## Serveur de démonstration (`server demo-seed`)

Pour la relecture de l'App Store (#5, dossier `docs/app-store/README.md`), sur un serveur **dédié à la
démonstration**, jamais sur la production : la commande se sert de comptes existants s'ils portent les mêmes noms.

    server demo-seed
    server demo-seed --reset-passwords

Elle crée, s'ils manquent, trois comptes fictifs (« Apple Review », « Camille », « Hugo », conditions d'utilisation
acceptées), le groupe « Les copains » avec l'IA, une conversation à deux entre Camille et Apple Review, des messages,
des réactions et un sondage ; « Apple Review » y garde des non-lus pour le résumé. Elle affiche l'adresse du serveur,
puis le nom et le mot de passe généré de chaque compte créé. Relancée, elle ne recrée rien et ne change aucun mot de
passe ; `--reset-passwords` en génère de nouveaux pour les trois comptes. Elle ne touche pas au groupe de modération :
l'exploitant le crée avec son propre compte et le choisit avec `server moderation-group` (section précédente). Comme
les autres commandes, elle se lance dans le dossier du `.env` du serveur de démonstration, qui règle aussi ses
propres `OPERATOR_NAME` et `OPERATOR_CONTACT`.

## Vérifier

- `deploy/verify.sh` (depuis le Mac, ~7 min) : santé, `Cache-Control`, agents IA (métadonnées OAuth, 401 de `/mcp`), envoi de 20 Mio, envoi d'un vocal et attente de sa transcription (60 s au plus ;
  sauté quand `/health` dit `"transcription": "off"`), WebSocket tenu
  6 min avec un ping toutes les 30 s, limitation des connexions malgré des en-têtes forgés. Bloque l'IP
  de l'opérateur sur `/auth` pendant environ 1 minute. Crée puis supprime un utilisateur « Sonde … ». (Testé en production.)
- `ssh … '<home>/bije/current/verify-remote.sh'` : droits des secrets, clé APNs, `APNS_SANDBOX=false`
  (restera à `true` tant que les téléphones n'utiliseront que des builds Xcode ; passer à `false` après
  la première TestFlight ; voir `ios/README.md`), APNs en HTTP/2, Ollama via Tailscale, ACL, processus unique.
- Logs du serveur (JSON) : `~/admin/logs/services/<AAAA>/<id-du-service>-<AAAA-MM-JJ>.log`.

## Agenda Bije (Bijoux)

L'adresse `/agenda/<jeton>.ics` porte son jeton en clair : il apparaît donc dans les logs http (`hlogs`). Une personne
qui craint une fuite touche « Changer de lien » dans l'app : un nouveau jeton remplace l'ancien, qui cesse de marcher.

## Agents IA (MCP)

Rien à régler sur le proxy : `/mcp`, `/oauth/*` et `/.well-known/oauth-*` arrivent au binaire comme le reste
(réponses JSON, sans SSE). L'adresse publique vient de `PUBLIC_URL`, qui doit être l'origine seule
(`https://bije.pariente.org`, sans chemin) : c'est l'émetteur OAuth et la base de `/mcp`. Interrupteur d'urgence :
`MCP_ENABLED=false` dans `~/bije/shared/.env`, puis redémarrer le Service ; les agents reçoivent alors 404. Les
agents déjà connectés restent dans `devices` et reprennent quand on remet `true`. `verify.sh` vérifie les
métadonnées OAuth et le 401 de `/mcp`.

## Notes de version

`docs/notes-de-version.md` dit, version par version, ce qui change pour les utilisateurs (règles en tête du fichier).
Sa première section est reprise :

- dans les releases GitHub du serveur et de l'APK Android (`deploy/release-notes.sh`, appelé par les workflows) ;
- dans « Que tester » de TestFlight (`ios/ci_scripts/ci_post_xcodebuild.sh` écrit `ios/TestFlight/WhatToTest.*.txt`) ;
- dans un groupe Bije : au démarrage d'une nouvelle version, le compte système bije_app y poste « 🆕 Nouvelle version de Bije (…) » suivi
  des notes. Une fois par version (l'identifiant du message porte la version) ; jamais pour `Prochaine version`.
  Les notes sont celles du binaire (compilées avec lui).

Choisir le groupe, depuis le Mac (pas de redémarrage : le choix est en base ; la prochaine version y sera annoncée)

    deploy/release-group.sh "Improve Bije"

Sans argument, le script affiche le groupe actuel ; `off` coupe l'annonce.

## Alerte disque (#187)

Le quota du compte compte tout le home (médias, logs alwaysdata, releases) et la base PostgreSQL. Chaque jour, le
serveur mesure le home, y ajoute la taille de la base (`pg_database_size`) et, au-dessus du seuil (12 Go, pour un
quota de 14,65 Go au 6/10), le compte système bije_app écrit dans le groupe choisi, avec la notification push habituelle : au franchissement,
puis une fois par semaine tant que l'espace reste au-dessus.

Choisir le groupe, depuis le Mac (pas de redémarrage : le choix est en base)

    deploy/alert-group.sh "Tech"

Sans argument, le script affiche le groupe actuel ; `off` coupe l'alerte. Si plusieurs groupes portent ce nom, le
serveur liste leurs ids : relancer avec l'id voulu.

### Changer le seuil (par exemple après un changement de quota)

Le seuil est `DISK_ALERT_GB` (en Go, 10⁹ octets), à régler à environ 80 % du quota ; `0` coupe l'alerte.

1. Sur le serveur, dans `~/bije/shared/.env` : modifier la ligne `DISK_ALERT_GB=` (l'ajouter si elle manque :
   un `.env` d'avant le 16/10 ne l'a pas, et le défaut du serveur est alors 12).
2. Redémarrer le Service `bije` (admin alwaysdata), puis lancer `deploy/verify.sh`. La mesure tourne au démarrage :
   le log « account disk usage » montre le total, et l'alerte part tout de suite si le nouveau seuil est dépassé.
3. Changer aussi la valeur par défaut dans `deploy/lib.sh` (`render_env`) et son test (`deploy/tests/lib_test.sh`) :
   sinon un `deploy/bootstrap.sh --rewrite-env` remettrait l'ancien seuil.
4. Mettre à jour le quota relevé dans « Constats plateforme » ci-dessus.

- Logs : « account disk usage » (home, base et total, en octets), « media disk usage », « disk alert posted ».
- Le message donne le total, puis la part des médias et celle de la base.

## Sauvegardes et restauration

alwaysdata sauvegarde chaque nuit les fichiers du compte et les bases, conservées 30 jours dans un autre
centre de données (hors quota). Tout Bije est dans le home : `~/bije/shared/media` (photos),
`~/bije/shared/.env`, la clé APNs, la clé VAPID et celle des réglages de l'IA (`shared/secrets/`). Les sauvegardes se lisent dans `~/admin/backup/<date>/`
(`crons/`, `files/`, `mails/`, `postgresql/`, plus `latest`) : le dump est
`postgresql/moncompte_bije.sql.zst`, les fichiers reprennent l'arborescence du home sous `files/`
(`files/bije/shared/media/…`).
Écart avec le spec : pas de `pg_dump` chiffré `age` poussé ailleurs ; on s'appuie sur ces sauvegardes.

Exercice de restauration (à refaire après un changement de schéma, et au moins une fois par trimestre) :

    ssh … '~/bije/current/restore-drill.sh moncompte_bije_restore'          # dernière sauvegarde
    ssh … '~/bije/current/restore-drill.sh moncompte_bije_restore 2026-10-02' # une date précise
    ssh … '~/bije/current/restore-drill.sh clean moncompte_bije_restore'

Il charge le dump dans la base vide `moncompte_bije_restore`, compare les nombres de lignes avec la
production, vérifie 20 photos au hasard dans la sauvegarde de fichiers, et refuse un dump qui changerait
de base (`\connect`, `CREATE DATABASE`). Il ne fait que lire la production. Il se termine par la ligne
`RESTORE OK` (précédée de `__BIJE__restore=OK` pour un appelant qui filtre la bannière SSH).

Restauration réelle : Avancé > Restaurer des sauvegardes dans l'admin (fichiers et base), ou à la main :
arrêter le Service « bije », recharger le dump dans la base de production avec `psql`, recopier
`media/` depuis `~/admin/backup/<date>/…/bije/shared/media`, relancer le Service. Les iPhones reçoivent
`sync_reset` si la base est plus ancienne que leur curseur et se resynchronisent.
