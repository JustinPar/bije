# The Bije server and its web app, in one image: what Railway (or any container host) runs.
# Build from the repository root: docker build -t bije .
# Configuration: deploy/railway.md. Data that must outlive a deployment (media, secrets) goes in /data, a volume.

# --- The server (Rust) ---
FROM rust:1.98.1-slim-bookworm AS server
WORKDIR /src
# The binary embeds the migrations, contract/fixtures (the examples of /openapi.json), the release notes, the legal
# pages (server/legal/) and the logo they show.
COPY server server
# The APNs and FCM sending, shared with the push relay (Dockerfile.relay).
COPY push-core push-core
COPY contract contract
COPY docs/notes-de-version.md docs/notes-de-version.md
COPY docs/brand/bije-logo.svg docs/brand/bije-logo.svg
# Railway passes the commit as a build argument: it becomes the version shown by /health.
ARG RAILWAY_GIT_COMMIT_SHA=""
RUN cd server \
 && if [ -n "$RAILWAY_GIT_COMMIT_SHA" ]; then export BIJE_BUILD_ID="$(printf %s "$RAILWAY_GIT_COMMIT_SHA" | cut -c1-12)"; fi \
 && cargo build --release --locked --bin server \
 && cp target/release/server /server

# --- The web app (Svelte), served by the server ---
FROM node:24-bookworm-slim AS web
WORKDIR /src
# The web client is typed from the API description: web/ reads ../contract/openapi.json.
COPY contract contract
COPY web web
RUN cd web && npm ci --no-audit --no-fund && npm run build

# --- The AI process (Vercel AI SDK), run by the server: one file, its dependencies inside ---
FROM node:24-bookworm-slim AS ai
WORKDIR /src
COPY ai ai
RUN cd ai && npm ci --no-audit --no-fund && npm run build

# --- What runs ---
FROM debian:bookworm-slim
# Tailscale, from its signed Debian repository: optional, started only when TS_AUTHKEY is set (docker-entrypoint.sh).
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates tzdata curl libstdc++6 libatomic1 \
 && curl -fsSL https://pkgs.tailscale.com/stable/debian/bookworm.noarmor.gpg -o /usr/share/keyrings/tailscale-archive-keyring.gpg \
 && curl -fsSL https://pkgs.tailscale.com/stable/debian/bookworm.tailscale-keyring.list -o /etc/apt/sources.list.d/tailscale.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends tailscale \
 && apt-get purge -y curl && apt-get autoremove -y \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /data
WORKDIR /app
COPY --from=server /server /app/server
# `web/` next to the binary: the server finds and serves it (WEB_DIR default).
COPY --from=web /src/web/dist /app/web
# `ai/` next to the binary too (AI_DIR default), and the Node.js that runs it: the binary alone, without npm. Same Debian
# as this image; `--version` fails the build here if a library is missing.
COPY --from=ai /src/ai/dist /app/ai
COPY --from=ai /usr/local/bin/node /usr/local/bin/node
RUN node --version
COPY deploy/docker-entrypoint.sh /app/docker-entrypoint.sh
ENV MEDIA_DIR=/data/media \
    WEB_PUSH_KEY_PATH=/data/secrets/web-push-vapid.pem \
    AI_SETTINGS_KEY_PATH=/data/secrets/ai-settings.key \
    DISK_ALERT_DIR=/data \
    AI_PROVIDER=none \
    RUST_LOG=info
# Runs as root: Railway mounts its volumes owned by root, and a non-root user could not write to /data.
# PORT comes from the host (Railway); 8080 when run by hand.
ENV PORT=8080
EXPOSE 8080
ENTRYPOINT ["/app/docker-entrypoint.sh"]
