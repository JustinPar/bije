#!/usr/bin/env bash
# Platform probe, run on the hosting account before anything is installed. Use the wrapper, which
# prepends the shared disk measurement (bije_space_probe, defined once in deploy/lib.sh):
#   deploy/probe.sh
# Equivalent by hand: { source deploy/lib.sh; space_probe_snippet; cat deploy/remote/probe.sh; } | ssh user@host 'bash -s'
set -uo pipefail
echo "== système"
grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
echo "arch: $(uname -m)"
ldd --version 2>&1 | head -1
echo "== home et quota"
echo "HOME=$HOME"
df -h "$HOME" | tail -1
findmnt -no OPTIONS -T "$HOME" 2>/dev/null || echo "findmnt indisponible"
if declare -F bije_space_probe >/dev/null; then
  # Same write test as deploy.sh / bootstrap.sh (__BIJE__probe=ok|fail), df free MB, du estimate of the home in MB
  bije_space_probe "$HOME" 1
else
  echo "mesure d'espace absente : lancer deploy/probe.sh plutôt que ce script seul"
fi
echo "-- quota (si l'outil existe)"
quota -s 2>&1 | head -5 || true
echo "-- plus gros dossiers du home (Mo)"
du -sm "$HOME"/* "$HOME"/.[!.]* 2>/dev/null | sort -rn | head -8
t="$HOME/.bije-exec-test.sh"
printf '#!/bin/sh\necho exec-ok\n' > "$t" && chmod 700 "$t" && "$t" || echo "EXEC KO : le home est noexec"
rm -f "$t"
echo "== outils"
for c in bash curl rsync python3 psql zstdcat zstd pkill pgrep ldd sha256sum tar find; do
  printf '%-10s %s\n' "$c" "$(command -v "$c" || echo ABSENT)"
done
curl --version | head -1
curl --version | grep -qw HTTP2 && echo "curl : HTTP2 OK" || echo "curl : HTTP2 ABSENT"
python3 --version
psql --version
echo "== sortant"
curl -sS --http2 -o /dev/null -w 'APNs : HTTP/%{http_version} %{http_code}\n' -m 10 -X POST https://api.push.apple.com/3/device/0 || echo "APNs : KO"
curl -sS -o /dev/null -w 'pkgs.tailscale.com : %{http_code}\n' -m 10 "https://pkgs.tailscale.com/stable/?mode=json" || echo "pkgs.tailscale.com : KO"
echo "== processus et sauvegardes"
pgrep -u "$(id -u)" -l . | head -20
ls -1 "$HOME/admin/backup" 2>/dev/null | tail -3 || echo "pas de $HOME/admin/backup"
ls -1 "$HOME/admin/logs" 2>/dev/null || true
