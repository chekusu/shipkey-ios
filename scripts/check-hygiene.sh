#!/usr/bin/env bash
# Fails when a tracked file holds something that belongs to a deployment, not to the app:
# a host name outside the allowlist, an account-shaped identifier, a key or a token.
# See CONTRIBUTING.md. Run from the repository root.
set -euo pipefail

# Hosts that may appear: example domains, the project's public pages, and public documentation.
ALLOWED_HOSTS='(^|\.)(example\.(com|org|net)|shipkey\.dev|github\.com|githubusercontent\.com|apple\.com|w3\.org|1password\.com|1password\.dev|bitwarden\.com|cloudflare\.com|swift\.org|localhost)$'

fail=0
report() { echo "hygiene: $1"; fail=1; }

files=$(git ls-files | grep -v -E '^(scripts/check-hygiene\.sh)$' || true)
[ -n "$files" ] || exit 0

# 1. Host names in URLs and in associated-domain entries.
while IFS= read -r hit; do
  [ -n "$hit" ] || continue
  file=${hit%%:*}; rest=${hit#*:}; line=${rest%%:*}; match=${rest#*:}
  host=$(printf '%s' "$match" | sed -E 's#^(https?://|wss?://|webcredentials:|applinks:)##; s#[/:?\#].*$##' | tr 'A-Z' 'a-z')
  printf '%s' "$host" | grep -q -E "$ALLOWED_HOSTS" || report "$file:$line: host \"$host\" is not on the allowlist"
done < <(printf '%s\n' "$files" | xargs -r grep -n -o -I -E '(https?://|wss?://|webcredentials:|applinks:)[A-Za-z0-9.-]+\.[A-Za-z]{2,}[^ "<>)]*' 2>/dev/null || true)

check() { # pattern, what, [lines to let through]
  local out
  out=$(printf '%s\n' "$files" | xargs -r grep -n -I -E -e "$1" 2>/dev/null | grep -v -E -e "${3:-^$}" || true)
  [ -z "$out" ] || { printf '%s\n' "$out" | sed -E 's/^([^:]+:[0-9]+):.*/\1/' | while read -r at; do echo "hygiene: $at: $2"; done; fail=1; }
}

# 2. Identifiers shaped like an account, zone, Worker or database id.
check '(^|[^0-9a-fA-F])[0-9a-f]{32}([^0-9a-fA-F]|$)' 'a 32-character hex identifier'
check '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' 'a UUID (use 00000000-0000-0000-0000-000000000000 in examples)' '00000000-0000-0000-0000-000000000000'
# 3. Keys and tokens.
check 'BEGIN [A-Z ]*PRIVATE KEY' 'a private key'
check '(ops_[A-Za-z0-9_-]{20,}|sk1\.[A-Za-z0-9_-]{20,}|cek_[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9_-]{20,})' 'something shaped like a token'
# 4. Email addresses and IPv4 addresses that are not examples.
check '[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}' 'an email address' '@example\.(com|org|net)|actions/[a-z-]+@v[0-9]'
check '(^|[^0-9.])((25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])([^0-9.]|$)' 'an IPv4 address'
# 5. A real Apple team in a project file (the example value is ABCDE12345).
check 'DEVELOPMENT_TEAM *= *"?[A-Z0-9]{10}"?' 'an Apple team id' 'ABCDE12345'

[ "$fail" = 0 ] && echo "hygiene: clean" || exit 1
