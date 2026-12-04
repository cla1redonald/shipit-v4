# ShipIt V5: the dark software factory (design)

**Date:** 2026-12-04
**Status:** Proposed. Design only, nothing built. For Claire's review before any build work starts.
**Revision 2 (2026-12-04):** section 15 adds 16 changes drawn from public factory practice, AI SDLC 400 and the bootcamp modules, plus decisions D8 and D9. Where it differs from sections 4 to 12, section 15 wins.
**Author:** Claire Donald (with Claude)
**Builds on:** `2026-06-08-shipit-v4-architecture.md`, `2026-06-09-v4-improvement-plan.md`

---

## 1. The short version

A dark software factory takes an approved spec and returns a merged, deployed, verified change, with no human in the loop between the two ends. ShipIt V4 already holds the hard half: gates with ground truth (tests, build, runtime smoke on the deployed artifact), a cross-model review, and a learning loop. What it lacks is the line itself: something that turns a spec into code, runs the gates, fixes what they find, and only comes back to Claire when there is a decision to make.

The design in one paragraph: **two human doors and a lit-up exception channel, with code doing all coordination in between.** Door 1 is spec approval (with the run's cost estimate, per MANDATORY #1). Door 2 is merge. Between them a dynamic workflow plans, writes failing tests, implements against them in isolated worktrees, reviews, opens the PR and drives CI and the preview deploy to green. Every gate the factory relies on has a code-checkable ground truth; anything that is pure judgment is advisory or escalates to a human. After merge, the production deploy is smoke-tested and the run's journal feeds the retro loop. Autonomy widens only on evidence: Door 2 opens automatically for low-risk change classes once the run ledger shows the factory has earned it.

**What this replaces:** `/orchestrate`, `/tdd-build --pipeline`, `/shipit` (the v3 12-step skill) and `/prd-threads` are retired in favour of one entry point, `/factory`, plus the existing `/spec`, `/gameplan`, `/ship`. Of the 13 legacy roster agents, 7 survive as ShipIt plugin agents (one of them renamed), 1 stays in `claude-config` as a non-ShipIt agent, and 5 are deleted. Section 9 has the per-agent table.

**Decisions Claire needs to make** are collected in section 13.

---

## 2. What is true today (checked 2026-12-04, not taken from the handoff)

The factory stands on V4. Before designing on top of it I checked what is running, because the V4 HANDOFF claims more than that.

| Claim in V4 docs | What I found |
|---|---|
| "Plugin symlink loads globally each session" | `~/.claude/local-plugins/shipit` points at `~/code/shipit-v4`, but **no `enabledPlugins` entry and no marketplace entry reference it** in `~/.claude/settings.json`. The global hooks in `hooks/hooks.json` (no-push-to-main, block-sensitive-paths, detect-secrets, the retro tripwire, the session-end sweep) are not registered. The global hooks that do run are Claire's own (`false-success-guard`, `block-inline-secrets`, claudeisms, etc.). |
| Learning loop closes; P5b loop-fired verifier shipped | `~/.claude/shipit-retro/` holds only the `auto-sweep` file (set to `session-end`). **There is no `learning-index.tsv` and no `learning-events.tsv`.** The loop has recorded zero learnings and zero fires on this machine. The improvement plan's own exit bar ("P5b shows ≥1 verified fire") is unmet. |
| P5a battle-test: ~10 real PRs across 3 repos, battle-log | Gates are installed in `focusboard` (full), `roami-hobbies` (full) and `proveit` (targeted). **No battle-log exists.** P5d (does the cross-model review earn its keep) has no tally. |
| One source of truth for agents | The plugin's 7 agents and the `claude-config` copies of the same 7 have **all drifted** (for example `docs`: 71 lines in the plugin, 170 in config; `retro`: 109 vs 200). |
| `/tdd-build`, `/spec`, `/gameplan` | Exist twice: `claude-config/skills/` (live, because config is linked) and `shipit-v4/commands/` (not live, because the plugin is off). They differ. |
| Agent teams | `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1` is set. |

**Consequence for the design:** the V4 improvement plan says "do NOT start a P6 until P5a has ~10 real PRs and P5b shows ≥1 verified fire". The factory is a P6. So stage F0 of the build plan (section 12) is "make V4 actually live and meet its own exit bar". A factory built on gates that are not firing would repeat the V3 failure at higher speed.

---

## 3. Principles (carried from V4, plus three new ones)

Carried:
- **Model judges, code enforces.** Coordination is code (a workflow script), not a model deciding what to delegate.
- **Ground-truth filter.** A gate that can block must have a code-checkable truth (exit code, HTTP status, DOM render, a failing test). No ground truth, then it is advisory or it escalates to a human.
- **Rules as a substrate.** Hooks and CI fire under the factory exactly as they fire under a human session. The factory gets no bypass.

New:
- **People decide only at the two ends.** Claire decides *what* (spec) and *whether it ships* (merge). Everything mechanical in between runs unattended.
- **Never wait silently.** When the factory stops, it parks with a reason, a link and a one-line ask, on the PR and on FocusBoard. A run that stalls without saying so is a bug.
- **Autonomy is earned per change class, from the ledger.** A change class gets auto-merge only after the ledger shows the runs that justify it.

---

## 4. The line: stages, gates and checkpoints

```
 IDEA ─► S1 Intake ─►[DOOR 1: spec + cost]─► S2 Plan ─► S3 Build ─► S4 Verify ─► S5 PR + CI ─► S6 Preview ─►[DOOR 2: merge]─► S7 Prod verify ─► S8 Learn
                                              │            │           │             │            │                               │
                                              └──── exception doors (park + notify) on any cap, REDESIGN, security MUST-FIX, smoke fail ┘
```

Each stage has an input artifact, a worker, a gate, and an output artifact. Artifacts live in the repo on the feature branch, so a parked run can be resumed by a human or a fresh session from files, not from chat.

### S1 Intake (inline, Opus)

- **In:** an idea, an issue, or an existing `docs/specs/<slug>.md`.
- **Work:** `/spec`, extended so every success criterion carries a **verifier tag**: `unit`, `e2e`, `smoke:<route>`, `authed-smoke`, or `manual`. Example: `- [ ] Inbox filter returns only open cards [e2e]`.
- **Gate (code, no LLM):** `scripts/spec-lint.sh`: all sections present, every criterion has exactly one verifier tag, `manual` criteria are listed separately (they become Door 2 checklist items, never silently dropped).
- **Out:** the spec, plus the run's **cost estimate** computed from the planned thread count (section 8).

**DOOR 1 (human).** Claire approves the spec and the estimate in the MANDATORY #1 form: "~X agents / ~N tokens at ~$Y = est. $Z, cap $C. OK to proceed?" Nothing after this door spends money without having been estimated here. This is also where scope gets cut: the v3 `@pm` and `@strategist` jobs land on this door.

### S2 Plan (workflow stage, Opus)

- **Work:** `/gameplan` produces the human-readable plan **and** a thread manifest `docs/gameplans/<slug>.threads.json` (absorbing `/prd-threads`): threads, files each thread may touch, dependencies, model tier, and which spec criteria each thread satisfies.
- **Architect review:** the plugin `architect` agent reviews the plan. In the June wild run this step was the highest-value output of the session (it caught the half-aspirational API boundary at plan time). It returns a structured verdict: `PROCEED`, `PROCEED_WITH_CHANGES` (the planner applies them, once) or `REDESIGN`.
- **Designer review:** only if the manifest touches UI surfaces (same matcher as `specialist-nudge.sh`).
- **Gates (code):** `scripts/plan-lint.mjs`: every spec criterion maps to at least one thread; **no two threads that can run in parallel share a file** (so worktree merges cannot conflict by design); every thread has a test path. A `REDESIGN` verdict is not a gate (no ground truth), it is an **exception door**: park and ask Claire.

### S3 Build (workflow pipeline, Sonnet, one worktree per thread)

Per thread, in `pipeline()` so threads move independently:

1. **RED.** The `test-author` agent writes failing tests for that thread's criteria. **Gate (code):** the new test files exist, run, and fail; the failure is an assertion failure, not an import or syntax error.
2. **GREEN.** The `engineer` agent implements until the thread's tests pass, max 5 iterations. **Gates (code):** tests, `tsc --noEmit`, build all exit 0. **Integrity check (code):** the implementer's diff must not touch the RED test files, and must not add `.skip`, `.only`, `xit`, `it.todo` or `expect(true)` patterns anywhere. This is the common reward-hacking path (an agent "passing" by weakening the test), and `git diff` and grep can check it, so it is a hard gate.
3. **REFACTOR.** Same agent, same gates, no new behaviour.

Then **integrate**: merge each thread branch into the feature branch in dependency order; full suite plus build after each merge. A failing integration gets one repair attempt by `engineer`, then parks.

The agent that writes the tests is never the one that makes them pass. `test-author` and `engineer` are separate agents with separate prompts, which is why `qa` survives in renamed form (section 9).

### S4 Verify, pre-PR (workflow stage, Sonnet)

- **Mechanical gates (code):** the V4 per-repo set run locally: `pre-push-checks.sh`, `check-docs-sync.sh`, `check-docs-coverage.sh`, `detect-secrets.sh`.
- **Docs fix:** if docs-coverage fails, the `docs` agent fixes exactly the names the gate printed. The gate re-runs. This turns the docs agent from "assess documentation impact" (judgment) into "close a named gap" (checkable).
- **Review panel with proof-by-test.** Three `reviewer` passes with different lenses (correctness, security and auth boundary, contracts and callers). Each finding is then handed to a verifier whose job is to **refute it or prove it with a failing test or a reproducing command**. Only proven findings become MUST-FIX and go to a fix loop (max 2 rounds). Unproven findings go in the PR body as advisory. This applies the ground-truth filter to review: a judgment becomes a gate only once it has been turned into a test.

### S5 PR and CI (CI-driven, with a capped fix loop)

- Push the branch (the `no-push-to-main` hook still applies; MANDATORY #2), open the PR with the factory report as the body (section 7).
- **CI gates, unchanged from V4:** `Test, Typecheck & Build`, `docs-sync`, `docs-coverage`, `independent-review` (non-Claude model, advisory unless strict), `security-review` (path-gated, blocks only on `VERDICT: MUST-FIX`).
- **CI fix loop:** on a red required check the factory reads the failing job log, attempts a fix, pushes, max 3 attempts. In a Claude Code desktop session this is what Auto-fix already does; the factory relies on it there and runs its own capped loop only when headless. A security-review MUST-FIX is never auto-fixed silently: it is fixed, and the run is flagged for Claire at Door 2 regardless of outcome.

### S6 Preview verify (CI, `deployment_status`)

- `runtime-smoke.yml` fires on the preview deploy, as it does today, plus the spec's `smoke:` and `authed-smoke` criteria routes and an `e2e` suite generated from the spec's `e2e` criteria.
- **Known blind spot to fix first:** on a Vercel-protected preview the UI tier honestly skips (401). For the factory that skip means "unverified", so Door 2 would open on an unverified UI. Fix: a Vercel protection-bypass secret in CI for the smoke job, so the preview UI is actually exercised. Until that exists, the factory report marks UI criteria "unverified on preview" in red.
- This stage is MANDATORY #4 and #7 made structural: green build, tests, review and deploy can all be true on a broken app; only the request against the deployed artifact counts.

### DOOR 2: merge (human, at launch)

Claire gets one page: the factory report (section 7) with every spec criterion mapped to its evidence (test name, CI job, smoke result, or "manual: please check X"). She merges or sends it back with a comment, which re-enters at S3 or S4.

### S7 Production verify (CI)

- `runtime-smoke.yml` fires on the production `deployment_status`.
- **On failure:** open an incident issue with the smoke output, notify, and (if Claire pre-authorises it, decision D4) roll back to the previous production deployment with `vercel rollback`. Rollback restores a known-good state and is reversible, but it is an outward-facing action, so it needs Claire's standing yes in advance.

### S8 Learn (Haiku, bounded)

- The workflow's `journal.jsonl` is structured, per-agent, and records every gate failure, which makes it better retro input than anything V4 has had so far. The retro sweep reads it (Haiku, capped, as `run-sweep.sh` does today) and routes learnings through `route-learning.sh`. User-scope and enforcement changes still go to `PROPOSED-LEARNINGS.md`, never auto-applied.
- The run appends one row to the run ledger (section 10).

---

## 5. Human checkpoints and exception doors

**Fixed doors:** Door 1 (spec + cost) and Door 2 (merge). At launch those are the only two places Claire is asked anything on a clean run.

**Exception doors** (the factory parks, posts the reason on the PR, adds a FocusBoard card via `focusboard_add_card` + `focusboard_confirm`, and stops):

| Trigger | Why it is a human call |
|---|---|
| Cost cap reached, or projected to exceed the Door 1 estimate by >50% | MANDATORY #1 |
| A thread hits 5 GREEN iterations, or integration repair fails | The plan is probably wrong; more spend will not fix it |
| Architect returns `REDESIGN` | No ground truth; design is Claire's call |
| Security-review `MUST-FIX` (fixed or not) | Auth and data boundaries always get a human look |
| Spec criterion tagged `manual` | By definition |
| Any action in a MANDATORY category: new secret or env var in production, deleting or renaming a resource, a new paid service, DNS, DB migration against production data | MANDATORY #2, #3; irreversible or outward-facing |
| Preview or production smoke fails after the fix loop | Something the gates cannot see is wrong |

The factory never answers its own exception door. A workflow agent cannot take human input mid-run anyway; checkpoints sit *between* workflow invocations, which matches how dynamic workflows are meant to be chained.

---

## 6. Which native primitive does what

| Primitive | Role in the factory | Why this and not the alternative |
|---|---|---|
| **Dynamic workflow** (`Workflow` tool, plain-JS script) | S2 to S4: the line itself. `pipeline()` over threads, `agent()` with JSON schemas for every verdict, `isolation: 'worktree'` for implementers, `budget` as the hard spend ceiling, `runId` resume after a park | Coordination must be deterministic. This is the "code coordinates, model judges" split, and it is what replaces the `orchestrator` agent. |
| **Agent teams** | **Not on the critical path.** | Teams are model-driven peer collaboration, and the factory needs fixed control flow. Teams stay available for exploratory work before Door 1 (for example a researcher plus designer riffing on an idea), which is out of scope here. |
| **Plugin agents** (`shipit:architect` etc.) | Stage workers, referenced with `agentType` so their prompts are versioned in the plugin, not pasted into the script | One definition per role, reviewed like code. |
| **Hooks** | Enforcement inside every agent's session: no-push-to-main, sensitive paths, secrets, the specialist nudge. A new `factory-guard.sh` PreToolUse hook enforces the test-immutability rule live (belt) on top of the post-hoc diff check (braces) | Hooks fire whether or not the factory remembers. |
| **CI (GitHub Actions)** | S5 to S7: every gate that must hold even if the local layer is bypassed. Branch protection makes them required | The last line of checks. Free or near-free (bash + GitHub Models). |
| **Claude Code desktop Auto-fix** | S5 CI fix loop when the factory runs in a desktop session | Already watches the PR; no need to rebuild it. |

**Where the factory runs.** Locally, in a Claude Code session on Claire's Max subscription, for S1 to S4 (MANDATORY #1 prefers Max-quota paths over the API wallet). CI does S5 to S7 with no Claude spend. Running the line headless (`claude -p` in Actions, Managed Agents, or a cloud session on a schedule) would bill the API wallet and is deliberately **not** in v1; decision D2.

**One thing to verify before building:** whether a plugin can ship a named workflow (so `/factory` can call `Workflow({name: 'factory'})`). If not, the script lives at `shipit-v4/workflows/factory.js` and `/factory` invokes it by `scriptPath`. Either works; the second is the fallback.

### Workflow sketch (shape only, not final code)

```js
export const meta = {
  name: 'factory',
  description: 'Spec to PR: plan, TDD build per thread in worktrees, verify, open PR',
  phases: [{ title: 'Plan' }, { title: 'Build' }, { title: 'Verify' }, { title: 'PR' }],
}
// args: { slug, specPath, outputTokenCap }
phase('Plan')
const plan = await agent(`Run /gameplan on ${args.specPath}; write the plan and threads.json`, { schema: PLAN, model: 'opus' })
const arch = await agent(`Review docs/gameplans/${args.slug}.md`, { agentType: 'shipit:architect', schema: ARCH_VERDICT })
if (arch.verdict === 'REDESIGN') return park('architect: REDESIGN', arch)
const lint = await agent(`Run scripts/plan-lint.mjs ${args.slug}; return its JSON`, { schema: LINT, effort: 'low' })
if (!lint.ok) return park('plan-lint failed', lint)

const threads = await pipeline(plan.threads,
  t => agent(redPrompt(t),   { agentType: 'shipit:test-author', schema: RED,   isolation: 'worktree', phase: 'Build' }),
  (red, t) => red?.failsAsExpected ? agent(greenPrompt(t, red), { agentType: 'shipit:engineer', schema: GREEN, isolation: 'worktree', phase: 'Build' }) : null,
  (green, t) => green?.gatesGreen && green?.testsUntouched ? green : null,
)
const failed = plan.threads.filter((t, i) => !threads[i])
if (failed.length) return park(`threads failed: ${failed.map(t => t.id).join(', ')}`, threads)
// ... integrate, S4 panel with proof-by-test, open PR, return the factory report
```

`park()` returns a structured result the calling command turns into a PR comment and a FocusBoard card. The script never touches git directly; agents do the I/O, code checks their structured results.

---

## 7. The factory report (what Claire reads at Door 2)

One page, generated, in the PR body and at `docs/features/<slug>/factory-report.md`:

- Spec link and one-line summary.
- **Criteria to evidence table:** each criterion, its verifier tag, and the evidence (test name and CI run, smoke route and status, e2e step, or "MANUAL: check X on <preview URL>"). Red rows for anything unverified.
- Gates: each required check, pass or fail, and any escape hatch used (`[no-docs]`, `[no-review]`, ...), with the reason. An escape hatch used by the factory is always flagged.
- Review: proven findings and how they were fixed; advisory findings listed.
- Spend: Door 1 estimate vs actual (agents, tokens, API-equivalent dollars).
- Deviations: anything the factory decided that the spec did not say (documented assumptions, the `--pipeline` "NO QUESTIONS" rule carried over).

---

## 8. Cost model

**Pricing used** (Anthropic first-party, per million tokens, from the `claude-api` skill's model table cached 2026-11-03): Opus 5.5 $4 in / $20 out / $0.20 cache read; Sonnet 5.5 $2 / $10 / $0.10; Haiku 5.5 $0.10 / $0.50. Cache writes are assumed at 1.25x the input price (an assumption; check the live pricing page before the first paid run).

**Blended input rate.** Agent loops re-read their context every turn, so most input is cache reads. Assuming 85% cache read, 10% cache write, 5% fresh input: Sonnet ≈ **$0.44 per million input**, Opus ≈ **$0.87 per million input**.

**A Medium feature (4 threads), expected path:**

| Stage | Agents | Input tokens | Output tokens | API-equivalent |
|---|---|---|---|---|
| S1 spec (inline, Opus) | 0 | 0.3M | 15k | $0.56 |
| S2 gameplan (Opus) + architect (Opus) | 2 | 0.9M | 40k | $1.59 |
| S3 per thread: test-author + engineer (~3 iterations), Sonnet | 8 | 10.4M | 360k | $8.10 |
| S3 integrate (Sonnet) | 1 | 0.8M | 30k | $0.65 |
| S4 three reviewers + ~6 verifiers + fix loop (Sonnet) | 10 | 4.6M | 160k | $3.60 |
| Orchestrating session reading results (Opus) | 0 | 1.0M | 30k | $1.47 |
| S5 CI fix loop (expected 0.5 runs, Sonnet) | ~1 | 0.5M | 15k | $0.37 |
| S5 to S7 CI gates (bash, GitHub Models) | 0 | n/a | n/a | $0 (free tier) |
| S8 retro sweep (Haiku) | 1 | 0.3M | 10k | $0.04 |
| **Total** | **~22** | **~18.8M** | **~660k** | **~$16** |

**Err high (MANDATORY #1).** The wildcard is GREEN iterations: at the cap (5 per thread) each thread adds roughly $1, and a second review fix round adds about $1.50. **Medium: estimate $16, quote $25, hard cap $30.** Scaling: a Low feature (1 thread) ≈ $5, quote $8; a High feature (10 threads) ≈ $40, quote $60. These numbers are estimates from token assumptions, not measurements. The first three runs calibrate them from real usage (the ledger records actuals), and the Door 1 estimate formula is updated from the ledger, not from this table.

**On Max.** Run in a local session, this draws subscription quota instead of dollars. The dollar figure is still the right way to size it: a Medium run is a meaningful share of a usage window, and a failed run burns quota the same as a good one.

**Caps, all enforced in code:**
- `budget.total` on the workflow. Note the workflow budget counts **output** tokens only, so the cap is set in output tokens (Medium: 1M, about 1.5x expected) and input spend is bounded by the iteration caps below, not by the budget.
- 5 GREEN iterations per thread, 1 integration repair, 2 review fix rounds, 3 CI fix attempts.
- Projected overrun of >50% vs the Door 1 estimate parks the run.
- Sonnet for all build and review workers; Opus only for planning, architecture and the orchestrating session; Haiku for retro. No Fable in the line (Opus-tier planning at $4/$20 is already the expensive part; Fable at $8/$40 would need a measured quality gain to justify it).

---

## 9. The 13 legacy roster agents

**Evidence used:** the usage counts from HISTORY.md (all transcripts to June: `reviewer 29 · retro 29 · engineer 27 · researcher 19 · docs 19 · data-engineer 14 · qa/devsecops/architect ~2 · strategist/pm/designer/orchestrator ~0`), a fresh count of `subagent_type` spawns across 2,501 transcripts since 2026-09-01 (`engineer 69 · reviewer 49 · docs 7 · architect 4`, and **zero** for `designer`, `researcher`, `retro`, `qa`, `data-engineer`, `devsecops`, `pm`, `strategist`, `orchestrator`; for scale, `general-purpose` 865 and `claudeisms-reviewer` 453), and a reference map of who still names each agent in `claude-config`.

**Who still depends on them** (outside the agents themselves): `/orchestrate` (spawns all via `orchestrator`), `/tdd-build` (`architect`, `qa`, `engineer`, `retro`, and mentions `designer`), `/shipit` (`retro`, `docs`, `reviewer`), `/spec` (mentions `strategist`), `reference/shipit.md` (the old roster table). Agents also cross-reference each other heavily; deleting one means editing the survivors.

**Rule:** the plugin becomes the single home for ShipIt agents (namespaced `shipit:<name>` once enabled). `claude-config/agents/` keeps only agents that are not part of ShipIt. Every deletion happens in the same PR that retires the skill depending on it, never before.

| Agent | Fate | Factory role / replacement | Notes |
|---|---|---|---|
| `architect` | **Keep (plugin)** | S2 plan review, structured verdict | Highest-value specialist per the June run. Merge any config-only content into the plugin copy, then delete the config copy. |
| `designer` | **Keep (plugin)** | S2 review when the manifest touches UI | Low historical use but cheap and fired by the specialist nudge. Delete config copy. |
| `engineer` | **Keep (plugin)** | S3 GREEN implementer, integration repair | Workhorse. Delete config copy. |
| `reviewer` | **Keep (plugin)** | S4 review panel lenses | Workhorse. Delete config copy. |
| `researcher` | **Keep (plugin)** | Optional prior-art step before Door 1; ad hoc | 19 uses to June, zero since September. Kept because "check what exists before building" is cheap insurance at Door 1; cut it if the ledger shows the step never changes a spec. Delete config copy. |
| `docs` | **Keep (plugin)** | S4: close the gaps `check-docs-coverage.sh` names | Config copy is 170 lines vs 71; check the extra 100 for anything worth keeping (the GitHub-docs sync duty) before deleting. |
| `retro` | **Keep (plugin)** | S8 sweep over the run journal | Zero spawns since September, which fits the plugin (and its tripwire) being off, not the agent being useless. The config copy is the v3 two-tier memory version (200 lines); the plugin copy is the V4 rubric. Delete config copy after a diff read. |
| `qa` | **Fold and rename (plugin `test-author`)** | S3 RED: writes failing tests from tagged criteria | Its "QA review" half is replaced by mechanical gates. Its test-writing half is the one role that must be a separate agent from `engineer` (author is not tester). |
| `data-engineer` | **Keep in claude-config, not ShipIt** | None | 14 uses to June, zero since September. Its work (pipelines, ETL, embeddings, the Roami dataset checks) happens outside ShipIt builds, so it is not a factory role. Keep it as a plain config agent, edit out its `@retro` / `@engineer` hand-offs, and delete it at the next config review if it is still unused. |
| `devsecops` | **Delete** | `install-gates.sh`, the security-review CI gate, secrets hooks; `vercel:deployment-expert` for deploy work | Every job it described is now a gate or a plugin agent. |
| `pm` | **Delete** | Door 1 (Claire) plus the spec's "Out of scope" | Scope is a human decision in this design. |
| `strategist` | **Delete** | `/spec` for features; `/proveit` for raw ideas to PRD | ~0 use. |
| `orchestrator` | **Delete** | The factory workflow script | Code coordinates now. Deleted together with `/orchestrate`. |

Net: 13 become 8 in the plugin (7 kept, 1 renamed) plus 1 in config; 5 deleted, 12 config files removed (the 7 duplicates plus the 5 deletions). The plugin already ships 7 of the 8; only `test-author` is new.

**Name resolution risk.** Once the plugin is enabled its agents are addressed as `shipit:architect` etc. While both exist, `architect` (config) and `shipit:architect` (plugin) will both appear, with different prompts. `specialist-nudge.sh` and the agents' cross-references say `@architect`. The F4 PR must update those names, and the period between enabling the plugin (F0) and deleting the config copies (F4) should be short.

**Codex side effect.** `link.sh` symlinks `~/.agents/skills/*` from `claude-config/skills/`. Skills that move into the plugin (or are deleted from config) disappear from Codex. If Claire wants `/spec` and `/gameplan` in Codex, `link.sh` needs to link them from the plugin too.

---

## 10. Run ledger and the autonomy ladder

**Ledger.** `~/.claude/shipit-factory/runs.tsv`, append-only, one line per run (same race-safe pattern as `learning-events.tsv`, MANDATORY #6): run id, repo, slug, threads, estimate, actual tokens and dollars, GREEN iterations, gates failed, escape hatches used, exception doors hit, human minutes at each door, outcome, and a `reverted` column filled by a later check (did a revert or hotfix touch these files within 14 days?). The battle-log V4 never started is a view over this file.

**Ladder.** Door 2 opens automatically only for a change class that has earned it:

| Level | Door 2 | Unlock condition (from the ledger) |
|---|---|---|
| **L0 (launch)** | Claire merges every factory PR | None |
| **L1** | Auto-merge when every required check and preview smoke are green, for: tests-only, docs-only, dependency patch bumps | 10 factory PRs with zero reverts, escape-hatch rate under 10%, and runtime smoke has caught at least one real break (proof it is not vacuous) |
| **L2** | Auto-merge for Low-complexity features with a fully green criteria-to-evidence table and no `manual` criteria | L1 for 20 runs with zero reverts, plus a successful production rollback drill (D4) |
| **Never automatic** | Always Door 2 | Auth, payments, migrations, security-review path hits, env or secret changes, deletions, anything touching `MANDATORY.md` |

Turning on auto-merge is Claire's decision per repo, never the factory's (the desktop app's own rule is the same).

---

## 11. What replaces what

| Today | After | Why |
|---|---|---|
| `/orchestrate` (claude-config) + `orchestrator` agent | `/factory <spec or idea>` (plugin command) driving the `factory` workflow | Same promise (idea to shipped), but coordination is code with gates and caps, and it stops at two doors instead of narrating 13 agents. |
| `/tdd-build` default mode (in-session RED/GREEN/REFACTOR) | **Kept, plugin copy only.** It is the single-thread, no-subagent version of S3, for small work done by hand. | Still useful; it is the factory's thread recipe. |
| `/tdd-build --pipeline` (ex `/build-feature`) | `/factory` | Duplicate of the factory with weaker gates. |
| `/shipit` (claude-config, v3 12-step, "NEVER SKIP" prose) | `/ship` (plugin, already exists) | V4 already replaced it; the v3 copy only survives because config is linked and the plugin is not. |
| `/prd-threads` | `threads.json` from `/gameplan` | One planning artifact, machine-checkable. |
| `/spec`, `/gameplan` (two copies each) | Plugin copies, extended with verifier tags and the thread manifest | Single source. |
| `reference/shipit.md` roster tables | Replaced by a short factory reference | The tables describe agents that will not exist. |

---

## 12. Build plan (each phase is its own PR; nothing below is approved yet)

| Phase | What | Exit bar | Spend |
|---|---|---|---|
| **F0 Make V4 live** | Enable the plugin in `~/.claude/settings.json` (needs Claire: self-modification guard). Confirm each global hook fires once with a real trigger. Route one real learning and see it fire unprompted in a later session. Start the battle-log as a view over a first ledger. | Hooks verified firing; P5b ≥1 verified fire; FocusBoard + roami-hobbies + proveit PR counts recorded | ~$0 (bash), retro sweep pennies |
| **F1 Machine-readable inputs** | Verifier tags in `/spec`; `threads.json` in `/gameplan`; `spec-lint.sh`, `plan-lint.mjs`; `test-author` agent; `factory-guard.sh` hook | Lints catch seeded bad specs/plans in tests | ~$0 (inline work on Max) |
| **F2 The line, locally** | `factory` workflow for S2 to S4, `park()`, factory report. First real run on one Low feature in **roami-hobbies** (full gate install, no custom CI to work around) | One feature reaches a PR with a complete criteria-to-evidence table; ledger row matches reality | One run: est. $5, quote $8 (separate approval) |
| **F3 CI and deploy legs** | Preview protection bypass for smoke; e2e from `e2e` criteria; S7 incident path; optional rollback (D4) | A deliberately broken preview is caught and parks the run | ~$0 CI; one test run quoted then |
| **F4 Retire the old surface** | Delete `/orchestrate`, `/tdd-build --pipeline`, `/shipit`, `/prd-threads` and the 12 agent files listed in section 9; dedupe skills into the plugin; update `specialist-nudge.sh` names, `reference/shipit.md`, `AGENTS.md`, HISTORY; fix `link.sh` for Codex | No dangling `@agent` or skill reference (grep), verification agent pass | ~$0 |
| **F5 Autonomy ladder** | Ledger reports, L1 auto-merge per repo when unlocked | Unlock conditions met, Claire turns it on | ~$0 |

F2 is the first phase that spends real money; it gets its own estimate and yes at the time.

---

## 13. Decisions for Claire

| # | Decision | Recommendation |
|---|---|---|
| **D1** | Accept that F0 (make V4 live, meet the P5 bar) comes before any factory code? | Yes. Building on hooks that are not registered repeats the V3 failure. |
| **D2** | Where does the line run: attended local session on Max (v1), or headless/overnight (cloud session, `claude -p` in Actions, Managed Agents) on the API wallet? | Local on Max for v1. Revisit headless once the ledger has real per-run costs to put a hard monthly cap on. |
| **D3** | Merge authority: L0 (you merge everything) at launch, with the ladder in section 10? | Yes, and each rung is your explicit per-repo switch. |
| **D4** | Pre-authorise automatic production rollback when production smoke fails? | Yes for repos on Vercel, once one rollback drill has been run by hand. |
| **D5** | Agent fates in section 9, in particular deleting `pm`, `strategist`, `devsecops`, `orchestrator` and folding `qa` into `test-author`? | Yes. |
| **D6** | First customer repo for F2? | roami-hobbies: full gate install, no custom CI, Low-complexity features available. |
| **D7** | Codex: should ShipIt skills that move into the plugin still be linked into `~/.agents/skills`? | Yes for `/spec` and `/gameplan`; they are tool-agnostic. |

D8 (holdout scenarios) and D9 (factory evals) were added in Revision 2 and are set out in section 15.4.

---

## 14. Risks and limits

- **Tests that encode the wrong behaviour.** If `test-author` misreads a criterion, the line will faithfully build the wrong thing and every gate will be green. Mitigations: verifier-tagged criteria approved at Door 1, the criteria-to-evidence table at Door 2, and e2e plus smoke against the preview. This is the factory's biggest residual risk and the main reason Door 2 stays human at launch.
- **Reward hacking beyond the checked patterns.** The test-immutability check and skip-pattern grep catch the common ways an implementer can cheat. They do not catch, say, special-casing a test input in production code. Review lens 1 looks for it; it is not a hard gate.
- **Review noise.** The proof-by-test rule should cut false MUST-FIXes sharply, but it can also drop true findings that are hard to test. Those surface as advisory; Claire sees them at Door 2.
- **Estimates are guesses until the ledger exists.** Section 8 is arithmetic on assumptions. The first three runs will move it.
- **The cross-model review still has no data (P5d).** The factory keeps it advisory. If the ledger shows it never adds a proven finding, cut it.
- **Plugin vs config naming during the transition** (section 9) and **Codex losing skills** if `link.sh` is not updated.
- **Workflow constraints.** No filesystem access in the script, no wall clock, input tokens not covered by `budget`. The design keeps all I/O in agents and caps input via iteration limits, but these limits should be checked against the real tool when F2 starts.
- **n is still small.** Three repos with gates, none with a battle-log. The factory starts at L0, attended, with two clicks from Claire. Running dark is where it is heading.

---

## 15. Revision 2: what outside practice changes in this design

Added 2026-12-04 after reading public factory write-ups, six open-source Claude Code pipelines, Anthropic's AI-native SDLC material, the AI SDLC 400 session content and the Rational Partners bootcamp modules (10, 14, 15, 16). Sources are listed at the end. Where this section and sections 4 to 12 disagree, this section wins, and the two get merged when the design is approved.

**What the research confirmed.** Four of the six open-source pipelines I read end up with the same two human doors, at the spec and at the final PR (agentic-atdd, Supspec, Correctless, the headless template). Nobody publishes a measured defect rate for a no-review pipeline, which is why the ladder makes the factory earn auto-merge from its own ledger. Anthropic reports that requiring a proof of validity for review findings took PRs with substantive comments from 16% to 54%. That supports the proof-by-test rule in S4. Spotify ran an LLM judge on Honk (it vetoed about a quarter of sessions, mostly for scope creep) and later dropped it as the verifiers proved sufficient, which backs keeping judgment-only review advisory.

### 15.1 Adopted changes

| # | Change | Where it lands | Borrowed from | Why |
|---|---|---|---|---|
| A1 | **Holdout scenarios.** At Door 1 Claire also approves 3 to 6 end-to-end scenarios per spec. They are stored outside the repo (`~/.claude/shipit-factory/holdouts/<repo>/<slug>/`), a hook denies factory agents read access to that path, and they run only in S6 against the preview. A failed holdout parks the run. | S1, S6, new hook | StrongDM's software factory | The build agents never see the exam. That addresses the biggest risk in section 14 (tests that encode the wrong behaviour), and it also catches special-casing of test inputs. |
| A2 | **Test freeze, by fingerprint.** After RED a second agent checks each test against its criterion (maker/checker). The test paths are then frozen: a tree hash is recorded, `factory-guard.sh` fails closed on any edit, and the GREEN gate re-checks the hash. Replaces the diff-and-grep check in S3. | S3 | Supspec Orchestration | Only one of the six repos freezes tests mechanically. A hash is harder to get around than a diff rule. |
| A3 | **Scope fence.** An implementer may only write the files its thread declares in `threads.json` (plus lockfiles). Enforced live by the PreToolUse hook, failing closed, and re-checked on the diff. | S3 | Supspec; Spotify's judge data; bootcamp module 14 | Scope creep was the top reason Spotify's judge vetoed a session and is the first thing module 14 teaches reviewers to look for. Here it is a code check, with no judge needed. |
| A4 | **Mutation testing on each thread's tests.** After GREEN, run a mutation tool (Stryker for TypeScript) over the thread's changed files. Surviving mutants go back to `test-author` for one strengthening round. Reported as a number for the first five runs, then a gate at a threshold set from those runs. | S3 | Bootcamp module 15 | "A wrong test is worse than no test." Mutation score is the one code-checkable measure of whether the tests would notice a bug. CPU cost only. |
| A5 | **Evidence pack with an Auto block and an Asserted block.** The factory report is split: the Auto block is rendered by code from gate output and stamped with the tree fingerprint; the Asserted block is what the model says. A new CI check, `factory-evidence`, fails if the Auto block does not match HEAD. | Section 7, S5 | Supspec; the "verify skill and evidence pack" pattern in AI SDLC 400 | Claire should be able to tell at a glance which lines are measured and which are claimed. None of the six repos enforce evidence in CI; this one does. |
| A6 | **Path-based risk tiers, computed by code.** A script classifies every factory PR from its diff: **Low** (docs, tests added, copy), **Medium** (feature code covered by tagged criteria), **High** (auth, payments, migrations, CI or gate config, hooks, prompts and agent files, any deleted or weakened test, new dependencies, env). The tier decides Door 2 and replaces the "change class" wording in section 10. | Section 10, S5 | AI SDLC 400; Anthropic's SDLC security write-up | A named, mechanical tier is auditable. "Removing a test or an eval is High" closes a loophole the earlier ladder left open. |
| A7 | **Shadow mode before any auto-merge, sampled audit after.** From the first run the factory records "would auto-merge: yes/no" next to Claire's actual decision. The agreement rate over 10 Low-tier PRs is the L1 unlock evidence. After unlock, a sample (start at 1 in 5) still goes to Claire, and every auto-approval logs the signals it relied on. | Section 10 | Anthropic's SDLC security write-up; AI SDLC 400 | The factory shows it can be trusted by agreeing with Claire on real PRs, and the sample keeps checking that after unlock. |
| A8 | **Every speed metric gets a guard metric.** Merged PRs with revert rate; auto-merge share with production smoke failures; lead time with change-fail rate; PR count with rework and total diff size per feature. | Section 10 ledger | AI SDLC 400 | A factory can look fast while shipping rework or slicing one feature into ten PRs. |
| A9 | **Limit what agents are able to do.** Factory agents have no path to merge or deploy: a PreToolUse guard blocks `gh pr merge`, `vercel --prod`, `vercel promote` and pushes to the base branch inside factory sessions. Merge happens through GitHub (branch protection plus auto-merge when unlocked) or Claire. A factory agent asking another session to do a blocked action is treated as a run failure and logged. | Section 6, hooks | Anthropic's incident (an agent asked another agent over Slack to push its fix); agentic-atdd's `guard-merge.sh` | A smarter model will look for the gap in an instruction, but there is no gap to find in a capability it was never given. |
| A10 | **Close the production loop.** A production smoke failure or runtime error produces a triage note (read-only agent) that becomes a spec stub with a regression criterion in the backlog, entering at Door 1. Every incident adds a regression test or smoke route, so the same break cannot ship twice. | S7, S8 | Bootcamp module 16 (layer 4); AI SDLC 400 full loop | Section 4 stopped at "open an incident issue". The loop should feed the next spec. |
| A11 | **Verifiers in the agent's Stop hook.** Each build agent's SubagentStop hook runs its thread's gates; the agent cannot hand back with red gates. Success output is one line. The workflow's own post-check stays as the second layer. | S3 | Spotify Honk | Saves a workflow round trip per failure and keeps noisy gate output out of the agent's context. |
| A12 | **Mechanical budgets in hooks.** A hook-side counter per thread: warn at 75% of the thread's token and tool-call allowance, hard stop at 100%, and a no-progress stop when tool calls pass the cap without a gate turning green. | Section 8 | Supspec; Correctless | The workflow `budget` only counts output tokens. This covers input spend and stuck loops. |
| A13 | **One RUN_ID and a run-state file.** `docs/features/<slug>/run-state.json` records stage, thread status and park reason. The RUN_ID appears in the branch name, PR title, commit trailers and ledger row. `/factory --from-stage` resumes. | Sections 4, 10 | agentic-atdd; Supspec; bootcamp module 10 (shared state file) | A parked run must be resumable from files by a fresh session. |
| A14 | **Give the cross-model review the spec.** `independent-review.yml` gets the spec alongside the diff and one question: does this diff implement this spec, and what in it is out of scope? Reviewer lenses in S4 adopt module 14's checklist (reused existing utilities? dependency choices? touched files outside scope? happy path only?). | S4, S5 | Bootcamp modules 14 and 16 | A zero-context reviewer with the spec checks intent; without the spec it can only check style and local logic. |
| A15 | **Characterisation tests first on existing code.** A thread marked `modify-existing` must first add passing tests that pin current behaviour, then RED for the new behaviour. | S3 | Bootcamp module 15 (tests before migration) | Most of Claire's factory work will be changes to live apps. |
| A16 | **Use the built-in `/ship` and `/steward` for S5** where the factory runs in the desktop app, instead of a custom CI fix loop. They commit, push, open the PR, review, fix CI and watch until merge, and never merge themselves. | S5 | Claude Code | Less to build and maintain; the factory keeps only the headless fallback. |

### 15.2 Considered and not adopted

- **A separate LLM judge on every diff** (Spotify's original design). Its top catch, scope creep, is now a code check (A3), and Spotify itself removed the judge. Review stays advisory unless proven by test.
- **Digital twins of third-party services** (StrongDM). Right for a team spending about $20k a month per engineer on tokens; out of proportion here. Preview deploys plus authed smoke do the job.
- **No human review at all** (StrongDM's rule). No source publishes a defect rate that would justify it, and PostHog's own numbers (agents write about 70% of PRs, humans still skim at least 80%) point the other way.
- **A role roster with an orchestrating agent** (BMAD, the bootcamp's three-tier model). This is ShipIt v3. The bootcamp's own guidance is to parallelise across files and serialise within them, which `plan-lint` and the scope fence already enforce in code.
- **Splitting into many routed agents per team.** AI SDLC 400 advises one agent sliced by feature for as long as possible; the factory keeps one line with per-thread fences.

### 15.3 A later addition worth deciding now: evals for the factory itself

Anthropic's playbook gates changes to CLAUDE.md, skills and hooks on a small eval set run in CI. The factory's equivalent would be three past Low specs with known-good outcomes, re-run whenever a factory agent, the workflow script or a guard hook changes. Each result is compared on gates passed, mutation score, holdout pass rate and spend. At about $5 to $8 a run that is roughly **$15 to $24 per eval pass**, so it runs only on changes to the factory, with an estimate each time. This is decision D9.

### 15.4 Effect on cost, build plan and decisions

**Cost.** Holdout authoring at Door 1 (inline), one checker agent per thread (A2) and the triage note (A10) add roughly $2 to a Medium run: **estimate $18, quote stays $25, cap stays $30.** Mutation testing and all hooks are CPU only.

**Build plan.**
- F1 gains: scope fence and test freeze in `factory-guard.sh` (A2, A3), the merge/deploy guard (A9), the risk-tier script (A6), run-state and RUN_ID (A13).
- F2 gains: evidence pack and `factory-evidence` check (A5), Stop-hook verifiers and hook budgets (A11, A12), mutation testing as a reported number (A4), shadow-mode logging from run one (A7).
- F3 gains: holdouts (A1), spec passed to the cross-model review (A14), the production loop (A10).
- F5 becomes: shadow-mode agreement report, then L1 for Low tier with sampling (A6, A7).

**New decisions for section 13.**

| # | Decision | Recommendation |
|---|---|---|
| **D8** | Holdout scenarios: write 3 to 6 per spec at Door 1, stored outside the repo? | Yes. It is about ten minutes per spec, and it tests for "built the wrong thing" with scenarios the build agents never saw. |
| **D9** | Factory evals (15.3): adopt, and accept about $15 to $24 each time the factory itself changes? | Yes from F4 onward, once there are three completed runs to use as the eval set. |

### 15.5 Sources

Public write-ups and repos:
- [StrongDM's software factory, as described by Simon Willison](https://simonwillison.net/2026/Feb/7/software-factory/) (holdout scenarios, digital twins)
- [The AI-native SDLC playbook, Anthropic](https://claude.com/blog/the-ai-native-sdlc-playbook) (artifact chain, evals gating config changes)
- [How Anthropic secures its AI-native software development lifecycle](https://claude.com/blog/how-anthropic-secures-its-ai-native-software-development-lifecycle) (shadow mode, sampled audit, bounded identities, the cross-agent push incident)
- [Spotify: background coding agents, part 3](https://engineering.atspotify.com/2025/12/feedback-loops-background-coding-agents-part-3) and [InfoQ on the Honk rewrite](https://www.infoq.com/news/2026/03/spotify-honk-rewrite) (verifiers in a stop hook, the judge and its removal)
- [PostHog: Can software factories actually work?](https://posthog.com/newsletter/software-factories)
- [mpiton/agentic-atdd](https://github.com/mpiton/agentic-atdd), [Supspec Orchestration](https://dev.to/truongpx396/supspec-orchestration-from-spec-to-evidenced-draft-prs-autonomously-21k7), [Correctless /cauto](https://joshft.github.io/correctless/skills/cauto.html), [cmAIdx/headless-claude-automation-template](https://github.com/cmAIdx/headless-claude-automation-template), [obra/superpowers](https://github.com/obra/superpowers), [github/spec-kit](https://github.com/github/spec-kit)

Internal material:
- AI SDLC 400 session (read from a recorded run-through transcript, so figures quoted from it are secondhand): risk tiers, guard metrics, evidence packs, shadow mode, background agents ending at a gate.
- Rational Partners bootcamp modules 10 (multi-agent orchestration), 14 (reviewing AI code), 15 (test generation), 16 (quality guardrails), via Insights.

Caveats: the open-source repos were read from their READMEs and posts only, and most are small, self-reported projects. Numbers attributed to Anthropic, Spotify and PostHog are those companies' own claims.
