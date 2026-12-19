#!/usr/bin/env bash
# D18 spike runner. Starts one factory-spike session on focusboard with a hard $10 cap.
# Run from anywhere after `ant apply` (from factory/managed-agents/) and after the vault credential exists.
#
#   bash factory/managed-agents/run-spike.sh <vault_id>
#   BUDGET_CENTS=100 bash factory/managed-agents/run-spike.sh <vault_id>   # the budget-pause check
#
# Identity: the factory GitHub App (cla1redonald-shipit-factory). Each run mints a fresh one-hour App token
# with mint-app-token.sh into TOKEN_FILE (default ~/.config/factory/focusboard-token, chmod 600, outside
# every repo), puts it into the vault's GitHub credential, and gives it to the session's repo resource.
# It is never printed. Set MINT=0 to use whatever token is already in TOKEN_FILE.
# Limit: an App token lasts one hour, so a session that runs longer loses GitHub access part way through.
set -euo pipefail

VAULT_ID="${1:?usage: run-spike.sh <vault_id>}"
CRED_ID="${CRED_ID:-vcrd_016BQJgSkrMtZKntS4Yix76C}"
BUDGET_CENTS="${BUDGET_CENTS:-1000}"
TOKEN_FILE="${TOKEN_FILE:-$HOME/.config/factory/focusboard-token}"
REPO_URL="${REPO_URL:-https://github.com/cla1redonald/focusboard}"
HERE="$(cd "$(dirname "$0")" && pwd)"
LOCK="$HERE/claude-lock.json"

[ -f "$LOCK" ] || { echo "No $LOCK: run ant apply from $HERE first." >&2; exit 1; }
if [ "${MINT:-1}" = 1 ]; then
  TOKEN_FILE="$TOKEN_FILE" bash "$HERE/mint-app-token.sh"
  # The GitHub MCP tools read the same token from the vault; update it on stdin so it never sits in argv.
  jq -n --rawfile tok "$TOKEN_FILE" '{auth: {type: "static_bearer", token: ($tok | rtrimstr("\n"))}}' \
    | ant beta:vaults:credentials update --vault-id "$VAULT_ID" --credential-id "$CRED_ID" --transform id -r >/dev/null
  echo "Vault credential $CRED_ID updated."
fi
[ -s "$TOKEN_FILE" ] || { echo "No token at $TOKEN_FILE." >&2; exit 1; }
perm="$(stat -f '%Lp' "$TOKEN_FILE" 2>/dev/null || stat -c '%a' "$TOKEN_FILE")"
[ "$perm" = "600" ] || { echo "$TOKEN_FILE must be chmod 600 (is $perm)." >&2; exit 1; }

AGENT_ID="$(jq -r '.resources["./agents/factory-spike/agent.md"].id' "$LOCK")"
ENV_ID="$(jq -r '.resources["./agents/factory-spike/environment.yaml"].id' "$LOCK")"
[ "${AGENT_ID#agent_}" != "$AGENT_ID" ] && [ "${ENV_ID#env_}" != "$ENV_ID" ] \
  || { echo "Agent or environment ID missing from $LOCK." >&2; exit 1; }

# The request body goes to ant on stdin, built by jq from the token file, so the token never appears in
# any process's arguments or in this shell's variables.
SID="$(jq -n \
  --rawfile tok "$TOKEN_FILE" \
  --arg agent "$AGENT_ID" --arg env "$ENV_ID" --arg vault "$VAULT_ID" \
  --arg url "$REPO_URL" --arg cents "$BUDGET_CENTS" --arg title "factory spike $(date +%Y-%m-%dT%H:%M)" \
  '{agent: $agent, environment_id: $env, vault_ids: [$vault], title: $title,
    budget: {type: "limit", max_list_cost: {amount: $cents, currency: "USD"}},
    resources: [{type: "github_repository", url: $url, authorization_token: ($tok | rtrimstr("\n")),
                 checkout: {type: "branch", name: "main"}}],
    initial_events: [{type: "user.message",
                      content: [{type: "text", text: "Run the steps in your instructions, in order."}]}]}' \
  | ant beta:sessions create --transform id -r)"

echo "Session: $SID (cap: $BUDGET_CENTS cents)"
echo "Watch:   ant beta:sessions connect $SID"
