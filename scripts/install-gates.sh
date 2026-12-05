#!/usr/bin/env bash
# install-gates.sh — wire ShipIt V4's per-repo gates into a target repo. IDEMPOTENT.
#
# Usage: scripts/install-gates.sh <repo> [--update] [--dry-run] [--protect]
#   <repo>      target git repo
#   --update    refresh ONLY the .shipit-gates/ scripts to this plugin version (the propagation
#               path for a gate fix); leaves CI workflows, pre-push, settings.json, smoke.conf
#   --dry-run   print the actions, change nothing
#   --protect   also enable branch protection on main via gh (needs repo admin): a PR plus
#               the required checks `review`, `docs-sync`, `Test, Typecheck & Build`, admins
#               included. Verified by reading it back; exits 1 if it could not be set.
#
# Installs (copy + version stamp — stable if the plugin moves; drift is detectable):
#   <repo>/.shipit-gates/         gate scripts (*.sh, incl. check-docs-coverage.sh — the
#                                 content-coverage docs gate) + ui-smoke.mjs + .version + smoke.conf
#   <repo>/.github/workflows/     ci.yml + docs-check.yml + independent-review.yml + runtime-smoke.yml
#                                 + runtime-smoke-authed.yml + security-review.yml (paths rewritten gates/ → .shipit-gates/)
#   <repo>/.git/hooks/pre-push    → runs .shipit-gates/pre-push-checks.sh
#   <repo>/.claude/settings.json  PreToolUse commit reminders — docs-sync + specialist-nudge
#                                 (@architect/@designer summon) (jq-merged, idempotent)
#
# AUTHED SMOKE TIER needs one manual step the installer cannot do: create a GitHub
# Environment `smoke-authed` restricted to the default branch and put the token there as the
# environment secret SHIPIT_SMOKE_AUTH_TOKEN (never a repository secret). The installer
# prints the steps. See gates/ci-templates/runtime-smoke-authed.yml.
#
# After install, edit <repo>/.shipit-gates/smoke.conf with the repo's critical routes so the
# runtime-smoke workflow (fires on deployment_status) checks the live deploy, not just CI.
#
# The global guards (no-push-to-main, secrets, sensitive-paths) need NO install — they
# fire from the plugin's hooks.json in every session. This installer is only the
# repo-specific backstops.

set -uo pipefail

PLUGIN_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO=""; DRY=0; PROTECT=0; UPDATE=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --protect) PROTECT=1 ;;
    # --update: refresh ONLY the .shipit-gates/ scripts (+ ui-smoke.mjs + .version) to this
    # plugin version — leaving CI workflows, the pre-push hook, .claude/settings.json, and
    # smoke.conf untouched. The propagation path for a gate fix: installed repos carry COPIES
    # (frozen at install), so a plugin-side fix never reaches them without this. Idempotent.
    --update) UPDATE=1 ;;
    -*) echo "install-gates: unknown flag '$a'" >&2; exit 1 ;;
    *)  REPO="$a" ;;
  esac
done
[ -n "$REPO" ] || { echo "usage: install-gates.sh <repo> [--update] [--dry-run] [--protect]" >&2; exit 1; }
REPO="$(cd "$REPO" 2>/dev/null && pwd)" || { echo "install-gates: no such dir '$REPO'" >&2; exit 1; }
# Accept a normal clone (.git dir) OR a git WORKTREE (.git is a file). Worktrees are the
# recommended pattern for concurrent sessions (MANDATORY #6), and `--update` is exactly the
# kind of thing you run from one — so `[ -d .git ]` was too strict.
git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "install-gates: '$REPO' is not a git repo or worktree" >&2; exit 1; }

VERSION="$(jq -r '.version // "0.0.0"' "$PLUGIN_ROOT/.claude-plugin/plugin.json" 2>/dev/null || echo 0.0.0)"
note() { echo "  $*"; }
act()  { if [ "$DRY" = 1 ]; then echo "  [dry-run] $1"; return 0; fi; return 1; }   # act "desc" && return-from-dry

