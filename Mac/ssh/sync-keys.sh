#!/usr/bin/env bash
# Exports the public keys held by the SSH agent (Bitwarden) to ~/.ssh/bitwarden/,
# one <item name>.pub file per key. The directory is fully managed by this script:
# .pub files that no longer match a key in the agent are removed.
#
# Usage: sync-keys.sh [--check]
#   --check  write nothing; exit 0 only if the files match the agent and every
#            "identity" in secrets.json refers to an existing key
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SECRETS_FILE="$REPO_ROOT/secrets.json"
KEYS_DIR="$HOME/.ssh/bitwarden"

CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1

fail() {
  echo "  ✗ $1" >&2
  exit 1
}

# Nothing is touched unless the agent answers with at least one key.
keys="$(ssh-add -L 2>/dev/null)" ||
  fail "no keys from the SSH agent — unlock Bitwarden and check SSH_AUTH_SOCK"

tmp="$(mktemp -d)" || fail "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT

while read -r type blob name; do
  # these characters would break the file name or the IdentityFile directive
  case "$name" in
    ""|*/*|*%*|*\"*)
      echo "  ⚠ unsupported key name, skipped: '$name' (no /, % or \" allowed)" >&2
      continue
      ;;
  esac
  if [ -e "$tmp/$name.pub" ]; then
    echo "  ⚠ duplicate key name '$name': only the first one is used" >&2
    continue
  fi
  printf '%s %s %s\n' "$type" "$blob" "$name" > "$tmp/$name.pub"
done <<< "$keys"

unknown=0
if [ -f "$SECRETS_FILE" ]; then
  identities="$(jq -r '.ssh_hosts // [] | .[] | select(.identity // "" | . != "") | "\(.alias)\t\(.identity)"' "$SECRETS_FILE")" ||
    fail "cannot read $SECRETS_FILE"
  while IFS=$'\t' read -r alias identity; do
    [ -z "$alias" ] && continue
    if [ ! -f "$tmp/$identity.pub" ]; then
      echo "  ⚠ host '$alias': no key named '$identity' in the agent" >&2
      unknown=1
    fi
  done <<< "$identities"
fi

if [ "$CHECK" -eq 1 ]; then
  [ "$unknown" -eq 0 ] && diff -r "$tmp" "$KEYS_DIR" &>/dev/null
  exit
fi

mkdir -p "$KEYS_DIR" && chmod 700 "$KEYS_DIR" || fail "cannot create $KEYS_DIR"

for file in "$KEYS_DIR"/*.pub; do
  [ -e "$file" ] || continue
  [ -e "$tmp/$(basename "$file")" ] || rm -f "$file"
done

count=0
for file in "$tmp"/*.pub; do
  [ -e "$file" ] || continue
  cp "$file" "$KEYS_DIR/" || fail "cannot write to $KEYS_DIR"
  count=$((count + 1))
done

echo "  $count public keys in $KEYS_DIR:"
for file in "$KEYS_DIR"/*.pub; do
  [ -e "$file" ] && echo "    - $(basename "$file" .pub)"
done

exit "$unknown"
