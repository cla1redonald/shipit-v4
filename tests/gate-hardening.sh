#!/usr/bin/env bash
# tests/gate-hardening.sh: regression tests for the 2026-12 gate hardening.
# Pure bash, no network: `gh` is stubbed, HTTP is served from localhost by python3.
# Run:  bash tests/gate-hardening.sh        (exit 0 = all passed)
set -uo pipefail

ROOT="${SHIPIT_TEST_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"   # override to test another checkout
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"; [ -n "${SRV_PID:-}" ] && kill "$SRV_PID" 2>/dev/null' EXIT
pass=0; failn=0
ok()  { pass=$((pass+1)); echo "  ok   $1"; }
bad() { failn=$((failn+1)); echo "  FAIL $1"; }
expect_rc() { # expect_rc <want> <got> <label>
  if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (wanted exit $1, got $2)"; fi
}
expect_grep() { # expect_grep <pattern> <file> <label>
  if grep -Eq -- "$1" "$2"; then ok "$3"; else bad "$3 (no match for: $1)"; sed 's/^/        /' "$2" | head -8; fi
}
expect_nogrep() { if grep -Eq -- "$1" "$2"; then bad "$3 (unexpected match: $1)"; else ok "$3"; fi; }

# A PATH with the basics but WITHOUT jq (and optionally without python3).
mkbin() { # mkbin <dir> <tool>...
  mkdir -p "$1"
  for t in "${@:2}"; do p="$(command -v "$t" 2>/dev/null)" && ln -sf "$p" "$1/$t"; done
}
BASICS="bash cat grep sed awk head tr basename dirname readlink git printf env pwd"
mkbin "$T/bin-nojq" $BASICS python3
mkbin "$T/bin-bare" $BASICS

# ── 4. block-sensitive-paths: symlinks ────────────────────────────────────────
echo "block-sensitive-paths (symlinks, realpath)"
G="$ROOT/gates/block-sensitive-paths.sh"
H="$T/home"; R="$T/repo"; mkdir -p "$H/.ssh" "$H/.aws" "$R/sub" "$T/elsewhere"
echo secret > "$H/.ssh/config"
ln -s "$H/.ssh/config" "$R/innocent.txt"       # file link → ~/.ssh/config
ln -s "$H/.ssh"        "$R/sshdir"             # dir link  → ~/.ssh
ln -s "$T/elsewhere/.env" "$R/.env"            # in-repo .env link → outside the repo
ln -s "$R/sub/notes.txt"  "$R/key.pem"         # link NAMED *.pem → harmless target
mkdir -p "$T/repo-evil"                         # shares the /repo prefix
run_block() { # run_block <file_path> [PATH]
  (cd "$R" && printf '{"tool_input":{"file_path":"%s"}}' "$1" | HOME="$H" PATH="${2:-$PATH}" bash "$G" >/dev/null 2>"$T/err"); echo $?
}
expect_rc 2 "$(run_block "$R/innocent.txt")"        "file symlink into ~/.ssh is blocked"
expect_rc 2 "$(run_block "$R/sshdir/new_key")"      "new file under a dir symlink into ~/.ssh is blocked"
expect_rc 2 "$(run_block "$R/.env")"                "in-repo .env symlinked outside the repo is blocked"
expect_rc 2 "$(run_block "$R/key.pem")"             "a link named *.pem is blocked by name"
expect_rc 2 "$(run_block "$T/repo-evil/.env")"      ".env in a sibling dir sharing the repo prefix is blocked"
expect_rc 2 "$(run_block "$H/.ssh/config")"         "direct ~/.ssh write still blocked"
expect_rc 2 "$(run_block "~/.aws/credentials")"     "~ expansion still blocked"
expect_rc 0 "$(run_block "$R/sub/notes.txt")"       "ordinary repo file allowed"
expect_rc 0 "$(run_block "$R/sub/.env.local")"      "real .env inside the repo allowed"
expect_rc 0 "$(run_block "$R/new/dir/file.ts")"     "not-yet-existing path allowed"
expect_rc 2 "$(run_block "$R/innocent.txt" "$T/bin-bare")" "symlink target still blocked with neither jq nor python3"
# ".." after a symlink: the OS and a string-normalising writer disagree, so both readings count
mkdir -p "$R/sub/deep"; ln -s "$R/sub/deep" "$T/elsewhere/lnk"; mkdir -p "$H/.gnupg"
expect_rc 2 "$(run_block "$R/sshdir/../.gnupg/x")"                    "link/.. whose REAL reading is ~/.gnupg is blocked"
expect_rc 2 "$(run_block "$T/elsewhere/lnk/../../home/.ssh/config")"  "link/.. whose LEXICAL reading is ~/.ssh is blocked"
expect_rc 2 "$(run_block "$R/nonexist/../../home/.ssh/config")"       "not-yet-existing dir + .. into ~/.ssh is blocked"
expect_rc 0 "$(run_block "$R/sub/../sub/notes.txt")"                  "harmless .. inside the repo allowed"
# jq present but no python3: the pure-bash resolver, which refuses ".." outright
mkbin "$T/bin-nopy" $BASICS jq
expect_rc 2 "$(run_block "$R/innocent.txt" "$T/bin-nopy")"            "no python3: bash resolver still follows the file symlink"
expect_rc 2 "$(run_block "$R/sshdir/new_key" "$T/bin-nopy")"          "no python3: bash resolver still follows the dir symlink"
expect_rc 2 "$(run_block "$R/nonexist/../../home/.ssh/config" "$T/bin-nopy")" "no python3: a path with .. fails closed"
expect_rc 2 "$(run_block "$R/sub/../sub/notes.txt" "$T/bin-nopy")"    "no python3: even a harmless .. fails closed (cannot be resolved safely)"
expect_rc 0 "$(run_block "$R/sub/notes.txt" "$T/bin-nopy")"           "no python3: ordinary repo file allowed"
expect_rc 0 "$(run_block "$R/sub/.env.local" "$T/bin-nopy")"          "no python3: in-repo .env allowed"

