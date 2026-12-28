#!/bin/bash
# Checks the App Store screenshots of a folder (macOS: sips), as .github/workflows/ios-screenshots.yml runs it:
#   check-appstore-shots.sh <folder> <title> <target WxH> <accepted WxH>...
# Each PNG loses its alpha channel if it has one (through JPEG at full quality, then back to PNG). A size that is not
# accepted is cropped to the target's proportions around the centre (3 % at most per side) and scaled to the target.
# The sizes go to $GITHUB_STEP_SUMMARY. Fails if there is no PNG or one cannot be brought to an accepted size.
set -euo pipefail

dir=$1 title=$2 target=$3
shift 3
accepted=("$@")
tw=${target%x*} th=${target#*x}
summary=${GITHUB_STEP_SUMMARY:-/dev/stdout}

shopt -s nullglob
files=("$dir"/*.png)
if [ ${#files[@]} -eq 0 ]; then
  echo "::error::$title : aucune capture dans $dir"
  exit 1
fi

size() { # prints « W H ALPHA »
  sips -g pixelWidth -g pixelHeight -g hasAlpha "$1" |
    awk '/pixelWidth/ {w=$2} /pixelHeight/ {h=$2} /hasAlpha/ {a=$2} END {print w, h, a}'
}
is_accepted() {
  local s
  for s in "${accepted[@]}"; do [ "$s" = "$1" ] && return 0; done
  return 1
}

{
  echo "### $title"
  echo
  echo "| Capture | Taille | Remarque |"
  echo "|---|---|---|"
} >> "$summary"

failed=0
for f in "${files[@]}"; do
  read -r w h alpha < <(size "$f")
  note=""
  if [ "$alpha" = "yes" ]; then
    sips -s format jpeg -s formatOptions 100 "$f" --out "$f.jpg" > /dev/null
    sips -s format png "$f.jpg" --out "$f" > /dev/null
    rm -f "$f.jpg"
    note="canal alpha retiré"
  fi
  if ! is_accepted "${w}x${h}"; then
    # Crop to the target's proportions (integer arithmetic), then scale.
    if [ $((w * th)) -gt $((h * tw)) ]; then
      cw=$((h * tw / th)) ch=$h
    else
      cw=$w ch=$((w * th / tw))
    fi
    if [ $(((w - cw) * 100)) -gt $((w * 6)) ] || [ $(((h - ch) * 100)) -gt $((h * 6)) ]; then
      echo "::error::$(basename "$f") : ${w}×${h}, trop loin de ${tw}×${th}"
      echo "| $(basename "$f") | ${w} × ${h} | **refusée** (proportions trop différentes) |" >> "$summary"
      failed=1
      continue
    fi
    if [ "$cw" -ne "$w" ] || [ "$ch" -ne "$h" ]; then
      sips --cropToHeightWidth "$ch" "$cw" "$f" > /dev/null
    fi
    sips -z "$th" "$tw" "$f" > /dev/null
    note="${note:+$note, }ramenée de ${w}×${h}"
  fi
  read -r w h alpha < <(size "$f")
  if ! is_accepted "${w}x${h}" || [ "$alpha" = "yes" ]; then
    echo "::error::$(basename "$f") : ${w}×${h}, alpha ${alpha}"
    echo "| $(basename "$f") | ${w} × ${h} | **refusée** (alpha : ${alpha}) |" >> "$summary"
    failed=1
    continue
  fi
  echo "| $(basename "$f") | ${w} × ${h} | ${note:-ok} |" >> "$summary"
  echo "$(basename "$f"): ${w}x${h} ${note}"
done
echo >> "$summary"
exit $failed
