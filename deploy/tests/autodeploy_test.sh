# shellcheck shell=bash disable=SC2016 # sourced by run.sh
# Tests of deploy/remote/autodeploy.sh against a fake ~/bije tree and a fake GitHub API (fakes.sh).
# shellcheck source=SCRIPTDIR/fakes.sh
. "$DEPLOY_DIR/tests/fakes.sh"
AROOT="$TMP/bije"
WWW="$TMP/www"
FAKE_LOG="$TMP/log"
TOKEN="tok-$$-secret"
mkdir -p "$AROOT/releases" "$AROOT/shared" "$WWW/repos/o/r" "$WWW/assets" "$FAKE_LOG" "$TMP/curlbin"
start_api "$WWW" "$TOKEN"
API="http://127.0.0.1:$API_PORT"

# A curl wrapper that logs its arguments: the token must never be one of them.
REAL_CURL="$(command -v curl)"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/curl-args"\nexec "%s" "$@"\n' "$FAKE_LOG" "$REAL_CURL" > "$TMP/curlbin/curl"
chmod +x "$TMP/curlbin/curl"

# Restart of the fake server: /health then reports the build `current` points at, with a new start
# time, unless that build is listed in $TMP/broken (it then never answers).
cat > "$TMP/restart.sh" <<EOF
#!/usr/bin/env bash
id="\$(cat "$AROOT/current/BUILD_ID")"
n=\$(( \$(cat "$TMP/n" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "$TMP/n"
if grep -qx "\$id" "$TMP/broken" 2>/dev/null; then rm -f "$WWW/health"
else printf '{"status":"ok","version":"%s","started_at":"t%s"}' "\$id" "\$n" > "$WWW/health"; fi
EOF
chmod +x "$TMP/restart.sh"

# make_pkg <build id in the archive> <asset number>: packs a fake release with deploy/package.sh and
# serves the archive as asset <n> and its sha256 as asset <n>.sha256.
make_pkg() {
  local d="$TMP/dist-$2"
  mkdir -p "$d"
  printf '#!/bin/sh\n[ "$1" = version ] && echo %s\n' "$1" > "$d/server"
  chmod +x "$d/server"
  echo "$1" > "$d/BUILD_ID"
  mkdir -p "$d/ai"
  echo '// ai' > "$d/ai/bridge.mjs"
  DIST="$d" "$DEPLOY_DIR/package.sh" >/dev/null
  cp "$d/bije-server-$1.tar.gz" "$WWW/assets/$2"
  cp "$d/bije-server-$1.tar.gz.sha256" "$WWW/assets/$2.sha256"
}
# rel_json <tag id> <created_at> <asset number>: one release of the fake list.
rel_json() {
  printf '{"tag_name":"server-%s","draft":false,"created_at":"%s","assets":[{"name":"bije-server-%s.tar.gz","url":"%s/assets/%s"},{"name":"bije-server-%s.tar.gz.sha256","url":"%s/assets/%s.sha256"}]}' \
    "$1" "$2" "$1" "$API" "$3" "$1" "$API" "$3"
}
# releases <json...>: writes the fake release list (in the given order).
releases() { local IFS=,; printf '[%s]\n' "$*" > "$WWW/repos/o/r/releases"; }
ad() {
  env PATH="$TMP/curlbin:$PATH" BIJE_ROOT="$AROOT" BIJE_RESTART_CMD="$TMP/restart.sh" HEALTH_POLL_SECS=0.2 \
    "$AROOT/current/autodeploy.sh" >"$TMP/ad.out" 2>&1
}
# quiet: the last run printed nothing (a run that changes nothing is silent: the task output is the
# event stream). said <text>: the last run printed <text>.
quiet() { test ! -s "$TMP/ad.out" || { sed 's/^/     sortie : /' "$TMP/ad.out"; return 1; }; }
said() { grep -q "$1" "$TMP/ad.out"; }
cur() { cat "$AROOT/current/BUILD_ID"; }
alog() { cat "$AROOT/autodeploy/autodeploy.log" 2>/dev/null; }
calls() { grep -c "$1" "$FAKE_LOG/api-calls" 2>/dev/null || true; }

A=aaaaaaaaaaaa B=bbbbbbbbbbbb C=cccccccccccc D=dddddddddddd E=eeeeeeeeeeee F=ffffffffffff
# Initial tree: release A in place (as deploy/deploy.sh leaves it), /health reports A.
make_pkg "$A" 1
mkdir -p "$AROOT/releases/20260101T000000Z-$A"
tar -xzf "$WWW/assets/1" -C "$AROOT/releases/20260101T000000Z-$A"
ln -s "releases/20260101T000000Z-$A" "$AROOT/current"
printf '{"status":"ok","version":"%s","started_at":"t0"}' "$A" > "$WWW/health"
releases

# NOTIFY_CMD records each event and whether GITHUB_TOKEN reached it, then fails (must not matter).
NOTIFY="$TMP/notify"
printf 'GITHUB_REPO=o/r\nGITHUB_TOKEN=%s\nGITHUB_API=%s\nHEALTH_URL=%s/health\nHEALTH_TIMEOUT_SECS=4\nSHUTDOWN_GRACE_SECS=1\nMIN_FREE_MB=1\n' \
  "$TOKEN" "$API" "$API" > "$AROOT/shared/autodeploy.env"
printf '%s\n' "NOTIFY_CMD='cat >> \"$NOTIFY\"; echo \"jeton=\${GITHUB_TOKEN:-absent}\" >> \"$NOTIFY\"; exit 3'" >> "$AROOT/shared/autodeploy.env"
chmod 644 "$AROOT/shared/autodeploy.env"
check_fails "autodeploy : refuse un autodeploy.env lisible par d'autres" ad
check "autodeploy : message 600" grep -q "600" "$AROOT/autodeploy/autodeploy.log"
chmod 600 "$AROOT/shared/autodeploy.env"

check "autodeploy : aucune release serveur, rien à faire" ad
check "autodeploy : rien à faire, aucune sortie" quiet
check "autodeploy : aucune release, current inchangé" eq "$(cur)" "$A"
check "autodeploy : le jeton est envoyé" test "$(calls '/repos/o/r/releases auth')" -ge 1

# Token refused: logged once, not at every run.
sed -i.bak "s/^GITHUB_TOKEN=.*/GITHUB_TOKEN=mauvais/" "$AROOT/shared/autodeploy.env"
check_fails "autodeploy : jeton refusé" ad
check "autodeploy : jeton refusé, une ligne en sortie" said "HTTP 401"
check_fails "autodeploy : jeton refusé (2e passage)" ad
check "autodeploy : jeton refusé (2e passage), aucune sortie" quiet
check "autodeploy : NOTIFY_CMD reçoit le refus du jeton, une fois" eq "$(grep -c 'HTTP 401' "$NOTIFY")" 1
# log() never aborts the script: with an unwritable log, the event still reaches the output.
rm -f "$AROOT/autodeploy/last-error"
chmod 400 "$AROOT/autodeploy/autodeploy.log"
check_fails "autodeploy : journal non inscriptible, jeton refusé" ad
check "autodeploy : journal non inscriptible, l'événement est quand même affiché" said "HTTP 401"
chmod 600 "$AROOT/autodeploy/autodeploy.log"
check "autodeploy : 401 journalisé une fois" eq "$(grep -c 'HTTP 401' "$AROOT/autodeploy/autodeploy.log")" 1
sed -i.bak "s/^GITHUB_TOKEN=.*/GITHUB_TOKEN=$TOKEN/" "$AROOT/shared/autodeploy.env"
chmod 600 "$AROOT/shared/autodeploy.env"

# A new release B: installed, health checked, recorded.
make_pkg "$B" 2
releases "$(rel_json "$B" 2026-10-03T10:00:00Z 2)"
check "autodeploy : release B déployée" ad
check "autodeploy : B, « Déployé » en sortie" said "Déployé : .*-$B"
check "autodeploy : NOTIFY_CMD reçoit « Déployé »" grep -q "Déployé : .*-$B" "$NOTIFY"
check "autodeploy : NOTIFY_CMD sans GITHUB_TOKEN" grep -q "jeton=absent" "$NOTIFY"
check "autodeploy : NOTIFY_CMD ne reçoit jamais le jeton" test -z "$(grep -F "$TOKEN" "$NOTIFY")"
check "autodeploy : current = B" eq "$(cur)" "$B"
check "autodeploy : /health annonce B" grep -q "\"version\":\"$B\"" "$WWW/health"
check "autodeploy : last-tag = server-B" eq "$(cat "$AROOT/autodeploy/last-tag")" "server-$B"
check "autodeploy : journal « Déployé »" grep -q "Déployé : .*-$B" "$AROOT/autodeploy/autodeploy.log"
check "autodeploy : verrou libéré" test ! -e "$AROOT/deploy.lock"
check "autodeploy : pas de dossier temporaire restant" test -z "$(find "$AROOT/autodeploy" -name 'tmp.*')"
n_assets="$(calls '/assets/')"
check "autodeploy : 2e passage sans rien télécharger" ad
check "autodeploy : 2e passage, aucune sortie" quiet
check "autodeploy : 2e passage, aucun téléchargement" eq "$(calls '/assets/')" "$n_assets"

# A broken release C (listed after B but created later: the newest by created_at wins): rolled back once,
# never retried.
make_pkg "$C" 3
echo "$C" > "$TMP/broken"
releases "$(rel_json "$B" 2026-10-03T10:00:00Z 2)" "$(rel_json "$C" 2026-10-03T11:00:00Z 3)"
check_fails "autodeploy : release C en échec" ad
check "autodeploy : retour à B" eq "$(cur)" "$B"
check "autodeploy : /health annonce B après le retour" grep -q "\"version\":\"$B\"" "$WWW/health"
check "autodeploy : journal « retour arrière OK »" grep -q "retour arrière OK" "$AROOT/autodeploy/autodeploy.log"
check "autodeploy : retour arrière en sortie" said "retour arrière OK"
check "autodeploy : NOTIFY_CMD reçoit le retour arrière" grep -q "retour arrière OK" "$NOTIFY"
n_assets="$(calls '/assets/')"
check "autodeploy : pas de nouvel essai de C" ad
check "autodeploy : pas de nouvel essai de C, aucune sortie" quiet
check "autodeploy : C pas retéléchargée" eq "$(calls '/assets/')" "$n_assets"
check "autodeploy : toujours B" eq "$(cur)" "$B"

# Corrupted archive D: refused before any switch, retried later (not recorded).
make_pkg "$D" 4
printf 'corrompu' >> "$WWW/assets/4"
releases "$(rel_json "$D" 2026-10-03T12:00:00Z 4)"
check_fails "autodeploy : archive D corrompue refusée" ad
check "autodeploy : D corrompue, toujours B" eq "$(cur)" "$B"
check "autodeploy : D corrompue, message SHA-256" grep -q "SHA-256" "$AROOT/autodeploy/autodeploy.log"
check "autodeploy : D corrompue, aucune release D installée" test -z "$(find "$AROOT/releases" -maxdepth 1 -name "*-$D")"
check "autodeploy : D corrompue, échec en sortie" said "SHA-256"
check_fails "autodeploy : D corrompue, retentée au passage suivant" ad
check "autodeploy : D corrompue retentée, aucune sortie" quiet
check "autodeploy : « nouvelle release » de D journalisée une fois" eq "$(grep -c "nouvelle release server-$D" "$AROOT/autodeploy/autodeploy.log")" 1
check "autodeploy : NOTIFY_CMD prévenu une fois de D" eq "$(grep -c "nouvelle release server-$D" "$NOTIFY")" 1

# Archive whose BUILD_ID does not match its tag: refused.
make_pkg "$E" 5
releases "$(rel_json "$F" 2026-10-03T13:00:00Z 5)"
check_fails "autodeploy : BUILD_ID différent du tag refusé" ad
check "autodeploy : BUILD_ID différent, toujours B" eq "$(cur)" "$B"

# A manual deploy (deploy/deploy.sh) of a newer local build: the already handled main release is not
# put back over it.
make_pkg "$E" 6
releases "$(rel_json "$E" 2026-10-03T14:00:00Z 6)"
check "autodeploy : release E déployée" ad
mkdir -p "$AROOT/releases/20261003T150000Z-$F"
tar -xzf "$WWW/assets/1" -C "$AROOT/releases/20261003T150000Z-$F"
echo "$F" > "$AROOT/releases/20261003T150000Z-$F/BUILD_ID"
ln -sfn "releases/20261003T150000Z-$F" "$AROOT/current"
check "autodeploy : déploiement manuel respecté" ad
check "autodeploy : déploiement manuel toujours en place" eq "$(cur)" "$F"

# Pause and lock.
make_pkg "$D" 7
releases "$(rel_json "$D" 2026-10-03T16:00:00Z 7)"
touch "$AROOT/autodeploy/disabled"
n_api="$(calls '/repos/')"
check "autodeploy : en pause, sort sans erreur" ad
check "autodeploy : en pause, aucune sortie" quiet
check "autodeploy : en pause, aucun appel GitHub" eq "$(calls '/repos/')" "$n_api"
rm "$AROOT/autodeploy/disabled"
mkdir "$AROOT/deploy.lock"
check "autodeploy : verrou pris, sort sans erreur" ad
check "autodeploy : verrou pris, aucune sortie" quiet
check "autodeploy : verrou pris, aucun appel GitHub" eq "$(calls '/repos/')" "$n_api"
check "autodeploy : verrou d'un autre déploiement conservé" test -d "$AROOT/deploy.lock"
rmdir "$AROOT/deploy.lock"

check "autodeploy : le jeton n'apparaît jamais dans les arguments de curl" test -z "$(grep -F "$TOKEN" "$FAKE_LOG/curl-args")"
check "autodeploy : prune garde au plus KEEP_RELEASES + current + previous" test "$(find "$AROOT/releases" -mindepth 1 -maxdepth 1 -type d | wc -l)" -le 7
stop_api