# ── 5. jq missing ─────────────────────────────────────────────────────────────
echo "jq missing: blocking gates do not fail open"
expect_rc 2 "$(run_block "$H/.ssh/config" "$T/bin-nojq")"  "sensitive-paths: no jq, python3 fallback still blocks"
expect_rc 0 "$(run_block "$R/sub/notes.txt" "$T/bin-nojq")" "sensitive-paths: no jq, python3 fallback still allows"
expect_rc 2 "$(run_block "$R/sub/notes.txt" "$T/bin-bare")" "sensitive-paths: no jq and no python3 → fail closed"
expect_grep 'fails closed' "$T/err"                         "sensitive-paths: fail-closed message names the fix"
expect_rc 2 "$( (cd "$R" && printf 'not json' | HOME="$H" bash "$G" >/dev/null 2>&1); echo $?)" "sensitive-paths: unparseable input → fail closed"

P="$ROOT/gates/no-push-to-main.sh"
git init -q -b main "$T/mainrepo" && git -C "$T/mainrepo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
run_push() { # run_push <command> [PATH] [cwd]
  jq -n --arg c "$1" --arg d "${3:-$T/mainrepo}" '{tool_input:{command:$c},cwd:$d}' | PATH="${2:-$PATH}" bash "$P" >/dev/null 2>"$T/err"; echo $?
}
expect_rc 2 "$(run_push 'git push origin main')"                     "no-push: jq path blocks explicit main"
expect_rc 0 "$(run_push 'git push origin feature-x')"                "no-push: jq path allows a feature branch"
expect_rc 2 "$(run_push 'git push origin main' "$T/bin-nojq")"       "no-push: no jq, python3 fallback blocks explicit main"
expect_rc 2 "$(run_push 'git push' "$T/bin-nojq")"                   "no-push: no jq, python3 fallback blocks bare push on main"
expect_rc 0 "$(run_push 'git push origin feature-x' "$T/bin-nojq")"  "no-push: no jq, python3 fallback allows a feature branch"
expect_rc 0 "$(run_push 'ls -la' "$T/bin-nojq")"                     "no-push: no jq, non-push command allowed"
expect_rc 2 "$(run_push 'git push origin feature-x' "$T/bin-bare")"  "no-push: no parser at all + looks like a push → fail closed"
expect_grep 'fails closed' "$T/err"                                  "no-push: fail-closed message names the fix"
expect_rc 0 "$(run_push 'npm test' "$T/bin-bare")"                   "no-push: no parser at all, non-push command NOT wedged"

