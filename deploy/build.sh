#!/usr/bin/env bash
# Release build of the Bije server for alwaysdata (Debian 12, x86_64, glibc 2.36), from macOS.
# Output: deploy/dist/server, deploy/dist/web (the web app, served by the server), deploy/dist/ai (the AI process, run by
# the server with the machine's Node.js), deploy/dist/BUILD_ID, deploy/dist/build-info.txt
# ALLOW_DIRTY=1 allows uncommitted changes in server/, web/ or ai/ (the build id then ends with -dirty).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/deploy/dist"
TOOLCHAIN=1.98.1
TARGET=x86_64-unknown-linux-gnu
GLIBC_MAX=2.36
export PATH="$HOME/.cargo/bin:$PATH"

die() { echo "build.sh: $*" >&2; exit 1; }
vsort() { sort -t. -k1,1n -k2,2n -k3,3n; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

command -v zig >/dev/null || die "zig manquant : brew install zig (Mac) ou action setup-zig (CI)"
command -v cargo-zigbuild >/dev/null || die "cargo-zigbuild manquant : cargo install cargo-zigbuild --locked"
command -v npm >/dev/null || die "npm manquant (Node 22 ou plus) : brew install node (Mac) ou action setup-node (CI)"
# Captured first: `grep -q` closing the pipe early could fail the pipeline under pipefail.
toolchains="$(rustup toolchain list)"
grep -q "^$TOOLCHAIN-" <<<"$toolchains" || rustup toolchain install "$TOOLCHAIN" --profile minimal
targets="$(rustup target list --installed --toolchain "$TOOLCHAIN")"
grep -qx "$TARGET" <<<"$targets" || rustup target add --toolchain "$TOOLCHAIN" "$TARGET"

cd "$ROOT"
# contract/: the binary embeds the API description and its examples (/openapi.json).
dirty="$(git status --porcelain -- server web ai contract)"
if [ -n "$dirty" ] && [ "${ALLOW_DIRTY:-0}" != 1 ]; then
  die "server/, web/, ai/ ou contract/ a des modifications non commitées (ALLOW_DIRTY=1 pour un build de test)"
fi
BUILD_ID="$(git rev-parse --short=12 HEAD)"
[ -n "$BUILD_ID" ] || die "build id vide (git rev-parse)"
if [ -n "$dirty" ]; then BUILD_ID="$BUILD_ID-dirty"; fi
export BIJE_BUILD_ID="$BUILD_ID"

(cd server && cargo +"$TOOLCHAIN" zigbuild --release --locked --target "$TARGET.$GLIBC_MAX")
BIN="$ROOT/server/target/$TARGET/release/server"
[ -x "$BIN" ] || die "binaire introuvable : $BIN"

# Checks on the Mac (the authoritative `ldd` and `server version` run on the server, in release.sh activate).
file "$BIN" | grep -q 'ELF 64-bit LSB .*x86-64' || die "pas un ELF x86-64 : $(file "$BIN")"
grep -aqF "$BUILD_ID" "$BIN" || die "le build id $BUILD_ID n'est pas dans le binaire (BIJE_BUILD_ID ignoré ?)"
symbols="$(strings -a "$BIN")"
glibc="$(grep -E '^GLIBC_[0-9]+\.[0-9]+(\.[0-9]+)?$' <<<"$symbols" | sed 's/^GLIBC_//' | vsort | tail -1 || true)"
[ -n "$glibc" ] || die "aucun symbole GLIBC_ trouvé"
newest="$(printf '%s\n%s\n' "$glibc" "$GLIBC_MAX" | vsort | tail -1)"
[ "$newest" = "$GLIBC_MAX" ] || die "le binaire demande GLIBC_$glibc, le serveur a $GLIBC_MAX"
libs="$(grep -E '^(lib[A-Za-z0-9_+-]+|ld-linux-x86-64)\.so(\.[0-9]+)*$' <<<"$symbols" | sort -u | tr '\n' ' ' || true)"
echo "bibliothèques référencées : $libs"
case "$libs" in *libssl*|*libcrypto*) die "OpenSSL lié : le serveur doit rester sur rustls" ;; esac

# The web app (web/dist), installed next to the binary: the server finds it there (WEB_DIR default).
(cd web && npm ci --no-audit --no-fund && npm run build)
[ -f web/dist/index.html ] || die "site introuvable : web/dist/index.html"

# The AI process (ai/dist), next to the binary too (AI_DIR default): one file, its dependencies inside.
(cd ai && npm ci --no-audit --no-fund && npm run build)
[ -f ai/dist/bridge.mjs ] || die "programme d'IA introuvable : ai/dist/bridge.mjs"

mkdir -p "$DIST"
cp "$BIN" "$DIST/server"
rm -rf "$DIST/web"
cp -R web/dist "$DIST/web"
rm -rf "$DIST/ai"
cp -R ai/dist "$DIST/ai"
printf '%s\n' "$BUILD_ID" > "$DIST/BUILD_ID"
{
  echo "build_id=$BUILD_ID"
  echo "toolchain=$(rustc +"$TOOLCHAIN" --version)"
  echo "zig=$(zig version)"
  echo "cargo-zigbuild=$(cargo-zigbuild --version)"
  echo "target=$TARGET.$GLIBC_MAX"
  echo "glibc_max_symbol=$glibc"
  echo "libs=$libs"
  echo "sha256=$(sha256 "$DIST/server" | cut -d' ' -f1)"
} > "$DIST/build-info.txt"
cat "$DIST/build-info.txt"
