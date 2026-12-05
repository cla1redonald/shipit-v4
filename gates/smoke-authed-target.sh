#!/usr/bin/env bash
# smoke-authed-target.sh: decide whether the AUTHED smoke tier may run, and against what URL.
#
# Called by runtime-smoke-authed.yml BEFORE the step that holds SHIPIT_SMOKE_AUTH_TOKEN.
# The authed tier sends a real credential to the deployed app, so it must only ever target
# a deploy of code that is already on the default branch. A PR preview is PR-controlled
# code: sending it the token would hand the token to the PR author. This script is the
# check, and it takes nothing on trust from the triggering run:
#   1. the deployed sha must be an ancestor of the default branch (checked in a
#      default-branch checkout, not read from the event);
#   2. the URL comes from the GitHub deployments API for that sha, not from an artifact
#      or an output of the (untrusted) triggering run;
#   3. the `smoke-authed` environment must restrict deployment branches. If it allows every
#      branch, any workflow on any PR branch could name the environment and read the token,
#      so we refuse to use it and fail loudly.
#
# Env in:  SMOKE_SHA (deployed commit), SMOKE_DEFAULT_BRANCH, GITHUB_REPOSITORY,
#          SMOKE_ENVIRONMENT (default smoke-authed), GH_TOKEN (for gh)
# Out:     $GITHUB_OUTPUT  run=1|0, url=<deploy url>, reason=<why not>
# Exit:    0 = decided (run or not run); 1 = unsafe setup (environment not restricted)
set -uo pipefail

SHA="${SMOKE_SHA:-}"; BRANCH="${SMOKE_DEFAULT_BRANCH:-main}"
REPO="${GITHUB_REPOSITORY:-}"; ENVN="${SMOKE_ENVIRONMENT:-smoke-authed}"

out() { [ -n "${GITHUB_OUTPUT:-}" ] && printf '%s\n' "$1" >> "$GITHUB_OUTPUT"; return 0; }
summary() { [ -n "${GITHUB_STEP_SUMMARY:-}" ] && printf '%s\n' "$1" >> "$GITHUB_STEP_SUMMARY"; return 0; }
no_run() { # no_run <reason>
  echo "::warning::runtime-smoke[authed] NOT RUN (not a pass): $1"
  summary "### Runtime smoke (authed): NOT RUN (this is not a pass)"; summary ""; summary "$1"
  out "run=0"; out "reason=$1"; exit 0
}

printf '%s' "$SHA" | grep -Eq '^[0-9a-f]{7,40}$' || no_run "no usable deployed sha from the triggering run"
[ -n "$REPO" ] || no_run "GITHUB_REPOSITORY is not set"

# 1. Only code that is already on the default branch.
if ! git merge-base --is-ancestor "$SHA" "origin/$BRANCH" 2>/dev/null; then
  no_run "deployed commit ${SHA:0:8} is not on $BRANCH (a preview deploy). The authed tier never sends the token to code that has not been merged."
fi

# 3. The environment must not be open to every branch.
if env_json="$(gh api "repos/$REPO/environments/$ENVN" 2>/dev/null)"; then
  policy="$(printf '%s' "$env_json" | jq -c '.deployment_branch_policy' 2>/dev/null)"
  if [ -z "$policy" ] || [ "$policy" = "null" ]; then
    echo "::error::runtime-smoke[authed]: the '$ENVN' environment allows deployments from EVERY branch, so a workflow on any PR branch can read its secrets. Restrict it: Settings > Environments > $ENVN > Deployment branches and tags > Selected branches > add '$BRANCH'. Refusing to use the token until then."
    summary "### Runtime smoke (authed): UNSAFE SETUP"; summary ""
    summary "The \`$ENVN\` environment is not restricted to \`$BRANCH\`. Restrict its deployment branches, then re-run."
    out "run=0"; out "reason=environment not restricted"; exit 1
  fi
  echo "runtime-smoke[authed]: environment '$ENVN' restricts deployment branches ✓"
else
  echo "::warning::runtime-smoke[authed]: could not read the '$ENVN' environment settings, so its branch restriction is UNVERIFIED. Check it by hand: it must allow only '$BRANCH'."
fi

# 2. The URL, from the deployments API for that sha (newest deployment first).
url=""
ids="$(gh api "repos/$REPO/deployments?sha=$SHA&per_page=30" --jq '.[] | select(.environment != "'"$ENVN"'") | .id' 2>/dev/null)" \
  || no_run "could not list deployments for ${SHA:0:8} (the job needs 'deployments: read')"
for id in $ids; do
  u="$(gh api "repos/$REPO/deployments/$id/statuses?per_page=20" \
        --jq '[.[] | select(.state == "success" and ((.environment_url // "") != ""))][0].environment_url // empty' 2>/dev/null)" || u=""
  if [ -n "$u" ]; then url="$u"; break; fi
done
[ -n "$url" ] || no_run "no successful deployment with a URL found for ${SHA:0:8}"
printf '%s' "$url" | grep -Eq '^https://[A-Za-z0-9._~:/?#@!$&()*+,;=%-]+$' || no_run "deployment URL is not a plain https URL"

echo "runtime-smoke[authed]: target ${url} (commit ${SHA:0:8}, on $BRANCH) ✓"
out "run=1"; out "url=$url"