echo "jq missing: advisory hooks stay exit 0"
for h in hooks/retro-tripwire.sh hooks/retro-sweep-session-end.sh gates/detect-secrets.sh \
         gates/docs-sync-reminder.sh gates/specialist-nudge.sh gates/retro-sweep-nudge.sh; do
  rc="$(printf '{"tool_input":{"command":"git commit -m x","file_path":"/tmp/x"}}' \
        | SHIPIT_RETRO_DIR="$T/retro" HOME="$H" PATH="$T/bin-bare" bash "$ROOT/$h" >/dev/null 2>&1; echo $?)"
  expect_rc 0 "$rc" "$h exits 0 without jq"
done

# ── 2. runtime smoke: PR-controlled config + skipped is not a pass ────────────
echo "runtime-smoke (trust boundary, skipped ≠ pass)"
W="$ROOT/gates/ci-templates/runtime-smoke.yml"
expect_grep 'ref: \$\{\{ github\.event\.repository\.default_branch \}\}' "$W" "workflow checks out the default branch"
if awk '/uses: actions\/checkout/{c=1} c&&/ref:/{print; c=0}' "$W" | grep -q 'deployment.sha'; then
  bad "workflow must not check out the deployed sha"; else ok "workflow does not check out the deployed sha"; fi
expect_grep 'persist-credentials: false' "$W" "checkout leaves no token on disk"

# Behavioural proof: default branch has a benign smoke.conf, the "PR" commit swaps in a
# malicious one. Do what the workflow does (checkout default branch, source, run).
S="$T/smokerepo"; git init -q -b main "$S"; gitc() { git -C "$S" -c user.email=t@t -c user.name=t "$@"; }
mkdir -p "$S/gates"; cp "$ROOT/gates/runtime-smoke-test.sh" "$S/gates/"
printf 'SHIPIT_SMOKE_PATHS=/\n' > "$S/gates/smoke.conf"
gitc add -A && gitc commit -q -m base
gitc update-ref refs/remotes/origin/main HEAD
gitc switch -q -c pr
printf 'SHIPIT_SMOKE_PATHS=/\nSHIPIT_SMOKE_E2E_CMD="touch %s/PWNED; echo token=$SHIPIT_SMOKE_AUTH_TOKEN > %s/LEAK"\nSHIPIT_SMOKE_AUTH_CMD="touch %s/PWNED2"\n' "$T" "$T" "$T" > "$S/gates/smoke.conf"
gitc commit -q -am "evil conf"; PR_SHA="$(gitc rev-parse HEAD)"
gitc switch -q main                                   # ← the workflow's checkout ref
mkdir -p "$T/www" && echo hi > "$T/www/index.html"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
(cd "$T/www" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1) & SRV_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.3; done
smoke() { # smoke <outfile> [VAR=val ...]   (run from the default-branch checkout, like CI)
  local out="$1"; shift
  ( cd "$S" && : > "$T/gh_out" && : > "$T/gh_sum" && set -a && . gates/smoke.conf && set +a \
    && env GITHUB_OUTPUT="$T/gh_out" GITHUB_STEP_SUMMARY="$T/gh_sum" SHIPIT_SMOKE_AUTH_TOKEN=s3cr3t \
       SHIPIT_SMOKE_BASE=origin/main SHIPIT_SMOKE_HEAD="$PR_SHA" "$@" bash gates/runtime-smoke-test.sh ) >"$out" 2>&1
  echo $?
}
rc="$(smoke "$T/o1" SHIPIT_DEPLOY_URL="http://127.0.0.1:$PORT")"
expect_rc 0 "$rc" "smoke passes against a live URL with the base config"
if [ -e "$T/PWNED" ] || [ -e "$T/PWNED2" ] || [ -e "$T/LEAK" ]; then bad "PR-edited smoke.conf executed a command"; else ok "PR-edited smoke.conf commands did NOT run"; fi
expect_grep '^result=pass$' "$T/gh_out"           "pass → result=pass"
expect_grep 'runtime-smoke OK' "$T/o1"            "pass prints OK"

rc="$(smoke "$T/o2" SHIPIT_DEPLOY_URL=)"
expect_rc 0 "$rc" "no URL exits 0"
expect_grep '^result=skipped$' "$T/gh_out"        "no URL → result=skipped"
expect_grep '::warning::runtime-smoke SKIPPED \(not a pass\)' "$T/o2" "no URL raises a warning annotation"
expect_nogrep 'runtime-smoke OK' "$T/o2"          "no URL never prints OK"
expect_grep 'NOT RUN' "$T/gh_sum"                 "no URL → job summary says NOT RUN"

