#!/bin/bash
# Checks the Markdown files: no em dashes (house style for everything people read
# here), and every relative link or image points at a file that exists.
set -euo pipefail
cd "$(dirname "$0")/.."
status=0
while IFS= read -r -d '' file; do
  if grep -n $'—' "$file"; then
    echo "::error file=$file::Em dash in $file. Use a spaced hyphen ( - ) instead."
    status=1
  fi
  dir=$(dirname "$file")
  # Targets of [text](target) and <img src="target">, minus web links and anchors.
  { grep -oE '\]\([^)]+\)' "$file" | sed -E 's/^\]\(([^) ]+).*/\1/' || true
    grep -oE '<img [^>]*src="[^"]+"' "$file" | sed -E 's/.*src="([^"]+)"/\1/' || true; } |
    while IFS= read -r target; do
      case "$target" in http://*|https://*|mailto:*|\#*) continue ;; esac
      path="${target%%#*}"
      if [[ ! -e "$dir/$path" ]]; then
        echo "::error file=$file::Broken link in $file: $target" >&2
        echo broken
      fi
    done | grep -q broken && status=1
done < <(git ls-files -z '*.md')
exit $status