echo "$([ "$UPDATE" = 1 ] && echo 'Updating' || echo 'Installing') ShipIt V4 gates v$VERSION → $REPO$([ "$DRY" = 1 ] && echo '  (dry-run)')"

# 1. gate scripts → .shipit-gates/  (+ ui-smoke.mjs for the UI tier, + a default smoke.conf)
if ! act "copy gates/*.{sh,mjs} → .shipit-gates/ (+ default smoke.conf)"; then
  mkdir -p "$REPO/.shipit-gates"
  if [ "$UPDATE" = 1 ]; then
    # refresh ONLY the gate files the repo ALREADY has — never impose new ones, so a targeted
    # install (a subset of gates) keeps its shape instead of growing the full set.
    for f in "$REPO"/.shipit-gates/*.sh "$REPO"/.shipit-gates/*.mjs; do
      [ -e "$f" ] || continue
      src="$PLUGIN_ROOT/gates/$(basename "$f")"
      [ -f "$src" ] && cp "$src" "$f"
    done
  else
    cp "$PLUGIN_ROOT"/gates/*.sh "$REPO/.shipit-gates/"
    cp "$PLUGIN_ROOT"/gates/*.mjs "$REPO/.shipit-gates/" 2>/dev/null || true   # ui-smoke.mjs (Playwright UI tier)
  fi
  chmod +x "$REPO/.shipit-gates/"*.sh 2>/dev/null || true
  printf 'shipit-v4 gates v%s\n' "$VERSION" > "$REPO/.shipit-gates/.version"
  if [ ! -f "$REPO/.shipit-gates/smoke.conf" ]; then
    cat > "$REPO/.shipit-gates/smoke.conf" <<'CONF'
# ShipIt runtime smoke-test config — read by the runtime-smoke CI workflow + /ship.
# After each deploy the gate hits your DEPLOYED artifact. Set your CRITICAL routes —
# a SPA root often 200s while /api/* 504s (the exact FocusBoard failure a root check misses).
SHIPIT_SMOKE_PATHS=/                 # comma-separated paths to curl (fail on 5xx/timeout)
SHIPIT_SMOKE_UI=0                    # 1 → also load the page in Playwright and assert it renders
SHIPIT_SMOKE_SELECTOR=body           # selector that must be present for the UI check
SHIPIT_SMOKE_E2E_CMD=                # optional full E2E suite, e.g. "npx playwright test"
# Authed tier (optional, production only; needs the smoke-authed GitHub Environment, see
# .github/workflows/runtime-smoke-authed.yml):
#   SHIPIT_SMOKE_AUTH_ORIGIN   the production origin, e.g. https://app.example.com
#   SHIPIT_SMOKE_AUTH_PATHS    paths curled with the Bearer token, e.g. /api/inbox=200
CONF
    note ".shipit-gates/smoke.conf written (defaults — edit your critical routes)"
  else
    note ".shipit-gates/smoke.conf present (kept)"
  fi
  note ".shipit-gates/ ✓ (gates + ui-smoke.mjs)"
fi

# --update stops here: scripts refreshed, everything else (CI workflows, pre-push hook,
# .claude/settings.json, smoke.conf, branch protection) left exactly as the repo has it.
# NOTE: --update only refreshes gate SCRIPTS the repo already has — it does NOT add a
# brand-new gate's CI job. A new gate (e.g. check-docs-coverage.sh + its docs-check.yml
# job) reaches an EXISTING repo only by re-running a FULL install (which overwrites
# .github/workflows/docs-check.yml) or by hand-adding the job. Fresh installs get it
# automatically (cp gates/*.sh + ci-templates/*.yml below).
if [ "$UPDATE" = 1 ]; then
  echo "Done (update). Refreshed .shipit-gates/ scripts to v$VERSION — CI / settings / smoke.conf untouched. Review + commit in $REPO."
  echo "  (A NEW gate's CI job is not added by --update; re-run a full install or add the job by hand.)"
  exit 0
fi

# 2. CI workflows (rewrite gates/ path → .shipit-gates/)
if ! act "install .github/workflows/{ci,docs-check}.yml"; then
  mkdir -p "$REPO/.github/workflows"
  for t in "$PLUGIN_ROOT"/gates/ci-templates/*.yml; do
    sed 's#gates/#.shipit-gates/#g' "$t" > "$REPO/.github/workflows/$(basename "$t")"
  done
  note ".github/workflows/ (ci, docs-check, independent-review, runtime-smoke, runtime-smoke-authed, security-review) ✓"
  # A full install OVERWRITES the workflows. If the old runtime-smoke.yml carried a token
  # line, it is gone now, on purpose: that job can be rewritten by a PR.
  SMOKE_ENV_NOTE=1
fi

# 3. pre-push git hook (back up a pre-existing non-ShipIt hook). Resolve the hooks dir via
#    git so it's correct for a worktree too (its .git is a file; hooks live in the COMMON dir).
GITDIR="$(git -C "$REPO" rev-parse --git-common-dir 2>/dev/null || echo "$REPO/.git")"
case "$GITDIR" in /*) ;; *) GITDIR="$REPO/$GITDIR" ;; esac
HOOK="$GITDIR/hooks/pre-push"
if ! act "install .git/hooks/pre-push"; then
  if [ -f "$HOOK" ] && ! grep -q 'shipit-gates' "$HOOK" 2>/dev/null; then
    cp "$HOOK" "$HOOK.pre-shipit.bak"
    note "backed up existing pre-push → pre-push.pre-shipit.bak"
  fi
  cat > "$HOOK" <<'HK'
#!/usr/bin/env bash
# ShipIt V4 pre-push gate (test/typecheck/build + conflict markers)
exec bash "$(git rev-parse --show-toplevel)/.shipit-gates/pre-push-checks.sh"
HK
  chmod +x "$HOOK"
  note ".git/hooks/pre-push ✓"
fi

# 4. docs-sync commit reminder → .claude/settings.json (idempotent jq merge)
SET="$REPO/.claude/settings.json"
if ! act "merge docs-sync reminder → .claude/settings.json"; then
  mkdir -p "$REPO/.claude"
  [ -f "$SET" ] || echo '{}' > "$SET"
  if grep -q 'docs-sync-reminder' "$SET" 2>/dev/null; then
    note ".claude/settings.json reminder already present ✓ (idempotent)"
  else
    cmd='bash "$(git rev-parse --show-toplevel)/.shipit-gates/docs-sync-reminder.sh"'
    tmp="$(mktemp)"
    if jq --arg cmd "$cmd" '
          .hooks //= {} |
          .hooks.PreToolUse //= [] |
          .hooks.PreToolUse += [ { "matcher":"Bash", "hooks":[ { "type":"command", "command":$cmd, "timeout":5 } ] } ]
        ' "$SET" > "$tmp" 2>/dev/null; then
      mv "$tmp" "$SET"; note ".claude/settings.json reminder added ✓"
    else
      rm -f "$tmp"; echo "  ! could not merge $SET (invalid JSON?) — add the reminder by hand" >&2
    fi
  fi
fi

# 4b. specialist-nudge commit reminder → .claude/settings.json (idempotent jq merge)
#     Nudges you to summon @architect (migrations/*.sql/api/new deps) or @designer
#     (components/*.tsx/*.css) when staged changes touch those surfaces. Never blocks.
if ! act "merge specialist-nudge → .claude/settings.json"; then
  mkdir -p "$REPO/.claude"
  [ -f "$SET" ] || echo '{}' > "$SET"
  if grep -q 'specialist-nudge' "$SET" 2>/dev/null; then
    note ".claude/settings.json specialist-nudge already present ✓ (idempotent)"
  else
    cmd='bash "$(git rev-parse --show-toplevel)/.shipit-gates/specialist-nudge.sh"'
    tmp="$(mktemp)"
    if jq --arg cmd "$cmd" '
          .hooks //= {} |
          .hooks.PreToolUse //= [] |
          .hooks.PreToolUse += [ { "matcher":"Bash", "hooks":[ { "type":"command", "command":$cmd, "timeout":5 } ] } ]
        ' "$SET" > "$tmp" 2>/dev/null; then
      mv "$tmp" "$SET"; note ".claude/settings.json specialist-nudge added ✓"
    else
      rm -f "$tmp"; echo "  ! could not merge $SET (invalid JSON?) — add the specialist-nudge by hand" >&2
    fi
  fi
fi

# 5. optional branch protection on main
#    Requires a PR AND the named status checks, and applies to admins too. It then READS
#    THE PROTECTION BACK and compares, so "enabled ✓" is a verified end state, not "the
#    command did not error". Any failure is reported and makes the installer exit 1.
#      SHIPIT_REQUIRED_CHECKS          check contexts, separated by "|"
#                                      (default: review|docs-sync|Test, Typecheck & Build)
#      SHIPIT_PROTECT_ENFORCE_ADMINS   1 (default) = admins are held to the checks too;
#                                      0 = admins can still merge past a red check
#    required_approving_review_count stays 0 on purpose: on a solo repo nobody else can
#    approve, and the independent `review` check is the second pair of eyes.
PROTECT_RC=0
if [ "$PROTECT" = 1 ]; then
  # |-separated, because a check context can contain a comma ("Test, Typecheck & Build")
  CHECKS="${SHIPIT_REQUIRED_CHECKS:-review|docs-sync|Test, Typecheck & Build}"
  ENFORCE_ADMINS=true; [ "${SHIPIT_PROTECT_ENFORCE_ADMINS:-1}" = 0 ] && ENFORCE_ADMINS=false
  protect_fail() { echo "  ! branch protection NOT set: $*" >&2; PROTECT_RC=1; }

  contexts_json="$(printf '%s' "$CHECKS" | jq -R \
    'split("|") | map(gsub("^\\s+|\\s+$";"")) | map(select(length>0)) | unique' 2>/dev/null)" || contexts_json=""
  payload="$(jq -n --argjson contexts "${contexts_json:-[]}" --argjson admins "$ENFORCE_ADMINS" '{
      required_status_checks: { strict: false, contexts: $contexts },
      enforce_admins: $admins,
      required_pull_request_reviews: { required_approving_review_count: 0 },
      restrictions: null
    }' 2>/dev/null)" || payload=""

  if [ -z "$contexts_json" ] || [ -z "$payload" ]; then
    protect_fail "jq is required to build the request"
  elif [ "$(printf '%s' "$contexts_json" | jq 'length')" -eq 0 ]; then
    protect_fail "no required checks given (a protection with zero checks only requires a PR)"
  else
    # A required check that no workflow in the repo ever reports would block every PR
    # forever, so refuse rather than half-apply.
    missing=""
    while IFS= read -r ctx; do
      [ -n "$ctx" ] || continue
      found=0
      for wf in "$REPO"/.github/workflows/*.yml "$REPO"/.github/workflows/*.yaml; do
        [ -f "$wf" ] || continue
        if CTX="$ctx" awk '
            { line=$0; sub(/[ \t]+#.*$/, "", line); sub(/[ \t]+$/, "", line) }
            line ~ /^  [^ ]/ && line == "  " ENVIRON["CTX"] ":" { ok=1 }           # job id
            line ~ /^    name:/ { v=line; sub(/^    name:[ \t]*/, "", v); gsub(/^["\047]|["\047]$/, "", v); if (v == ENVIRON["CTX"]) ok=1 }
            END { exit ok ? 0 : 1 }' "$wf"; then found=1; break; fi
      done
      [ "$found" = 1 ] || missing="$missing${missing:+, }$ctx"
    done < <(printf '%s' "$contexts_json" | jq -r '.[]')

    slug="$(git -C "$REPO" remote get-url origin 2>/dev/null | sed -E 's#.*github.com[:/]([^/]+/[^/]+)$#\1#; s#\.git$##')"
    if [ "$DRY" = 1 ]; then
      echo "  [dry-run] PUT repos/${slug:-<no origin>}/branches/main/protection with:"
      printf '%s\n' "$payload" | sed 's/^/    /'
      [ -n "$missing" ] && echo "  [dry-run] ! would REFUSE: no workflow in the repo reports: $missing"
    elif [ -n "$missing" ]; then
      protect_fail "no workflow in $REPO/.github/workflows reports these checks: $missing. Requiring them would block every PR. Install the workflows, or set SHIPIT_REQUIRED_CHECKS."
    elif ! command -v gh >/dev/null 2>&1; then
      protect_fail "the gh CLI is not installed"
    elif [ -z "$slug" ] || ! printf '%s' "$slug" | grep -Eq '^[^/ ]+/[^/ ]+$'; then
      protect_fail "could not work out owner/repo from the origin remote"
    else
      if ! err="$(printf '%s' "$payload" | gh api -X PUT "repos/$slug/branches/main/protection" \
                   -H 'Accept: application/vnd.github+json' --input - 2>&1 >/dev/null)"; then
        protect_fail "GitHub refused the request for $slug (needs repo admin; private repos need a paid plan): $(printf '%s' "$err" | head -3 | tr '\n' ' ')"
      else
        # Verify the END STATE with a fresh read (never trust a PUT that merely did not error).
        got="$(gh api "repos/$slug/branches/main/protection" 2>/dev/null)" || got=""
        got_ctx="$(printf '%s' "$got" | jq -c '[.required_status_checks.contexts[]?] | unique' 2>/dev/null)"
        got_admins="$(printf '%s' "$got" | jq -r '.enforce_admins.enabled // false' 2>/dev/null)"
        want_ctx="$(printf '%s' "$contexts_json" | jq -c 'unique')"
        if [ "$got_ctx" = "$want_ctx" ] && [ "$got_admins" = "$ENFORCE_ADMINS" ]; then
          note "branch protection on main verified ✓ ($slug)"
          note "  required checks: $(printf '%s' "$want_ctx" | jq -r 'join(" · ")')"
          note "  enforce_admins: $ENFORCE_ADMINS · PR required · approvals required: 0"
          note "  (the checks only report once the workflows are committed on main)"
        else
          protect_fail "the request was accepted but the read-back does not match (wanted checks $want_ctx, admins=$ENFORCE_ADMINS; got checks ${got_ctx:-<unreadable>}, admins=${got_admins:-<unreadable>})"
        fi
      fi
    fi
  fi
