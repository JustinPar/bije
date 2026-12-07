#!/usr/bin/env bash
# Installs or updates the Whisper service on tourllm (voice messages, #14,
# docs/superpowers/specs/2026-10-12-voice-messages-design.md). Run as root from a copy of deploy/home/:
#   sudo ./install-whisper.sh
# Builds whisper.cpp's whisper-server at a pinned tag (static, CPU), downloads the model and installs
# bije-whisper.service on 127.0.0.1:8178. The Ollama gate forwards POST /whisper/inference to it: run
# install-ollama-gate.sh afterwards.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TAG=v1.9.5                 # bump on purpose (with COMMIT), then re-run this script
COMMIT=d1be6fde11ac6e0407606b4e42fe72d34add8037  # what TAG points to; checked after checkout
MODEL_SHA256=394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
MODEL_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin"
MODEL=large-v3-turbo-q5_0  # about 550 MB; measured choice, see the spec
ROOT=/opt/bije-whisper
PORT=8178
die() { echo "$*" >&2; exit 1; }

[ "$(id -u)" = 0 ] || die "à lancer avec sudo"
[ -f "$HERE/bije-whisper.service" ] || die "fichier manquant : $HERE/bije-whisper.service"

apt-get install -y build-essential cmake ffmpeg git curl

install -d -m 755 "$ROOT" "$ROOT/bin" "$ROOT/models"
[ -d "$ROOT/src/.git" ] || git clone https://github.com/ggml-org/whisper.cpp.git "$ROOT/src"
git -C "$ROOT/src" fetch --tags --force origin
git -C "$ROOT/src" -c advice.detachedHead=false checkout --force "$COMMIT"
[ "$(git -C "$ROOT/src" rev-parse HEAD)" = "$COMMIT" ] || die "whisper.cpp : commit inattendu pour $TAG"
# Static: with shared libraries the program crashed at start (spec, « Compilation »). CPU only: the
# graphics card stays with gemma.
cmake -S "$ROOT/src" -B "$ROOT/src/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_BUILD_TESTS=OFF -DGGML_CUDA=OFF
cmake --build "$ROOT/src/build" --config Release -j "$(nproc)" --target whisper-server
install -m 755 "$ROOT/src/build/bin/whisper-server" "$ROOT/bin/whisper-server"

# Download the model ourselves (not the repo's script) and check its hash before it is used.
MODEL_FILE="$ROOT/models/ggml-$MODEL.bin"
model_ok() { [ -f "$1" ] && echo "$MODEL_SHA256  $1" | sha256sum -c --status; }
if ! model_ok "$MODEL_FILE"; then
  curl -fL --retry 3 -o "$MODEL_FILE.part" "$MODEL_URL"
  model_ok "$MODEL_FILE.part" || { rm -f "$MODEL_FILE.part"; die "modèle : somme SHA-256 inattendue"; }
  mv "$MODEL_FILE.part" "$MODEL_FILE"
fi

install -m 644 "$HERE/bije-whisper.service" /etc/systemd/system/bije-whisper.service
systemctl daemon-reload
systemctl enable bije-whisper
systemctl restart bije-whisper
# Loading the model takes a few seconds.
code=000
for _ in $(seq 1 60); do
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 2 "http://127.0.0.1:$PORT/health" || true)"
  [ "$code" = 200 ] && break
  sleep 1
done
[ "$code" = 200 ] || die "whisper-server ne répond pas sur 127.0.0.1:$PORT/health ($code) : journalctl -u bije-whisper -n 50"
echo "Whisper $TAG prêt sur 127.0.0.1:$PORT. Ensuite : sudo ./install-ollama-gate.sh (route /whisper/inference)."
