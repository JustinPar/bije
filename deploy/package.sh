#!/usr/bin/env bash
# Packs deploy/dist (from deploy/build.sh, web app included) into the release archive that deploy/remote/autodeploy.sh installs.
# Output: $DIST/bije-server-<BUILD_ID>.tar.gz and $DIST/bije-server-<BUILD_ID>.tar.gz.sha256 (sha256sum
# format, file name only); prints the archive path. DIST defaults to deploy/dist.
set -euo pipefail
DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
DIST="${DIST:-$DEPLOY_DIR/dist}"
die() { echo "package.sh: $*" >&2; exit 1; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

[ -x "$DIST/server" ] || die "binaire absent : $DIST/server (lancer deploy/build.sh)"
id="$(cat "$DIST/BUILD_ID" 2>/dev/null || true)"
[ -n "$id" ] || die "BUILD_ID absent ou vide dans $DIST"
case "$id" in *-dirty) die "build $id : on ne publie pas le build d'un arbre modifié" ;; esac

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$DIST/server" "$DIST/BUILD_ID" "$stage/"
if [ -f "$DIST/build-info.txt" ]; then cp "$DIST/build-info.txt" "$stage/"; fi
cp "$DEPLOY_DIR"/remote/*.sh "$DEPLOY_DIR/lib.sh" "$stage/"
# The web app, next to the binary (the server's WEB_DIR default). Without it the server has no site.
if [ -f "$DIST/web/index.html" ]; then cp -R "$DIST/web" "$stage/web"; fi
# The AI process, next to the binary (the server's AI_DIR default). Without it @ia no longer answers: refused.
[ -f "$DIST/ai/bridge.mjs" ] || die "programme d'IA absent : $DIST/ai/bridge.mjs (lancer deploy/build.sh)"
cp -R "$DIST/ai" "$stage/ai"
chmod 750 "$stage/server" "$stage"/*.sh
name="bije-server-$id.tar.gz"
# COPYFILE_DISABLE: no AppleDouble ._ files when packing on the Mac.
COPYFILE_DISABLE=1 tar -czf "$DIST/$name" -C "$stage" .
(cd "$DIST" && sha256 "$name" > "$name.sha256")
echo "$DIST/$name"