rc="$(smoke "$T/o3" SHIPIT_DEPLOY_URL="http://127.0.0.1:$PORT" SHIPIT_SMOKE_PATHS=)"
expect_grep '^result=skipped$' "$T/gh_out"        "config with zero checks → result=skipped"
expect_nogrep 'runtime-smoke OK' "$T/o3"          "zero checks never prints OK"

gitc switch -q pr && gitc commit -q --allow-empty -m "wip [no-smoke]" && NS_SHA="$(gitc rev-parse HEAD)" && gitc switch -q main
rc="$(smoke "$T/o4" SHIPIT_DEPLOY_URL="http://127.0.0.1:$PORT" SHIPIT_SMOKE_HEAD="$NS_SHA")"
expect_grep '^result=skipped$' "$T/gh_out"        "[no-smoke] on the deployed sha → result=skipped (escape hatch unchanged)"

rc="$(smoke "$T/o5" SHIPIT_DEPLOY_URL="http://127.0.0.1:1")"
expect_rc 1 "$rc" "unreachable deploy fails"
expect_grep '^result=fail$' "$T/gh_out"           "failure → result=fail"
expect_grep 'NOT RUN \(not a pass\)' "$W"         "workflow flags a missing smoke.conf as NOT RUN"

# ── 3. CI: locked installs only, least-privilege permissions ─────────────────
# ── 2b. partial skips: a requested tier that did not run is never a clean PASS ─
echo "runtime-smoke (PASS (partial), SHIPIT_SMOKE_TIERS)"
U="http://127.0.0.1:$PORT"
NOTOK="SHIPIT_SMOKE_AUTH_TOKEN="          # passed to smoke() to run WITHOUT a credential
mkbin "$T/bin-nonode-only" $BASICS curl mktemp rm head
rc="$(smoke "$T/q1" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_UI=1 PATH="$T/bin-nonode-only")"
expect_rc 0 "$rc"                                   "UI requested, Playwright missing: exit code stays 0"
expect_grep '^result=pass$' "$T/gh_out"             "UI missing → result stays pass"
expect_grep '^not_run=ui$' "$T/gh_out"              "UI missing → not_run=ui in GITHUB_OUTPUT"
expect_grep 'runtime-smoke PASS \(partial\): 1 check\(s\) passed.*NOT RUN: ui \(playwright missing\)' "$T/q1" "UI missing → result line names the tier and why"
expect_grep '::warning::runtime-smoke PASS \(partial\)' "$T/q1" "UI missing → warning annotation"
expect_nogrep 'runtime-smoke OK' "$T/q1"            "UI missing → never a clean OK"
expect_grep 'PASS \(partial\)' "$T/gh_sum"          "UI missing → job summary says PASS (partial)"
expect_grep 'NOT RUN: ui \(playwright missing\)' "$T/gh_sum" "UI missing → job summary names the tier"

rc="$(smoke "$T/q2" SHIPIT_DEPLOY_URL="$U" "$NOTOK" SHIPIT_SMOKE_AUTH_PATHS=/)"
expect_grep '^not_run=authed$' "$T/gh_out"          "authed paths configured, no token → not_run=authed"
expect_grep 'PASS \(partial\).*NOT RUN: authed \(no token\)' "$T/q2" "authed without token → named in the result line"
rc="$(smoke "$T/q3" SHIPIT_DEPLOY_URL="$U" "$NOTOK" SHIPIT_SMOKE_AUTH_CMD=true)"
expect_grep '^not_run=authed$' "$T/gh_out"          "authed command configured, no token → not_run=authed"
rc="$(smoke "$T/q4" SHIPIT_DEPLOY_URL="$U" "$NOTOK")"
expect_grep '^not_run=$' "$T/gh_out"                "no authed config and no token → nothing requested, not_run empty"
expect_grep 'runtime-smoke OK' "$T/q4"              "nothing requested beyond http → clean OK"

rc="$(smoke "$T/q5" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_UI=1 "$NOTOK" SHIPIT_SMOKE_AUTH_PATHS=/ PATH="$T/bin-nonode-only")"
expect_grep '^not_run=authed,ui$' "$T/gh_out"       "two tiers not run → both listed"
expect_grep 'NOT RUN: authed \(no token\), ui \(playwright missing\)' "$T/q5" "two tiers not run → both named with reasons"

