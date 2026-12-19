#!/usr/bin/env bash
# D18 spike runner. Starts one factory-spike session on focusboard with a hard $10 cap.
# Run from anywhere after `ant apply` (from factory/managed-agents/) and after the vault credential exists.
#
#   bash factory/managed-agents/run-spike.sh <vault_id>
#   BUDGET_CENTS=100 bash factory/managed-agents/run-spike.sh <vault_id>   # the budget-pause check
#
# The repo token is read from TOKEN_FILE (default ~/.config/factory/focusboard-token, chmod 600, outside
# every repo) and goes only into the session's repo resource. It is never printed.
set -euo pipefail

VAULT_ID="${1:?usage: run-spike.sh <vault_id>}"
BUDGET_CENTS="${BUDGET_CENTS:-1000}"
TOKEN_FILE="${TOKEN_FILE:-$HOME/.config/factory/focusboard-token}"
REPO_URL="${REPO_URL:-https://github.com/cla1redonald/focusboard}"
HERE="$(cd "$(dirname "$0")" && pwd)"
LOCK="$HERE/claude-lock.json"

[ -f "$LOCK" ] || { echo "No $LOCK: run ant apply from $HERE first." >&2; exit 1; }
[ -s "$TOKEN_FILE" ] || { echo "No token at $TOKEN_FILE." >&2; exit 1; }
perm="$(stat -f '%Lp' "$TOKEN_FILE" 2>/dev/null || stat -c '%a' "$TOKEN_FILE")"
[ "$perm" = "600" ] || { echo "$TOKEN_FILE must be chmod 600 (is $perm)." >&2; exit 1; }

AGENT_ID="$(jq -r '.resources["./agents/factory-spike/agent.md"].id' "$LOCK")"
ENV_ID="$(jq -r '.resources["./agents/factory-spike/environment.yaml"].id' "$LOCK")"
[ "${AGENT_ID#agent_}" != "$AGENT_ID" ] && [ "${ENV_ID#env_}" != "$ENV_ID" ] \
  || { echo "Agent or environment ID missing from $LOCK." >&2; exit 1; }

TOKEN="$(cat "$TOKEN_FILE")"
SID="$(ant beta:sessions create \
  --agent "$AGENT_ID" \
  --environment-id "$ENV_ID" \
  --vault-id "$VAULT_ID" \
  --title "factory spike $(date +%Y-%m-%dT%H:%M)" \
  --budget "{type: limit, max_list_cost: {amount: \"$BUDGET_CENTS\", currency: USD}}" \
  --resource "{type: github_repository, url: \"$REPO_URL\", authorization_token: \"$TOKEN\", checkout: {type: branch, name: main}}" \
  --initial-event '{type: user.message, content: [{type: text, text: "Run the steps in your instructions, in order."}]}' \
  --transform id -r)"
unset TOKEN

echo "Session: $SID (cap: $BUDGET_CENTS cents)"
echo "Watch:   ant beta:sessions connect $SID"
