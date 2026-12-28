# shellcheck shell=bash # sourced by run.sh
# Every path a Dockerfile copies from the build context is let in by .dockerignore: the image is built only by
# Railway (or by hand), never by the CI, so a forgotten folder shows up only there (push-core/, December 2026).
ROOT="$(cd "$DEPLOY_DIR/.." && pwd)"

# allowed <path>: .dockerignore starts with « * », then lets paths in with « !path ».
dockerignore_allows() {
  local path="$1" line
  while IFS= read -r line; do
    case "$line" in
      "!$path" | "!$path/"* ) return 0 ;;
    esac
    # A parent folder let in whole: « !server » lets in server/src.
    case "$path" in
      "${line#!}"/*) [ "${line#!}" != "$line" ] && return 0 ;;
    esac
  done < "$ROOT/.dockerignore"
  return 1
}

for dockerfile in "$ROOT"/Dockerfile "$ROOT"/Dockerfile.*; do
  [ -f "$dockerfile" ] || continue
  # COPY <src>... <dest>, without --from (copied from another stage, not from the context).
  while read -r src; do
    check "$(basename "$dockerfile") : « $src » est dans le contexte (.dockerignore)" dockerignore_allows "$src"
  done < <(awk '$1 == "COPY" && $2 !~ /^--from/ { for (i = 2; i < NF; i++) if ($i !~ /^--/) print $i }' "$dockerfile")
done
