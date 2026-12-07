#!/usr/bin/env bash
# One-time setup of the alwaysdata account for Bije, from the Mac: directories, APNs key (chmod 600),
# production .env (chmod 600). The DB password and the Ollama gate secret are typed here and never written on the Mac.
#   deploy/bootstrap.sh                 create what is missing
#   deploy/bootstrap.sh --rewrite-env   rewrite shared/.env (asks the password and the gate secret again)
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=SCRIPTDIR/lib.sh
. "$DEPLOY_DIR/lib.sh"
load_env "$DEPLOY_DIR/deploy.env" DEPLOY_HOST DEPLOY_USER REMOTE_ROOT DB_HOST DB_NAME DB_USER OLLAMA_TS_IP
KEY_NAME=AuthKey_S52CQLGGRK.p8
KEY_LOCAL="${APNS_KEY_LOCAL:-$HOME/.config/bije/$KEY_NAME}"
[ -f "$KEY_LOCAL" ] || die "clé APNs absente : $KEY_LOCAL"
SSH=(ssh -o BatchMode=yes "$DEPLOY_USER@$DEPLOY_HOST")
S="$REMOTE_ROOT/shared"

check_remote_space "${SSH[@]}"
# Only exit codes are read from these SSH calls: their stdout (the account banner) is dropped.
"${SSH[@]}" "umask 077 && mkdir -p '$REMOTE_ROOT/releases' '$S/media' '$S/secrets' && chmod 700 '$S/secrets'" >/dev/null

if "${SSH[@]}" "test -s '$S/secrets/$KEY_NAME'" >/dev/null; then
  echo "clé APNs : déjà présente"
else
  # SFTP into the 700 secrets directory, then chmod 600 and rename: never a half-written key in place.
  echo "put $(sftp_quote "$KEY_LOCAL") $(sftp_quote "$S/secrets/$KEY_NAME.new")" | sftp_batch "$DEPLOY_USER@$DEPLOY_HOST" ||
    die "envoi SFTP de la clé APNs impossible"
  "${SSH[@]}" "chmod 600 '$S/secrets/$KEY_NAME.new' && mv '$S/secrets/$KEY_NAME.new' '$S/secrets/$KEY_NAME'" >/dev/null ||
    die "clé APNs envoyée mais pas mise en place ($S/secrets/$KEY_NAME.new)"
  echo "clé APNs : copiée"
fi

if "${SSH[@]}" "test -s '$S/.env'" >/dev/null && [ "${1:-}" != "--rewrite-env" ]; then
  echo ".env : déjà présent (--rewrite-env pour le réécrire)"
else
  read -rsp "Mot de passe PostgreSQL de $DB_USER : " DB_PASSWORD
  echo
  [ -n "$DB_PASSWORD" ] || die "mot de passe vide"
  read -rsp "Secret de la porte Ollama (affiché par install-ollama-gate.sh sur tourllm) : " AI_TOKEN
  echo
  # Built and checked in memory first: a failed render must never replace the production .env.
  content="$(render_env "$DB_PASSWORD" "$AI_TOKEN")" || die ".env non généré : rien n'a été modifié sur le serveur"
  unset DB_PASSWORD AI_TOKEN
  grep -q "^DATABASE_URL='postgres://" <<<"$content" || die ".env généré invalide : rien n'a été modifié sur le serveur"
  # Through the SSH stdin, not SFTP: the password is never written to a file on the Mac. The copy is
  # checked by its SHA-256, read back by marker, before it replaces the production .env.
  want="$(printf '%s\n' "$content" | shasum -a 256 | cut -d' ' -f1)"
  printf '%s\n' "$content" | "${SSH[@]}" "umask 077 && cat > '$S/.env.new' && chmod 600 '$S/.env.new'" >/dev/null ||
    die ".env non envoyé : rien n'a été modifié sur le serveur"
  got="$(remote_value sha256 "sha256sum '$S/.env.new' | cut -d' ' -f1" "${SSH[@]}")" || got=""
  if [ "$got" != "$want" ]; then
    "${SSH[@]}" "rm -f '$S/.env.new'" >/dev/null || true
    die ".env reçu altéré sur le serveur (empreinte « $got ») : rien n'a été modifié"
  fi
  "${SSH[@]}" "mv '$S/.env.new' '$S/.env'" >/dev/null || die "mise en place du .env impossible ($S/.env.new)"
  echo ".env : écrit"
fi
# Display only (the banner may precede it).
"${SSH[@]}" "ls -la '$S' '$S/secrets'"
