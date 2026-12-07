#!/usr/bin/env bash
# Installs the static Tailscale binaries for the userspace Service, under ~/bije/tailscale.
# Idempotent. Runs on the alwaysdata account (and on the Mac for a dry run: TS_DIR=<tmp>).
#   . deploy/deploy.env && ssh "$DEPLOY_USER@$DEPLOY_HOST" 'bash -s' < deploy/tailscale/install.sh
# TS_VERSION=x.y.z pins a version; default: the current stable one.
# Only `tailscale` and `tailscaled` are kept (the account quota is tight); leftover full
# extractions (tailscale_*_amd64) and interrupted downloads (.dl.*) are removed.
set -euo pipefail
TS_DIR="${TS_DIR:-$HOME/bije/tailscale}"
ARCH=amd64
sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{print $1}'; }

mkdir -p "$TS_DIR"
# Leftovers from a manual test: full extractions and interrupted downloads.
leftovers=()
for d in "$TS_DIR"/tailscale_*_"$ARCH" "$TS_DIR"/.dl.*; do
  if [ -e "$d" ]; then leftovers+=("$d"); fi
done
if [ "${#leftovers[@]}" -gt 0 ]; then
  freed_kb="$(du -sk "${leftovers[@]}" | awk '{s += $1} END {print s}')"
  rm -rf "${leftovers[@]}"
  echo "restes supprimés : ${#leftovers[@]} élément(s), $((freed_kb / 1024)) Mio libérés"
fi

version="${TS_VERSION:-}"
if [ -z "$version" ]; then
  version="$(curl -fsS "https://pkgs.tailscale.com/stable/?mode=json" \
    | python3 -c 'import json, sys; print(json.load(sys.stdin)["TarballsVersion"])')" \
    || { echo "version introuvable : ouvrir https://pkgs.tailscale.com/stable/ et relancer avec TS_VERSION=x.y.z" >&2; exit 1; }
fi
tarball="tailscale_${version}_${ARCH}.tgz"
dest="$TS_DIR/$version"
if [ ! -x "$dest/tailscaled" ]; then
  tmp="$(mktemp -d "$TS_DIR/.dl.XXXXXX")"
  curl -fsSL -o "$tmp/$tarball" "https://pkgs.tailscale.com/stable/$tarball"
  expected="$(curl -fsSL "https://pkgs.tailscale.com/stable/$tarball.sha256" | awk '{print $1}')"
  actual="$(sha256 "$tmp/$tarball")"
  [ "$expected" = "$actual" ] || { echo "sha256 inattendu pour $tarball : $actual (attendu $expected)" >&2; rm -rf "$tmp"; exit 1; }
  tar -xzf "$tmp/$tarball" -C "$tmp"
  mkdir -p "$dest"
  install -m 755 "$tmp/tailscale_${version}_${ARCH}/tailscale" "$tmp/tailscale_${version}_${ARCH}/tailscaled" "$dest/"
  rm -rf "$tmp"
fi
ln -sfn "$version" "$TS_DIR/current"
chmod 700 "$TS_DIR"
if [ -e "$TS_DIR/state" ]; then chmod 600 "$TS_DIR/state"; fi
echo "tailscale $version installé dans $dest"
if [ "$(uname -s)" = Linux ]; then "$TS_DIR/current/tailscaled" --version | head -1; fi
