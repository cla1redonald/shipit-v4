# ShipIt — the arc

ShipIt has tracked Claude's maturation. Each version is kept where it was built, **read-only, as history** — don't modify the old repos.

| Version | Where | When | What it was |
|---|---|---|---|
| **v1** | `~/code/ShipIt` (v1.0.0) + `shipit-sdk` | Feb 2026 | A multi-agent **framework**, built because the platform couldn't coordinate agents itself. |
| **v3** | `~/code/shipit-v3` (v3.1.0) | Apr 2026 | The **orchestration era**: 13 agents, `/orchestrate`, a hand-rolled two-tier memory/retro system. The canonical "current" before v4, and the porting source. |
| **v4** | `~/code/shipit-v4` (this, v4.0.0) | Jun 2026 | The **native-primitives era**. The platform now ships dynamic workflows, agent teams, native memory, hooks, and CI. The half of ShipIt that *was* infrastructure is redundant; the half that's **discipline + learning** is the durable value — rebuilt so it actually fires. |

## Gate additions

- **2026-06-12 — `security-review` gate (S7).** An OWASP-Top-10/ASVS-mapped, path-gated, LLM-tier CI gate (sibling of `independent-review`): keyless GitHub-Models call, fires only when a diff touches security-sensitive surfaces (`api/`, `*auth*`/`*token*`/`*oauth*`/`*middleware*`/`*session*`, `supabase/migrations/`, `.sql`, crypto/password keywords), advisory (blocks only on `VERDICT: MUST-FIX`; `SHIPIT_SECURITY_STRICT` hardens). Security review becomes a property of the pipeline, not of whether someone remembered to run it. (PROPOSED-LEARNINGS #12; born from FocusBoard's OAuth/hosted-MCP auth boundary needing three hand-invoked security passes.)

- **2026-12-19: docs-sync stops counting test files as code.** A factory spike PR on FocusBoard (#73) added one Vitest file under `src/` and failed `docs-sync`, though a new test changes nothing a reader of the docs needs to know. `check-docs-sync.sh` now drops test files (`*.test.*`, `*.spec.*`, `__tests__/`, `__mocks__/`, `__snapshots__/`, `*_test.go`, `test_*.py`, `*_test.py`) from what it counts as code. A change to code plus its test still needs docs. `SHIPIT_TEST_RE` overrides the pattern; set it empty to count tests again. Pinned by `tests/docs-sync.sh`, which the `gate-tests` job now runs. Installed repos pick it up with `install-gates.sh <repo> --update`.

## Provenance — how I got here

I didn't set out to rebuild ShipIt. I set out to build **ProveIt** — a small product-validation tool — and in doing it I kept reaching for three things the platform now gives you for free: a **docs-sync gate** (a cheap bash + CI check, no LLM), **cost hooks** that make me estimate spend before a run, and **dynamic workflows** where code does the coordination and the model only does the judgment. None of that needed a framework. It just needed a few hooks and a script.

That was the tell. ShipIt v1 (Feb 2026) existed because back then the platform *couldn't* coordinate agents — so I built the coordination. v3 (Apr 2026) doubled down: 13 agents, `/orchestrate`, a hand-rolled two-tier memory system. By June, the platform shipped dynamic workflows, agent teams, native memory, hooks, and CI. The scaffolding I'd built was now load-bearing on nothing.

So before assuming, I looked at the receipts. I pulled **real subagent-usage counts from my own transcripts**: `reviewer 29 · retro 29 · engineer 27 · researcher 19 · docs 19 · data-engineer 14`, then a cliff — `qa / devsecops / architect ~2 each`, and `strategist / pm / designer / orchestrator ~0`. The orchestration roster I'd been carrying was barely used. The workhorses were a handful of plain subagents and, tellingly, **retro** — the learning loop — was right at the top.

Then the uncomfortable part: the two things I actually relied on were both **soft-enforced prose**. The gates said "NEVER SKIP" and got skipped (twice, on retro specifically). The learning loop's *write* half worked, but its *re-read* half — the part that's supposed to make a lesson fire in the next session — never really did. The durable value of ShipIt was never the framework. It was the **discipline** and the **learning**, and both were running on good intentions.

That's the whole reason V4 is small. I'm not porting a framework. I'm keeping the two things the platform will never do for me — gate discipline and the learning loop — and rebuilding them so they **actually fire**: model judges, code enforces. ProveIt is where each piece proved out first; V4 generalizes it.

## Why v4 exists

The orchestration framework got commoditized by native primitives. What the platform will *never* do for you is **your gate discipline** and **your learning loop** — and in v3 both were soft-enforced (prose) and the learning loop's re-read half never actually worked.

V4 keeps and *hardens* exactly those two things:

- **Model judges, code enforces.** Force the evaluation to happen and be shown; trust the conclusion.
- **Enforce the process, not the verdict.**
- **Rules as a substrate** — graduated learnings/gates fire *under* every session, not only when you remember to invoke a skill.
- **Right-sized** — add machinery only where there's evidence the manual habit fails.

## What carried over from v3 (ported, not copied wholesale)

- The **retro agent** (`agents/retro.md`) and its **graduation instinct** — now emitting a structured rubric with a rationale per axis (`agents/retro.md` in v4).
- The **memory format** — adapted to the v4 routing table (type × scope → mechanism).

## What got dropped

- `/orchestrate`, `shipit-parallel`, and the ~7 barely-used agents as a *roster*. For multi-agent builds, use native **dynamic workflows / agent teams**.
  - *(P3 amendment, Jun 2026)* The first wild run showed the **ad-hoc specialist summon** was the single highest-value output of the session, so `architect` + `designer` were re-shipped — not as a roster, but as on-demand agents fired by themselves via `gates/specialist-nudge.sh` (commit-time, non-blocking; nudges `@architect` on migrations/`*.sql`/`api/`/new deps, `@designer` on components/`*.tsx`/`*.css`). Still dropped: pm, devsecops, qa, strategist, orchestrator.

## What shipped after the first wild run (the improvement plan)

`docs/plans/2026-06-09-v4-improvement-plan.md` captured the honest post-mortem and a P1–P4 fix list. All four shipped:

- **P1 — runtime verification** (the gap that mattered): `runtime-smoke.yml` auto-fires on `deployment_status`, hits the **live** artifact (HTTP non-5xx + Playwright render + optional E2E). Green build/tests/deploy/review could all be true on a dead deploy — only this catches it.
- **P2 — demoted the cross-model review** to **advisory by default** (never blocks; `SHIPIT_REVIEW_STRICT` opt-in) + size-gated. It catches *diff-level* issues, not runtime correctness — it once passed green on the deploy that 504'd everything.
- **P3 — promoted the specialist summon** to a self-firing `gates/specialist-nudge.sh` (see the amendment above).
- **P4 — earned the confidence:** the gates were installed on **FocusBoard** (the first *real* customer, not a meta-PR), with `runtime-smoke` wired to `/api/capture`. **P1 proved out end-to-end** — both a manual live curl and `runtime-smoke` firing by itself in CI on the preview deploy. The install also surfaced a parallel-session git-collision lesson, now **MANDATORY.md rule #6** (a `git worktree` per concurrent session). `n` is now ≥1 real customer; the suite isn't "broadly proven" until 2–3 more.

## 2026-06-13 — docs-coverage gate (the docs-drift fix)

`gates/check-docs-coverage.sh` — a CONTENT-coverage companion to the existing
`check-docs-sync.sh` TOUCH gate. The touch gate only asks "did SOME doc change?",
which any unrelated doc edit satisfies — so FocusBoard shipped Phases 3–6 with
`docs/API.md` covering ~4 of ~35 routes and `docs/SUPABASE.md` ~2 of ~10 schema
objects, every PR green. The new gate extracts the route manifest from `ROUTE_SCOPES`
and table/function names from `supabase/migrations/*.sql` and asserts each appears in
its designated doc, failing with the exact missing names (pure grep/sed, no token
cost, config-driven, `[no-docs]` override, auto-skips repos without those paths). Runs
as a sibling `docs-coverage` job in `ci-templates/docs-check.yml`; fresh installs get
it via `install-gates.sh`. FocusBoard = first customer. See PROPOSED-LEARNINGS.md
2026-06-13.

**Follow-up (same day): FUNCS manifest.** The first version only knew `ROUTE_SCOPES`
routes + migrations, so standalone serverless functions (Vercel `export default`
handlers outside the router table) stayed invisible — FocusBoard's 5 `api/ai/*`
endpoints were undocumented and the gate didn't notice. Added a FUNCS manifest that
derives `/api/<path>` from each function file (excl. `_lib`/`index`/tests) and requires
it in `docs/API.md` (config: `SHIPIT_FUNCS_DIR`/`SHIPIT_FUNCS_DOC`). The cross-model
`review` gate then caught two real fragilities in that addition (a leading-`./` path
bug and a comment/code mismatch on the router exclusion) — both fixed, a tidy
demonstration of the gates catching each other.

## Gate hardening (2026-12)

A security review of the dark-factory design (section 16.1 of
`docs/plans/2026-12-04-shipit-dark-factory-design.md`, PR #35) found that five of the
existing V4 gates were weaker than their descriptions, in ways that were live in every
repo with gates installed, whether or not the factory is ever built:

1. `install-gates.sh --protect` sent empty `required_status_checks`, zero approvals and
   `enforce_admins=false`, so "protected" meant "needs a PR". It now requires `review`,
   `docs-sync` and `Test, Typecheck & Build`, applies to admins, reads the result back,
   and exits 1 with the reason if it could not set it (it used to say nothing at all when
   `gh` was missing).
2. The runtime-smoke job checked out the deployed commit and sourced `smoke.conf` from
   it, then ran `SHIPIT_SMOKE_AUTH_CMD` / `SHIPIT_SMOKE_E2E_CMD` with `bash -c`. A PR
   preview deploy fires that job, so editing `smoke.conf` in a PR gave shell execution
   in a job that may hold `SHIPIT_SMOKE_AUTH_TOKEN`. Config, gate script and E2E suite
   now come from the default branch; the deployed sha is data only. A skip (no config,
   no URL, `[no-smoke]`, zero checks) is now reported as NOT RUN, never as OK.
3. `ci.yml` ran `npm ci || npm install`, an unlocked install of unreviewed versions
   whenever the lockfile was missing or stale. The fallback is gone, and `ci.yml` got
   the `permissions:` block it lacked.
4. `block-sensitive-paths.sh` resolved paths with `abspath`, so a symlink reached
   `~/.ssh`. It now uses realpath semantics.
5. The blocking hooks exited 0 when `jq` was missing. `block-sensitive-paths.sh` now
   fails closed; `no-push-to-main.sh` fails closed for anything that looks like a push
   (it sees every Bash call, so blocking everything would wedge the session); both fall
   back to `python3` first. Advisory hooks and the retro tripwire still always exit 0,
   by design. The per-hook table is in `AGENTS.md`.

Review of that fix (same PR) found two things it had not closed:

- **The token was still reachable through the workflow file.** Fix 2 moved the checkout
  to the default branch, but for `deployment_status` GitHub runs the workflow file from
  the deployed commit, so a PR could edit `runtime-smoke.yml` itself and undo it. A
  checkout inside a PR-controlled file is not a trust boundary. The token now exists
  only in `runtime-smoke-authed.yml`: triggered by `workflow_run` (workflow file from the
  default branch), in a job bound to the GitHub Environment `smoke-authed`, after
  `smoke-authed-target.sh` has confirmed the deployed commit is on the default branch.
  The token is sent only to the production origin configured in `smoke.conf`
  (`SHIPIT_SMOKE_AUTH_ORIGIN`), never to a URL read from a deployment record.
  `runtime-smoke.yml` references no secret. This needs one manual step per repo (create
  the environment, restrict it to the default branch, move the token into it, delete the
  repository-level secret), which the installer prints and cannot do.
- **A partial skip still reported PASS.** UI requested with Playwright missing, a UI page
  behind 401/403, or an authed tier configured with no token were warned about and then
  counted as a clean pass. They now produce `PASS (partial)` with every unrun tier named,
  and `not_run=` in `$GITHUB_OUTPUT`.

What rests on documentation and not on a test: that `deployment_status` uses the deployed
commit's workflow file (GitHub's events table gives "Commit to be deployed" as the SHA and
FocusBoard's run history attributes every preview run to the PR branch and sha, but the
logs that would prove it had expired), and that `workflow_run` plus an environment branch
rule behave as GitHub documents them. Neither can be exercised without a real deploy.

The lesson is the same one the loop-fired verifier taught about learnings: a gate that
is described but never exercised drifts from its description. So this change also adds
the first tests of the gates themselves, `tests/gate-hardening.sh` (168 assertions; of the first 90, 41
which fail against the code before this change), run by a `gate-tests` CI job.

## Reference implementation

**ProveIt** (`~/code/proveit`) is the proving ground — it already runs the docs-sync gate, cost hooks, and dynamic workflows. V4 generalizes what proved out there.

See `docs/plans/2026-06-08-shipit-v4-architecture.md` for the full plan.
