# shellcheck shell=bash disable=SC2016 # single-quoted code runs in the fakes
# Fakes shared by the deploy tests (sourced by *_test.sh, not a test itself).
# make_fakes <dir>: writes into <dir>
#   ssh    prints a multi-line banner on STDOUT, like the real account's ~/.bash_profile does for every
#          session (even `ssh host true`), then runs its last argument locally with bash (the "remote"
#          is the Mac, the tree lives in TMP). Its last banner line has no newline, so a value printed
#          by the command lands on the banner's line. FAKE_PRUNE_FAIL=1 fails a `release.sh prune`.
#          Each call is logged in $FAKE_LOG/ssh-calls.
#   sftp   `sftp -b - ... user@host`: runs the batch read on stdin locally (mkdir, put, chmod, rm; a
#          leading "-" tolerates a failure), stops at the first failing command like the real one.
#          FAKE_SFTP_FAIL=1 fails every put. Each command is logged in $FAKE_LOG/sftp-calls.
#   rsync  always fails like the real one behind the banner ("unexpected tag 25")
#   dd     FAKE_PROBE=fail makes it fail (quota full), otherwise creates the of= file
#   df     reports FAKE_AVAIL_MB free (default 500000)
#   du     reports FAKE_USED_MB used (default 2000) and logs each call in $FAKE_LOG/du-calls
make_fakes() {
  local b="$1"
  mkdir -p "$b"
  cat > "$b/ssh" <<'EOF'
#!/usr/bin/env bash
[ -n "${FAKE_LOG:-}" ] && printf '%s\n' "${*: -1}" >> "$FAKE_LOG/ssh-calls"
# Decoys: lines a naive parser would take for values (probe=, avail=, a build id, a release path).
cat <<'BANNER'
   _______    ______   ________         ______    ______
  /       \  /      \ /        |       /      \  /      \
  $$$$$$$  |/$$$$$$  |$$$$$$$$/       /$$$$$$  |/$$$$$$  |
  $$    $$/ $$    $$/    $$ |         $$    $$/ $$    $$/

probe=fail
avail=1
used=999999
b1
releases/not-the-release
__BIJE_NOT_A_MARKER__=x
`p` pour naviguer vers le dossier de prod
BANNER
printf '`logs` pour afficher les logs de l application '
cmd="${*: -1}"
case "$cmd" in *" prune "*) [ "${FAKE_PRUNE_FAIL:-0}" = 1 ] && exit 1 ;; esac
exec bash -c "$cmd"
EOF
  cat > "$b/sftp" <<'EOF'
#!/usr/bin/env python3
import os, shlex, shutil, sys
args = sys.argv[1:]
if "-b" not in args or args[args.index("-b") + 1] != "-":
    sys.exit("fake sftp: only `sftp -b - ...` is supported")
log = os.environ.get("FAKE_LOG")
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    if log:
        with open(os.path.join(log, "sftp-calls"), "a") as f:
            f.write(line + "\n")
    tolerant = line.startswith("-")
    words = shlex.split(line[1:] if tolerant else line)
    cmd, rest = words[0], words[1:]
    try:
        if cmd == "mkdir":
            os.mkdir(rest[0])
        elif cmd == "put":
            if os.environ.get("FAKE_SFTP_FAIL") == "1":
                raise OSError("fake failure")
            shutil.copyfile(rest[0], rest[1])
        elif cmd == "chmod":
            os.chmod(rest[1], int(rest[0], 8))
        elif cmd == "rm":
            os.remove(rest[0])
        else:
            raise OSError("unsupported command " + cmd)
    except OSError as e:
        print("sftp: %s: %s" % (line, e), file=sys.stderr)
        if not tolerant:
            sys.exit(1)
EOF
  cat > "$b/rsync" <<'EOF'
#!/usr/bin/env bash
echo "unexpected tag 25 [Receiver]" >&2
echo "rsync error: error in rsync protocol data stream (code 12)" >&2
exit 12
EOF
  cat > "$b/dd" <<'EOF'
#!/usr/bin/env bash
[ "${FAKE_PROBE:-ok}" = fail ] && { echo "dd: error writing: Disk quota exceeded" >&2; exit 1; }
for a in "$@"; do case "$a" in of=*) : > "${a#of=}" ;; esac; done
EOF
  cat > "$b/df" <<'EOF'
#!/usr/bin/env bash
echo "Filesystem 1048576-blocks Used Available Capacity Mounted on"
echo "/dev/fake 9999999 1 ${FAKE_AVAIL_MB:-500000} 1% /"
EOF
  cat > "$b/du" <<'EOF'
#!/usr/bin/env bash
[ -n "${FAKE_LOG:-}" ] && echo du >> "$FAKE_LOG/du-calls"
printf '%s\t%s\n' "${FAKE_USED_MB:-2000}" "${*: -1}"
EOF
  chmod +x "$b/ssh" "$b/sftp" "$b/rsync" "$b/dd" "$b/df" "$b/du"
}

# start_http <dir>: serves <dir> on a free loopback port; sets HTTP_PORT and HTTP_PID.
start_http() {
  HTTP_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 -m http.server "$HTTP_PORT" --bind 127.0.0.1 --directory "$1" >/dev/null 2>&1 &
  HTTP_PID=$!
  for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$HTTP_PORT/" && break; sleep 0.1; done
}
stop_http() { kill "$HTTP_PID" 2>/dev/null; wait "$HTTP_PID" 2>/dev/null; }

# start_api <dir> <token>: fake GitHub API and /health on a free loopback port; sets API_PORT and API_PID.
# GET /<path> serves the file <dir>/<path> (query string ignored, 404 when absent). Every path but
# /health needs "Authorization: Bearer <token>" (401 otherwise). With FAKE_LOG set, each request is
# logged in $FAKE_LOG/api-calls as "<path> <auth|noauth>".
start_api() {
  API_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
  python3 - "$1" "$2" "$API_PORT" "${FAKE_LOG:-}" >/dev/null 2>&1 <<'EOF' &
import http.server, os, sys
root, token, port, log = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?", 1)[0]
        authed = self.headers.get("Authorization") == "Bearer " + token
        if log:
            with open(os.path.join(log, "api-calls"), "a") as f:
                f.write("%s %s\n" % (path, "auth" if authed else "noauth"))
        if path != "/health" and not authed:
            self.send_response(401); self.end_headers(); return
        p = os.path.join(root, path.lstrip("/"))
        if not os.path.isfile(p):
            self.send_response(404); self.end_headers(); return
        with open(p, "rb") as f:
            data = f.read()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args):
        pass
http.server.ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
EOF
  API_PID=$!
  for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$API_PORT/health" && break; sleep 0.1; done
}
stop_api() { kill "$API_PID" 2>/dev/null; wait "$API_PID" 2>/dev/null; }
