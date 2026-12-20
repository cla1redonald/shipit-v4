#!/usr/bin/env bash
# tests/docs-sync.sh: regression tests for gates/check-docs-sync.sh.
# Pure bash and git, no network. Each case builds a throwaway repo with a main branch and a
# feature branch, then runs the gate in range mode against main.
# Run:  bash tests/docs-sync.sh        (exit 0 = all passed)
set -uo pipefail

ROOT="${SHIPIT_TEST_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
GATE="$ROOT/gates/check-docs-sync.sh"
T="$(mktemp -d)" && [ -d "$T" ] || { echo "cannot make a temp dir" >&2; exit 2; }
trap 'rm -rf "$T"' EXIT
pass=0; failn=0
ok()  { pass=$((pass+1)); echo "  ok   $1"; }
bad() { failn=$((failn+1)); echo "  FAIL $1"; }

# case <want_rc> <label> <commit message> <file>...   (env vars pass through to the gate)
case_() {
  local want="$1" label="$2" msg="$3"; shift 3
  local R; R="$(mktemp -d "$T/r.XXXX")"
  # Never fall through to git -C "": an empty path means the current repo, so a failed
  # mktemp would commit test junk into the checkout running the tests.
  [ -n "$R" ] && [ -d "$R" ] || { echo "cannot make a temp repo" >&2; exit 2; }
  git -C "$R" init -q -b main
  git -C "$R" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$R" checkout -q -b feature
  local f; for f in "$@"; do mkdir -p "$R/$(dirname "$f")"; echo x > "$R/$f"; done
  git -C "$R" add -A
  git -C "$R" -c user.name=t -c user.email=t@t commit -q -m "$msg"
  local rc; (cd "$R" && bash "$GATE" main >"$R.out" 2>&1); rc=$?
  if [ "$rc" = "$want" ]; then ok "$label"; else bad "$label (wanted exit $want, got $rc)"; sed 's/^/        /' "$R.out" | head -6; fi
}

echo "docs-sync: test files are not code"
case_ 0 "one test file under src/ (the focusboard PR #73 case)" "test: add" src/app/useAttachments.test.ts
case_ 0 "spec file, __tests__ dir and snapshot"                 "test: add" src/a.spec.tsx src/__tests__/b.ts src/__snapshots__/c.snap
case_ 0 "Go and Python test files"                              "test: add" lib/x_test.go app/test_views.py app/models_test.py
case_ 1 "a code file still needs docs"                          "feat: add" src/feature.ts
case_ 1 "code plus its test still needs docs"                   "feat: add" src/feature.ts src/feature.test.ts
case_ 0 "code plus docs passes"                                 "feat: add" src/feature.ts docs/feature.md
case_ 0 "[no-docs] still overrides"                             "fix: x [no-docs]" src/feature.ts
case_ 1 "a file named like a test inside a name is still code"  "feat: add" src/testing.ts src/contest.ts
SHIPIT_TEST_RE='' case_ 1 "SHIPIT_TEST_RE='' counts test files as code again" "test: add" src/a.test.ts

echo
echo "$pass passed, $failn failed"
[ "$failn" -eq 0 ]
