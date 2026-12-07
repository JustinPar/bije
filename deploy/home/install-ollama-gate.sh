#!/usr/bin/env bash
# Installs or updates the Bije gate in front of Ollama on tourllm. Run as root from a copy of deploy/home/:
#   sudo ./install-ollama-gate.sh            install or update, keep the existing secret
#   sudo ./install-ollama-gate.sh --rotate   new secret (then deploy/bootstrap.sh --rewrite-env on the Mac)
# A new secret is printed: store it in the password manager, bootstrap.sh asks for it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ENVF=/etc/bije/ollama-gate.env
PORT=11435
die() { echo "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "à lancer avec sudo"
case "${1:-}" in ""|--rotate) ;; *) die "usage : install-ollama-gate.sh [--rotate]" ;; esac
for f in ollama-gate.Caddyfile ollama-gate-run.sh check-ollama-gate.sh bije-ollama-gate.service; do
  [ -f "$HERE/$f" ] || die "fichier manquant : $HERE/$f"
done
addr="$(tailscale ip -4 | head -1)"
[ -n "$addr" ] || die "adresse Tailscale introuvable (tailscale ip -4)"

if ! command -v caddy >/dev/null 2>&1; then
  # Official Caddy apt repository (https://caddyserver.com/docs/install#debian-ubuntu-raspbian).
  apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl gnupg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key |
    gpg --yes --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt >/etc/apt/sources.list.d/caddy-stable.list
  chmod o+r /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list
  apt-get update
  apt-get install -y caddy
  # The package's own service serves a default site on :80; the gate has its own unit.
  systemctl disable --now caddy
fi

install -d -m 755 /etc/bije
new=0
if [ ! -s "$ENVF" ] || [ "${1:-}" = --rotate ]; then
  token="$(openssl rand -hex 32)"
  new=1
else
  token="$(sed -n 's/^BIJE_AI_TOKEN=//p' "$ENVF")"
fi
(umask 077 && printf 'BIJE_AI_TOKEN=%s\nBIJE_GATE_ADDR=%s\n' "$token" "$addr" >"$ENVF.new")
chmod 600 "$ENVF.new"
mv "$ENVF.new" "$ENVF"

install -m 644 "$HERE/ollama-gate.Caddyfile" /etc/bije/ollama-gate.Caddyfile
install -m 755 "$HERE/ollama-gate-run.sh" /usr/local/bin/bije-ollama-gate
install -m 755 "$HERE/check-ollama-gate.sh" /usr/local/bin/check-ollama-gate
install -m 644 "$HERE/bije-ollama-gate.service" /etc/systemd/system/bije-ollama-gate.service
# Validate with the real settings before (re)starting.
# shellcheck source=/dev/null
(set -a && . "$ENVF" && set +a && caddy validate --config /etc/bije/ollama-gate.Caddyfile --adapter caddyfile >/dev/null) ||
  die "configuration Caddy invalide : service non redémarré"

systemctl daemon-reload
systemctl enable bije-ollama-gate
systemctl restart bije-ollama-gate
for _ in $(seq 1 20); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' -m 2 "http://$addr:$PORT/")" != 000 ] && break
  sleep 0.5
done
# Printed before the check: a failing check (e.g. Ollama down) must not lose a new secret.
if [ "$new" = 1 ]; then
  echo "Nouveau secret de la porte (à ranger dans le gestionnaire de mots de passe) :"
  echo "  $token"
  echo "Puis sur le Mac : deploy/bootstrap.sh --rewrite-env (il le demande après le mot de passe PostgreSQL)."
  echo "Pour le relire plus tard : sudo sed -n 's/^BIJE_AI_TOKEN=//p' $ENVF"
  echo
fi
# No token argument: the check reads it from $ENVF, so it never shows in ps.
/usr/local/bin/check-ollama-gate "http://$addr:$PORT"