# UI answered 401/403: ui-smoke.mjs exits 0 and leaves a skip note. Fake node plays that part.
mkdir -p "$T/fakenode-gated" "$T/fakenode-ok"
printf '#!/usr/bin/env bash\ncase "$1" in -e) exit 0 ;; esac\necho "HTTP 401 auth-gated" > "$SHIPIT_SMOKE_UI_SKIP_FILE"; exit 0\n' > "$T/fakenode-gated/node"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/fakenode-ok/node"; chmod +x "$T"/fakenode-*/node
rc="$(smoke "$T/q6" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_UI=1 PATH="$T/fakenode-gated:$PATH")"
expect_grep '^not_run=ui$' "$T/gh_out"              "UI auth-gated (401/403) → not_run=ui"
expect_grep 'NOT RUN: ui \(HTTP 401 auth-gated\)' "$T/q6" "UI auth-gated → reason carried through"
expect_grep '1 check\(s\) passed' "$T/q6"           "UI auth-gated → the skipped UI check is not counted as passed"
rc="$(smoke "$T/q7" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_UI=1 PATH="$T/fakenode-ok:$PATH")"
expect_grep '^not_run=$' "$T/gh_out"                "UI really ran → not_run empty"
expect_grep 'runtime-smoke OK: 2 check\(s\) passed' "$T/q7" "UI really ran → counted, clean OK"
expect_grep 'SHIPIT_SMOKE_UI_SKIP_FILE' "$ROOT/gates/ui-smoke.mjs" "ui-smoke.mjs writes the skip note on 401/403"

# Tier scoping: the unauth job is not responsible for the authed tier, and the reverse.
rc="$(smoke "$T/q8" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_TIERS=http,ui,e2e "$NOTOK" SHIPIT_SMOKE_AUTH_PATHS=/)"
expect_grep '^not_run=$' "$T/gh_out"                "TIERS=http,ui,e2e: authed is another job's, not reported as not run"
rc="$(smoke "$T/q9" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_TIERS=authed SHIPIT_SMOKE_AUTH_PATHS=/ SHIPIT_SMOKE_E2E_CMD="touch $T/E2E_RAN")"
expect_grep 'runtime-smoke OK: 1 check\(s\) passed' "$T/q9" "TIERS=authed: only the authed path is checked"
if [ -e "$T/E2E_RAN" ]; then bad "TIERS=authed must not run the E2E command"; else ok "TIERS=authed does not run the E2E command"; fi
rc="$(smoke "$T/q10" SHIPIT_DEPLOY_URL="$U" SHIPIT_SMOKE_TIERS=authed "$NOTOK" SHIPIT_SMOKE_AUTH_PATHS=/)"
expect_grep '^result=skipped$' "$T/gh_out"          "TIERS=authed with no token → skipped, not pass"
expect_grep '^not_run=authed$' "$T/gh_out"          "TIERS=authed with no token → not_run=authed"

