#!/usr/bin/env bash
# Prints the tailnet policy snippet for Bije with the home server's Tailscale IP from deploy/deploy.env.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" OLLAMA_TS_IP
cat <<EOF
// ATTENTION : ceci est un extrait à fusionner, pas une politique complète.
// Dès que "grants" contient des règles explicites, seul ce qui est listé est autorisé : fusionner
// cet extrait REMPLACE la règle par défaut « tout vers tout ». Avant d'enregistrer, vérifier que
// ta politique actuelle garde ce dont tu as besoin : règles pour les autres membres du tailnet
// (ex. leonpariente@...), appareils partagés, et nœuds proposant un exit node (autogroup:internet).
// En cas de doute, coller ta politique actuelle avant de fusionner et recopier les règles
// manquantes dans "grants".
//
// Avant de rejoindre avec la clé tagguée : si un nœud « bije-alwaysdata » existe déjà sans tag
// (essai manuel), le supprimer dans l'admin (Machines > bije-alwaysdata > menu "..." > Delete).
// Sinon le nouveau nœud s'appellera bije-alwaysdata-1 et l'ancien garde son accès non restreint.
//
// Bije : à fusionner dans le fichier de politique du tailnet (admin Tailscale > Access controls).
// Le nœud alwaysdata, tagué, ne profite plus de « tout vers tout » et ne joint que la porte Ollama (11435).
{
  "tagOwners": {
    "tag:llm": ["autogroup:admin"],
  },
  "hosts": {
    "maison-gpu": "$OLLAMA_TS_IP",
  },
  "grants": [
    // Les membres gardent l'accès complet entre leurs appareils (à adapter : voir l'avertissement).
    {"src": ["autogroup:member"], "dst": ["*"], "ip": ["*"]},
    // Le nœud alwaysdata ne joint que la porte filtrante devant Ollama (deploy/home/ollama-gate.Caddyfile).
    {"src": ["tag:llm"], "dst": ["maison-gpu"], "ip": ["tcp:11435"]},
  ],
  "tests": [
    {"src": "tag:llm", "accept": ["maison-gpu:11435"], "deny": ["maison-gpu:11434", "maison-gpu:22", "maison-gpu:80"]},
  ],
}
EOF
