#!/usr/bin/env bash
# Mints a short-lived GitHub token for the factory's GitHub App and writes it to TOKEN_FILE (chmod 600).
#
#   bash factory/managed-agents/mint-app-token.sh            # token for focusboard, valid 1 hour
#   REPOS=focusboard,other bash factory/managed-agents/mint-app-token.sh
#
# Why an App and not a machine account: GitHub suspended a brand-new machine account within the hour
# of its first API use (D18, 2026-12-19). An App is GitHub's supported identity for automation, its PRs
# are authored by <slug>[bot], and it cannot approve its own PRs, so Claire's CODEOWNERS approval stays
# the only way into main.
#
# Inputs, all outside every repo and chmod 600:
#   APP_JSON  ~/.config/factory/factory-app.json  (id, slug; written when the App was created)
#   APP_PEM   ~/.config/factory/factory-app.pem   (the App's private key)
# The private key and the token are never printed; the token goes only into TOKEN_FILE.
# Installation tokens expire after one hour, so mint one right before each run.
set -euo pipefail

CFG="$HOME/.config/factory"
APP_JSON="${APP_JSON:-$CFG/factory-app.json}"
APP_PEM="${APP_PEM:-$CFG/factory-app.pem}"
TOKEN_FILE="${TOKEN_FILE:-$CFG/focusboard-token}"
OWNER="${OWNER:-cla1redonald}"
REPOS="${REPOS:-focusboard}"

for f in "$APP_JSON" "$APP_PEM"; do
  [ -s "$f" ] || { echo "Missing $f." >&2; exit 1; }
  perm="$(stat -f '%Lp' "$f" 2>/dev/null || stat -c '%a' "$f")"
  [ "$perm" = "600" ] || { echo "$f must be chmod 600 (is $perm)." >&2; exit 1; }
done

APP_ID="$(jq -r '.id' "$APP_JSON")"
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now="$(date +%s)"
header="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url)"
payload="$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' "$((now - 60))" "$((now + 120))" "$APP_ID" | b64url)"
sig="$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$APP_PEM" | b64url)"
JWT="$header.$payload.$sig"

# The JWT reaches curl through a file descriptor, never argv, so `ps` cannot show it.
api() { curl -sS -H @<(printf 'Authorization: Bearer %s\n' "$JWT") -H "Accept: application/vnd.github+json" "$@"; }

INST_ID="$(api https://api.github.com/app/installations | jq -r --arg o "$OWNER" '.[] | select(.account.login == $o) | .id')"
[ -n "$INST_ID" ] || { echo "The App is not installed on $OWNER." >&2; exit 1; }

# Ask for only what the factory needs, on only the named repos, even if the installation grants more.
body="$(jq -n --arg r "$REPOS" '{repositories: ($r | split(",")),
  permissions: {contents: "write", pull_requests: "write", metadata: "read"}}')"
umask 077
tmp="$(mktemp "$CFG/mint.XXXX")"
trap 'rm -f "$tmp"' EXIT
code="$(api -o "$tmp" -w '%{http_code}' -X POST -d "$body" \
  "https://api.github.com/app/installations/$INST_ID/access_tokens")"
[ "$code" = 201 ] || { echo "GitHub refused the token request ($code): $(jq -r '.message' "$tmp")" >&2; exit 1; }

jq -r '.token' "$tmp" > "$TOKEN_FILE"
chmod 600 "$TOKEN_FILE"
echo "Minted a token for $(jq -r '[.repositories[].full_name] | join(", ")' "$tmp"), expires $(jq -r '.expires_at' "$tmp")."