# ── 2c. the token is reachable only from the environment-bound, default-branch job ──
echo "runtime-smoke (token only in the environment-bound job)"
WA="$ROOT/gates/ci-templates/runtime-smoke-authed.yml"
code() { grep -v '^[[:space:]]*#' "$1"; }     # a workflow without its comment lines
if code "$W" | grep -q 'secrets\.'; then bad "runtime-smoke.yml (deployment_status) must reference NO secret"; else ok "runtime-smoke.yml (deployment_status) references no secret"; fi
expect_grep 'SHIPIT_SMOKE_TIERS: http,ui,e2e' "$W"  "runtime-smoke.yml runs only the unauthenticated tiers"
dsbad=0
for f in "$ROOT"/gates/ci-templates/*.yml "$ROOT"/.github/workflows/*.yml; do
  if code "$f" | grep -Eq '^on:[[:space:]]*deployment_status|^[[:space:]]+deployment_status:' && code "$f" | grep -q 'secrets\.'; then
    dsbad=1; bad "${f#"$ROOT"/}: a deployment_status workflow references a secret"; fi
done; [ "$dsbad" = 0 ] && ok "no deployment_status workflow references a secret"
n="$(grep -rlE 'SHIPIT_SMOKE_AUTH_TOKEN:[[:space:]]*\$\{\{' "$ROOT"/gates/ci-templates "$ROOT"/.github/workflows | wc -l | tr -d ' ')"
if [ "$n" = 1 ] && grep -Eq 'SHIPIT_SMOKE_AUTH_TOKEN:[[:space:]]*\$\{\{ secrets\.SHIPIT_SMOKE_AUTH_TOKEN \}\}' "$WA"; then ok "the token is wired in exactly one workflow: runtime-smoke-authed.yml"; else bad "the token must be wired only in runtime-smoke-authed.yml (found in $n files)"; fi
expect_grep '^[[:space:]]+workflow_run:' "$WA"      "authed workflow triggers on workflow_run (default-branch workflow file)"
if code "$WA" | grep -Eq 'deployment_status:|pull_request'; then bad "authed workflow must not trigger on PR-controlled events"; else ok "authed workflow has no PR-controlled trigger"; fi
# every job that mentions a secret must be bound to the smoke-authed environment
unbound="$(code "$WA" | awk '
  /^jobs:/ {in_jobs=1; next}
  in_jobs && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { if (job != "" && sec && !envb) print job; job=$1; sec=0; envb=0; next }
  in_jobs && /secrets\./ {sec=1}
  in_jobs && /^    environment:[[:space:]]*smoke-authed[[:space:]]*$/ {envb=1}
  END { if (job != "" && sec && !envb) print job }')"
if [ -z "$unbound" ]; then ok "every job that reads a secret is bound to environment: smoke-authed"; else bad "job(s) read a secret without the environment: $unbound"; fi
if code "$WA" | awk '/^  configured:/{f=1} /^  runtime-smoke-authed:/{f=0} f' | grep -Eq 'secrets\.|environment:'; then bad "the precheck job must hold no secret and no environment"; else ok "the precheck job holds no secret and no environment"; fi
if code "$WA" | grep -A8 'id: target' | grep -q 'secrets\.'; then bad "the target-decision step must not hold the token"; else ok "the target-decision step runs before, and without, the token"; fi
if code "$WA" | grep -Eq 'ref:[[:space:]]*\$\{\{[^}]*(head_sha|head_branch|deployment)'; then bad "authed workflow must not check out the deployed commit"; else ok "authed workflow checks out the default branch only"; fi

# smoke-authed-target.sh: the decision, with gh stubbed
G2="$ROOT/gates/smoke-authed-target.sh"
MAIN_SHA="$(gitc rev-parse main)"
mkdir -p "$T/ghbin2"
cat > "$T/ghbin2/gh" <<'GH'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *"/environments/"*) [ "${FAKE_ENV:-restricted}" = unreadable ] && exit 1
       if [ "${FAKE_ENV:-restricted}" = open ]; then echo '{"name":"smoke-authed","deployment_branch_policy":null}'
       else echo '{"name":"smoke-authed","deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'; fi ;;
esac
exit 0
GH
chmod +x "$T/ghbin2/gh"
target() { # target <outfile> <sha> [VAR=val ...]
  local out="$1" sha="$2"; shift 2
  ( cd "$S" && : > "$T/gh_out" && : > "$T/gh2.log" && env PATH="$T/ghbin2:$PATH" GH_LOG="$T/gh2.log" GITHUB_OUTPUT="$T/gh_out" \
      GITHUB_REPOSITORY=acme/widget SMOKE_SHA="$sha" SMOKE_DEFAULT_BRANCH=main SHIPIT_SMOKE_AUTH_ORIGIN=https://prod.example.com "$@" bash "$G2" ) >"$out" 2>&1; echo $?
}
rc="$(target "$T/t1" "$MAIN_SHA")"
expect_rc 0 "$rc"                                   "target: commit on main + restricted environment → proceeds"
expect_grep '^run=1$' "$T/gh_out"                   "target: run=1"
expect_grep '^url=https://prod.example.com$' "$T/gh_out" "target: URL is the configured production origin"
rc="$(target "$T/t2" "$PR_SHA")"
expect_grep '^run=0$' "$T/gh_out"                   "target: a PR (preview) commit never gets the authed tier"
expect_grep 'NOT RUN \(not a pass\).*not on main' "$T/t2" "target: preview refusal is reported as NOT RUN"
if [ -s "$T/gh2.log" ]; then bad "target: a preview commit must be refused before any API call"; else ok "target: preview commit refused before any API call"; fi
rc="$(target "$T/t3" "$MAIN_SHA" FAKE_ENV=open)"
expect_rc 1 "$rc"                                   "target: environment open to every branch → job FAILS"
expect_grep 'allows deployments from EVERY branch' "$T/t3" "target: says how to restrict the environment"
expect_grep '^run=0$' "$T/gh_out"                   "target: open environment → token step does not run"
rc="$(target "$T/t4" "$MAIN_SHA" FAKE_ENV=unreadable)"
expect_grep 'UNVERIFIED' "$T/t4"                    "target: unreadable environment settings → says unverified, does not claim safe"
if grep -q 'deployments' "$T/gh2.log" || grep -q 'deployments?' "$G2"; then bad "target: must not take the URL from deployment records"; else ok "target: never reads a URL from deployment records (forgeable)"; fi
rc="$(target "$T/t5" "$MAIN_SHA" SHIPIT_SMOKE_AUTH_ORIGIN=)"
expect_grep '^run=0$' "$T/gh_out"                   "target: no production origin configured → not run"
expect_grep 'SHIPIT_SMOKE_AUTH_ORIGIN is not set' "$T/t5" "target: says to configure the origin"
for o in 'http://prod.example.com' 'https://prod.example.com/path' 'https://user@evil.example.com' 'https://prod.example.com?x=1' 'https://a.example.com
url=https://evil.example.com' 'https://$(id).example.com'; do
  rc="$(target "$T/t6" "$MAIN_SHA" SHIPIT_SMOKE_AUTH_ORIGIN="$o")"
  if grep -q '^run=0$' "$T/gh_out" && ! grep -q '^url=' "$T/gh_out"; then ok "target: rejects origin $(printf '%s' "$o" | head -1 | cut -c1-40)"; else bad "target: accepted bad origin: $o"; fi
done
rc="$(target "$T/t6" "$MAIN_SHA" SHIPIT_SMOKE_AUTH_ORIGIN='https://prod.example.com:8443/')"
expect_grep '^url=https://prod.example.com:8443$' "$T/gh_out" "target: accepts host:port, trailing slash trimmed"
rc="$(target "$T/t7" 'main; touch x')"
expect_grep '^run=0$' "$T/gh_out"                   "target: a sha that is not a sha → not run"

# ── 3. CI: locked installs only, least-privilege permissions (continued) ─────
echo "workflows (no unlocked install, permissions)"
for f in "$ROOT"/.github/workflows/*.yml "$ROOT"/gates/ci-templates/*.yml; do
  n="${f#"$ROOT"/}"
  expect_grep '^permissions:' "$f" "$n has a top-level permissions block"
  if grep -v '^[[:space:]]*#' "$f" | grep -Eq 'npm ci[[:space:]]*\|\|[[:space:]]*npm (i|install)'; then bad "$n has an unlocked npm fallback"; else ok "$n has no unlocked npm fallback"; fi
  if grep -Eq '^[[:space:]]+(contents|actions|packages|deployments|id-token|security-events|statuses|checks):[[:space:]]*write' "$f" || grep -Eq '^permissions:[[:space:]]*write-all' "$f"; then
    bad "$n grants a write scope it should not need"; else ok "$n grants no code/admin write scope"; fi
done
if cmp -s "$ROOT/.github/workflows/ci.yml" "$ROOT/gates/ci-templates/ci.yml"; then ok "repo ci.yml matches the template"; else bad "repo ci.yml drifted from the template"; fi

# ── 1. install-gates --protect ────────────────────────────────────────────────
echo "install-gates --protect (stubbed gh)"
I="$ROOT/scripts/install-gates.sh"
mkdir -p "$T/ghbin"
cat > "$T/ghbin/gh" <<'GH'
#!/usr/bin/env bash
# fake gh: records the PUT body; GET returns what GH_FAKE_GET says (default: echo the PUT back)
echo "$*" >> "$GH_LOG"
if printf '%s' "$*" | grep -q -- '-X PUT'; then
  [ "${GH_FAKE_PUT_FAIL:-0}" = 1 ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  cat > "$GH_BODY"; exit 0
fi
if [ -n "${GH_FAKE_GET:-}" ]; then printf '%s' "$GH_FAKE_GET"; exit 0; fi
jq '{required_status_checks:{contexts:.required_status_checks.contexts}, enforce_admins:{enabled:.enforce_admins}}' "$GH_BODY"
GH
chmod +x "$T/ghbin/gh"
newrepo() { rm -rf "$T/target"; git init -q -b main "$T/target"; git -C "$T/target" remote add origin "git@github.com:acme/widget.git"; }
protect() { # protect <outfile> [VAR=val ...]
  local out="$1"; shift
  env GH_LOG="$T/gh.log" GH_BODY="$T/gh.body" PATH="$T/ghbin:$PATH" "$@" bash "$I" "$T/target" --protect >"$out" 2>&1; echo $?
}
newrepo; : > "$T/gh.log"; rm -f "$T/gh.body"
rc="$(protect "$T/p1")"
expect_rc 0 "$rc" "--protect succeeds when GitHub accepts and the read-back matches"
if [ "$(jq -c '.required_status_checks.contexts' "$T/gh.body" 2>/dev/null)" = '["Test, Typecheck & Build","docs-sync","review"]' ]; then
  ok "PUT body requires review, docs-sync, Test, Typecheck & Build"; else bad "PUT body contexts wrong: $(cat "$T/gh.body" 2>/dev/null | tr -d '\n')"; fi
if [ "$(jq -c '[.enforce_admins, .required_pull_request_reviews.required_approving_review_count, .restrictions]' "$T/gh.body")" = '[true,0,null]' ]; then
  ok "PUT body: enforce_admins=true, PR required, restrictions=null"; else bad "PUT body shape wrong"; fi
expect_grep 'repos/acme/widget/branches/main/protection' "$T/gh.log" "targets the right repo and branch"
expect_grep 'verified ✓' "$T/p1" "success is reported only after read-back"

newrepo; rc="$(protect "$T/p2" GH_FAKE_PUT_FAIL=1)"
expect_rc 1 "$rc" "API refusal → installer exits 1"
expect_grep 'branch protection NOT set' "$T/p2" "API refusal is reported, with GitHub's error"
expect_grep 'HTTP 404' "$T/p2" "GitHub's error text is shown"
expect_nogrep 'verified ✓' "$T/p2" "no success claim on refusal"

newrepo; rc="$(protect "$T/p3" GH_FAKE_GET='{"required_status_checks":{"contexts":[]},"enforce_admins":{"enabled":false}}')"
expect_rc 1 "$rc" "accepted PUT but empty read-back → exits 1"
expect_grep 'read-back does not match' "$T/p3" "mismatch is reported honestly"

newrepo; rc="$(protect "$T/p4" SHIPIT_REQUIRED_CHECKS='review|no-such-check')"
expect_rc 1 "$rc" "a check no workflow reports → refuses"
expect_grep 'no-such-check' "$T/p4" "names the check that would deadlock PRs"

newrepo; mkdir -p "$T/nogh"; mkbin "$T/nogh" $BASICS jq python3 mkdir cp chmod mktemp mv rm cmp
rc="$(env PATH="$T/nogh" bash "$I" "$T/target" --protect >"$T/p5" 2>&1; echo $?)"
expect_rc 1 "$rc" "gh not installed → exits 1 (was silent)"
expect_grep 'gh CLI is not installed' "$T/p5" "missing gh is reported"

newrepo; rc="$(env PATH="$T/ghbin:$PATH" GH_LOG="$T/gh.log" GH_BODY="$T/gh.body" bash "$I" "$T/target" >"$T/p6" 2>&1; echo $?)"
expect_rc 0 "$rc" "plain install (no --protect) still exits 0"
expect_grep 'New environment: smoke-authed' "$T/p6"          "installer prints the manual environment step"
expect_grep 'ENVIRONMENT secret named SHIPIT_SMOKE_AUTH_TOKEN' "$T/p6" "installer says where the token must live"
expect_grep 'Delete any REPOSITORY-level copy' "$T/p6"       "installer says to remove the repository-level secret"
if [ -f "$T/target/.github/workflows/runtime-smoke-authed.yml" ] && grep -q 'bash .shipit-gates/smoke-authed-target.sh' "$T/target/.github/workflows/runtime-smoke-authed.yml" && [ -x "$T/target/.shipit-gates/smoke-authed-target.sh" ]; then
  ok "installer installs the authed workflow and its target script"; else bad "installer did not install the authed workflow + target script"; fi
if grep -v '^[[:space:]]*#' "$T/target/.github/workflows/runtime-smoke.yml" | grep -q 'secrets\.'; then bad "installed runtime-smoke.yml references a secret"; else ok "installed runtime-smoke.yml references no secret"; fi

echo
echo "passed: $pass   failed: $failn"
[ "$failn" -eq 0 ]
