#!/bin/zsh
# Runs one of the scripts here with the database address, which is kept in a private temporary file only while it runs.
# Usage: zsh scripts/with-db.sh schema|report [days]
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "${1:-}" == (schema|report) ]] || { echo "Usage: with-db.sh schema|report [days]"; exit 2; }
umask 077
folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
vercel env pull "$folder/env" --environment development --yes >/dev/null 2>&1 || { echo "Could not read the project settings. Run: vercel login"; exit 1; }
node --env-file="$folder/env" "scripts/$1.js" "${@:2}"