fi

if [ "$PROTECT_RC" -ne 0 ]; then
  echo "Done, EXCEPT branch protection: main is NOT protected as requested (see above). Fix and re-run with --protect." >&2
  echo "Review + commit the new files in $REPO to activate the CI gates."
  exit 1
fi
if [ "${SMOKE_ENV_NOTE:-0}" = 1 ]; then
  cat <<'NOTE'

  MANUAL STEP, only if you use the AUTHED smoke tier (SHIPIT_SMOKE_AUTH_PATHS / _AUTH_CMD):
  the installer cannot do this, and until it is done the token is not protected.
    1. GitHub > Settings > Environments > New environment: smoke-authed
    2. Deployment branches and tags > Selected branches and tags > add ONLY the default branch
    3. Add the token as an ENVIRONMENT secret named SHIPIT_SMOKE_AUTH_TOKEN
    4. Delete any REPOSITORY-level copy of that token (a repository secret is readable by
       every workflow, including one a pull request adds or edits)
  Why: runtime-smoke.yml runs the workflow file from the deployed commit, so a PR can rewrite
  it. The token now lives only in runtime-smoke-authed.yml, which runs from the default
  branch in a job bound to that environment. Not using the authed tier? Nothing to do.
    5. In .shipit-gates/smoke.conf set SHIPIT_SMOKE_AUTH_ORIGIN to your production origin
       (for example https://app.example.com). The token is only ever sent there.

NOTE
fi
echo "Done. Review + commit the new files in $REPO to activate the CI gates."
