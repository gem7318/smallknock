#!/bin/bash
# Works out the next release from what merged since the last one. Prints its version, or nothing when no merged
# change reaches the app, and writes the release's "What's new" list to the notes file.
#
#   bin/next-version.sh <released version> <notes file>
#
# The titles of the merged pull requests decide: `feat` raises the middle number and `fix` the last one. Types that
# change nothing for the people using the app (docs, chore, ci, test, build, refactor, style) release nothing. A
# breaking change (`!` or BREAKING CHANGE) raises the first, or the middle one while the version is still 0.x.
# A version raised by hand in Resources/Info.plist wins. Needs the full git history and tags.
set -euo pipefail
[[ $# -eq 2 ]] || { echo "usage: bin/next-version.sh <released version> <notes file>" >&2; exit 2; }
cd "$(dirname "$0")/.."
released=$1
notes=$2
# What ends up in the app people install. A merge that touches none of these releases nothing.
app=(Package.swift Package.resolved Sources Resources bin/build-app.sh bin/make-dmg.sh)

level=""
: > "$notes"
while read -r commit; do
    subject=$(git log -1 --format=%s "$commit")
    body=$(git log -1 --format=%b "$commit")
    type="" breaking=""
    if [[ "$subject" =~ ^([a-z]+)(\([^\)]*\))?(!?):\ *(.+)$ ]]; then
        type=${BASH_REMATCH[1]} breaking=${BASH_REMATCH[3]} subject=${BASH_REMATCH[4]}
    fi
    grep -qE '^BREAKING[ -]CHANGE' <<< "$body" && breaking="!"
    if [[ -z "$breaking" && "$type" =~ ^(docs|chore|ci|test|build|refactor|style)$ ]]; then continue; fi
    if [[ -n "$breaking" ]]; then level=breaking
    elif [[ "$type" == feat && "$level" != breaking ]]; then level=feat
    else level=${level:-patch}
    fi
    echo "- $(tr '[:lower:]' '[:upper:]' <<< "${subject:0:1}")${subject:1}" >> "$notes"
done < <(git log --reverse --format=%H "v$released..HEAD" -- "${app[@]}")

current=$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\(.*\)<\/string>.*/\1/p' Resources/Info.plist)
[[ "$current" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "No version in Resources/Info.plist" >&2; exit 1; }
if [[ "$current" != "$released" && "$(printf '%s\n' "$released" "$current" | sort -V | tail -1)" == "$current" ]]; then
    [[ -s "$notes" ]] || echo "- Maintenance release." > "$notes"
    echo "$current"
    exit 0
fi

IFS=. read -r major minor patch <<< "$released"
[[ "$level" == breaking && "$major" == 0 ]] && level=feat
case "$level" in
    breaking) echo "$((major + 1)).0.0" ;;
    feat) echo "$major.$((minor + 1)).0" ;;
    patch) echo "$major.$minor.$((patch + 1))" ;;
esac
