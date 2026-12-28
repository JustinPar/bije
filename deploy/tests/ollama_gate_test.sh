# shellcheck shell=bash # sourced by run.sh
# Test of the Ollama gate (deploy/home/ollama-gate.Caddyfile started by ollama-gate-run.sh) against
# deploy/checks/fake_ollama.py, checked by deploy/home/check-ollama-gate.sh. Needs caddy: skipped
# on the Mac without it (brew install caddy), required in CI.
gate_test() {
  if ! command -v caddy >/dev/null 2>&1; then
    if [ -n "${CI:-}" ]; then ko "porte : caddy absent en CI"; else echo "skip - porte : caddy absent (brew install caddy)"; fi
    return 0
  fi
  local token up gate up_pid gate_pid wh wh_pid run code
  token="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
  up="$(free_port)"; gate="$(free_port)"
  wh="$(free_port)"
  run="$DEPLOY_DIR/home/ollama-gate-run.sh"
  quiet() { "$@" >"$TMP/quiet.out" 2>&1; }
  # A fake logs a body refused halfway only once the gate hangs up, maybe after curl has its 413. It serves one
  # connection at a time: when it answers this one, every earlier request is in its log.
  drain() { curl -s -o /dev/null -m 10 "http://127.0.0.1:$1/"; }

  # The runner refuses a missing or malformed secret: an empty one would let "Bearer " through.
  check_fails "lanceur : secret vide refusé" quiet env BIJE_AI_TOKEN= BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"
  check_fails "lanceur : secret court refusé" quiet env BIJE_AI_TOKEN=abc BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"
  check_fails "lanceur : secret en majuscules refusé" quiet env BIJE_AI_TOKEN="$(tr a-f A-F <<<"$token")" BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"
  check_fails "lanceur : adresse absente refusée" quiet env BIJE_AI_TOKEN="$token" BIJE_GATE_ADDR= CADDY=true "$run"
  check "lanceur : réglages valides acceptés" quiet env BIJE_AI_TOKEN="$token" BIJE_GATE_ADDR=127.0.0.1 CADDY=true "$run"

  python3 "$DEPLOY_DIR/checks/fake_ollama.py" "$up" "$TMP/upstream.log" &
  up_pid=$!
  python3 "$DEPLOY_DIR/checks/fake_ollama.py" "$wh" "$TMP/whisper.log" &
  wh_pid=$!
  env BIJE_AI_TOKEN="$token" BIJE_GATE_ADDR=127.0.0.1 BIJE_GATE_PORT="$gate" BIJE_OLLAMA_UPSTREAM="127.0.0.1:$up" BIJE_WHISPER_UPSTREAM="127.0.0.1:$wh" \
    BIJE_GATE_CONFIG="$DEPLOY_DIR/home/ollama-gate.Caddyfile" HOME="$TMP" XDG_DATA_HOME="$TMP/xdg" XDG_CONFIG_HOME="$TMP/xdg" \
    "$run" >"$TMP/gate.out" 2>&1 &
  gate_pid=$!
  for _ in $(seq 1 50); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "http://127.0.0.1:$gate/")" != 000 ] &&
      [ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "http://127.0.0.1:$up/")" != 000 ] &&
      [ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "http://127.0.0.1:$wh/")" != 000 ] && break
    sleep 0.2
  done

  check "porte : contrôles complets OK" quiet "$DEPLOY_DIR/home/check-ollama-gate.sh" "http://127.0.0.1:$gate" "$token"
  check "porte : sortie PORTE OK" grep -q "PORTE OK" "$TMP/quiet.out"
  # The check must catch an open Ollama: run it against the fake Ollama directly.
  check_fails "contrôle : détecte un Ollama sans porte" quiet "$DEPLOY_DIR/home/check-ollama-gate.sh" "http://127.0.0.1:$up" "$token"
  code="$(head -c 5000000 /dev/zero | curl -s -o /dev/null -w '%{http_code}' -m 10 -H "Authorization: Bearer $token" --data-binary @- "http://127.0.0.1:$gate/api/chat")"
  check "porte : corps de plus de 4 Mo refusé" eq "$code" 413
  code="$(head -c 5500000 /dev/zero | curl -s -o /dev/null -w '%{http_code}' -m 10 -H "Authorization: Bearer $token" -F "file=@-;filename=v.m4a" "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : Whisper accepte 5,5 Mo" eq "$code" 200
  code="$(head -c 6500000 /dev/zero | curl -s -o /dev/null -w '%{http_code}' -m 10 -H "Authorization: Bearer $token" -F "file=@-;filename=v.m4a" "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : Whisper refuse plus de 6 Mo" eq "$code" 413
  # From here on, the fake Whisper log must hold only the authorized calls.
  drain "$wh"
  : >"$TMP/whisper.log"
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -F "file=@$DEPLOY_DIR/../server/tests/fixtures/voice-2s.m4a" -F response_format=json "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : POST /whisper/inference avec secret transmis" eq "$code" 200
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -F "file=@$DEPLOY_DIR/../server/tests/fixtures/voice-2s.m4a" "http://127.0.0.1:$gate/whisper/inference")"
  check "porte : POST /whisper/inference sans secret refusé" eq "$code" 401
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d x "http://127.0.0.1:$gate/inference")"
  check "porte : /inference sans préfixe refusé" eq "$code" 403
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 --path-as-is -H "Authorization: Bearer $token" -d x "http://127.0.0.1:$gate/whisper/inference/../api/generate")"
  check "porte : /whisper/inference/../api/generate refusé" eq "$code" 403
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d x "http://127.0.0.1:$gate/whisper/health")"
  check "porte : POST /whisper/health refusé" eq "$code" 403
  check "porte : Whisper reçoit /inference sans le secret" eq "$(cat "$TMP/whisper.log")" "POST /inference auth=None"
  # From here on, the fake Ollama log must hold only the one authorized chat.
  drain "$up"
  : >"$TMP/upstream.log"

  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d '{"model":"m"}' "http://127.0.0.1:$gate/api/chat")"
  check "porte : POST /api/chat avec secret transmis" eq "$code" 200
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -d '{"model":"m"}' "http://127.0.0.1:$gate/api/chat")"
  check "porte : POST /api/chat sans secret refusé" eq "$code" 401
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 --path-as-is -H "Authorization: Bearer $token" "http://127.0.0.1:$gate/api/tags/../pull")"
  check "porte : /api/tags/../pull refusé" eq "$code" 403
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $token" -d '{}' "http://127.0.0.1:$gate/api/chat/")"
  check "porte : /api/chat/ refusé" eq "$code" 403
  # Any Host header (e.g. 127.0.0.1:8302 behind the SSH tunnel fallback, while the gate binds the Tailscale address) gets the same rules, never Caddy's empty 200.
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Host: tunnel.invalid:8302" "http://127.0.0.1:$gate/api/tags")"
  check "porte : autre Host sans secret refusé" eq "$code" 401
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Host: tunnel.invalid:8302" -H "Authorization: Bearer $token" -d '{"model":"m"}' "http://127.0.0.1:$gate/api/chat")"
  check "porte : autre Host avec secret transmis" eq "$code" 200
  # Only the two authorized chats reached Ollama, without the secret (stripped by the gate).
  check "porte : seuls les chats autorisés atteignent Ollama, sans le secret" eq "$(grep -v '^POST /api/chat auth=None$' "$TMP/upstream.log" | head -1)" ""
  check "porte : deux chats transmis" eq "$(grep -c '^POST /api/chat auth=None$' "$TMP/upstream.log")" 2
  check_fails "porte : secret absent de la sortie de Caddy" grep -qF "$token" "$TMP/gate.out"

  kill "$gate_pid" "$up_pid" "$wh_pid" 2>/dev/null
  wait "$gate_pid" "$up_pid" "$wh_pid" 2>/dev/null
  return 0
}
gate_test
