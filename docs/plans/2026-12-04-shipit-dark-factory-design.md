# ShipIt V5: the dark software factory (design)

**Date:** 2026-12-04
**Status:** Proposed. Design only, nothing built. For Claire's review before any build work starts.
**Revision 2 (2026-12-04):** section 15 adds 16 changes drawn from public factory practice, AI SDLC 400 and the bootcamp modules, plus decisions D8 and D9. Where it differs from sections 4 to 12, section 15 wins.
**Revision 3 (2026-12-05):** section 16 records three independent reviews (architecture, adversarial, security). The shape of the line still holds, but the enforcement described in sections 4 to 15 does not hold as written, so section 16 wins where they differ. Decisions D8 to D13 are in 16.4.
**Revision 4 (2026-12-06):** section 17 records what changes after the gate fixes in v4.1.0 and the first three installs. Signed-in smoke checks now run on production only, so they cannot be evidence at Door 2. Section 17 wins where it differs from sections 4 to 16. Decision D14 is in 17.3.
**Revision 5 (2026-12-19):** section 18 records what Anthropic Academy's Developer Professional prep course changes. It names a permission mode, gives hook guards CI twins, lists candidates for the R1 spike, sets out a concrete eval harness and adds effort and cache to the cost model. Section 18 wins where it differs from sections 4 to 17. Decisions D15 to D17 are in 18.4. Section 18.5 moves the line to Managed Agents (D2 revised, approved 2026-12-19) and adds D18, a spike to run first.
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

**Err high (MANDATORY #1).** The wildcard is GREEN iterations: at the cap (5 per thread) each thread adds roughly $1, and a second review fix round adds about $1.50. **Medium: estimate $16, quote $25, hard cap $30.** Scaling: a Low feature (1 thread) ≈ $5, quote $8; a High feature (10 threads) ≈ $40, quote $60. These numbers are estimates built on token assumptions, and none of them has been measured. The first three runs calibrate them from real usage (the ledger records actuals), and the Door 1 estimate formula is updated from the ledger, not from this table.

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
| **D1** | Accept that F0 (make V4 live, meet the P5 bar) comes before any factory code? | Yes. Building on hooks that are not registered repeats the V3 failure. **Approved by Claire, 2026-12-05.** |
| **D2** | Where does the line run: attended local session on Max (v1), or headless/overnight (cloud session, `claude -p` in Actions, Managed Agents) on the API wallet? | Local on Max for v1. Revisit headless once the ledger has real per-run costs to put a hard monthly cap on. **Approved by Claire, 2026-12-05.** |
| **D3** | Merge authority: L0 (you merge everything) at launch, with the ladder in section 10? | Yes, and each rung is your explicit per-repo switch. **Approved by Claire, 2026-12-05.** |
| **D4** | Pre-authorise automatic production rollback when production smoke fails? | Yes for repos on Vercel, once one rollback drill has been run by hand. **Approved by Claire, 2026-12-05.** |
| **D5** | Agent fates in section 9, in particular deleting `pm`, `strategist`, `devsecops`, `orchestrator` and folding `qa` into `test-author`? | Yes. **Approved by Claire, 2026-12-05.** |
| **D6** | First customer repo for F2? | roami-hobbies: full gate install, no custom CI, Low-complexity features available. **Approved by Claire, 2026-12-05.** |
| **D7** | Codex: should ShipIt skills that move into the plugin still be linked into `~/.agents/skills`? | Yes for `/spec` and `/gameplan`; they are tool-agnostic. **Approved by Claire, 2026-12-05.** |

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

---

## 16. Revision 3: what three independent reviews change

Added 2026-12-05. Three agents read the design cold, each with the doc and the repo and without my conclusions: `architect` (15 findings), `devils-advocate` (12 findings, verdict "needs rework") and a security threat model run through `devsecops` (15 findings). I checked the repo claims they cited before accepting them. Where this section and sections 4 to 15 disagree, this section wins.

**The short version.** The shape of the line still holds, meaning the two doors, gates with ground truth and a ledger that earns autonomy. The enforcement does not hold as written, and all three reads found the same root cause for that. A PreToolUse hook is a string match inside the agent's own process, running as Claire, with her `gh` and `vercel` logins and every connector the session has. A hook like that can warn, but it cannot stop an agent that goes round it, and section 15 described several hooks as if they could. The design is not ready to build until the changes in 16.2 are in it.

### 16.1 What was checked in the repo and confirmed

| Claim | Where | Effect |
|---|---|---|
| `install-gates.sh --protect` sets no required status checks, zero required reviews and `enforce_admins=false` | `scripts/install-gates.sh:182-183` | Branch protection installed this way requires a PR and nothing else. |
| CI installs with `npm ci \|\| npm install` | `.github/workflows/ci.yml:36` | Lifecycle scripts run, and a lockfile problem falls back to an unlocked install. |
| The smoke job checks out the PR's commit, sources `gates/smoke.conf` from it and runs its commands with `bash -c` | `gates/ci-templates/runtime-smoke.yml:28,61`, `gates/runtime-smoke-test.sh:95,125` | A PR that edits `smoke.conf` runs its own shell in a job that can hold the smoke auth token. |
| A commit-message token switches each gate off: `[no-test]`, `[no-review]`, `[no-smoke]`, `[no-docs]` | `gates/pre-push-checks.sh:82-91`, `.github/workflows/independent-review.yml:58` | A factory agent writes its own commit messages. |
| Existing hooks allow when `jq` is missing | `gates/no-push-to-main.sh:22` | The guards fail open. |
| Block-style hooks match only Bash and Write, Edit, MultiEdit | `hooks/hooks.json:5,14` | Read, Glob, Grep and MCP tools are not covered; `sed -i` or `tee` through Bash goes round a Write fence. |
| The sensitive-path check resolves with `abspath` | `gates/block-sensitive-paths.sh:40` | A symlink inside the worktree reaches a denied path. |
| `/tdd-build` has `@engineer` write the tests and then implement | `commands/tdd-build.md:18,28` | It breaks the rule that the test author is not the implementer, so it cannot be "the factory's thread recipe" as section 11 says. |
| `install-gates.sh --update` does not add a new gate's CI job | `scripts/install-gates.sh:93-101` | New factory CI checks would not reach roami-hobbies by the route section 12 assumes. |

The bypass commands the reviewers listed were reasoned from the code and not executed.

### 16.2 Changes adopted

| # | Change | Replaces or amends | Source |
|---|---|---|---|
| R1 | **Factory agents get a reduced identity.** A separate Claude config with no MCP connectors and an explicit tool list; a per-run GitHub token that can push `factory/*` branches and open PRs and cannot merge, administer or edit workflows; no Vercel token; a home directory without `~/.ssh`, `~/.config/gh` or cloud credentials; network limited to the model API, the package registry and the git remote. How this is done on a Mac (Claude Code's sandbox settings, a dedicated macOS user or a container) is an F0 spike. Hooks stay as early warnings and are described that way. | A9 as the main control; the "hook denies" wording in A1, A2, A3 | Security 1, 2, 10; adversarial 4 |
| R2 | **CI policy that the PR cannot edit.** Policy checks run from the base branch through a repository ruleset; CODEOWNERS with required human review on `.github/`, `.shipit-gates/`, `.claude/`, `agents/`, `hooks/`, `CLAUDE.md`, `AGENTS.md`, lockfiles and `package.json` dependencies; escape-hatch tokens are invalid on `factory/*` branches; `--protect` is fixed to set real required checks with `enforce_admins=true`; `permissions: {}` at the top of every workflow with per-job minimums; actions pinned by SHA; `smoke.conf` read from the base branch. | Section 4 S5, section 7 ("flagged" becomes "refused") | Security 8, 11; architect 4 |
| R3 | **Holdouts move off the build machine.** They are executable Playwright specs written at Door 1 by Claire or by a session with no factory identity, kept in a separate private repo that only the S6 job checks out. The factory is told pass or fail and a scenario ID, never the assertion text. Reruns per run are capped. The minutes Claire spends on the first five sets go in the ledger. | A1 storage and its read-deny hook; D8's "about ten minutes" | Architect 3; adversarial 1; security 4 |
| R4 | **The evidence pack is built in CI.** The `factory-evidence` job reads job conclusions for the PR head SHA through the GitHub API and posts the Auto block as a sticky comment on every push and on `deployment_status`. No report file is committed. A skipped gate or one with nothing to check shows as unverified. The PR body holds only the Asserted block. | A5's committed report and HEAD stamp | Architect 7; security 9 |
| R5 | **Gate receipts.** Every local gate runs through one wrapper, `scripts/factory-gate.sh <RUN_ID> <thread> <gate>`, which writes `{gate, exit, HEAD sha, time}` under the git common directory. A stop hook scoped to factory worktrees refuses a hand-back without a green receipt for the current HEAD, counts its own blocks and lets the agent stop with a red receipt after the limit. The JSON an agent returns to the workflow is used for routing only. | Section 6 "code checks their structured results"; A11 | Architect 2, 10 |
| R6 | **One worktree per thread, reused.** Each thread gets a named branch and worktree (`factory/<RUN_ID>/<thread>`). RED, GREEN, REFACTOR and the checker all run there. Threads are sorted into dependency layers and layer N+1 branches from the integrated result of layer N. Integration happens in its own worktree. A bootstrap step installs dependencies and provides env. Hooks identify a factory agent by its worktree branch and read the manifest and freeze hashes from the git common directory. | Section 6 sketch; A13's state file location | Architect 1, 8, 11, 12 |
| R7 | **Test integrity covers the whole test setup.** The freeze extends to runner config, setup files, mocks, fixtures and snapshots. The GREEN gate reads the runner's JSON report and checks that the exact RED test IDs ran and passed. The skip, only and todo grep stays. RED accepts "unresolved import of a file declared in this thread's manifest". Characterisation tests are frozen separately, and a thread that changes existing behaviour lists the pinned tests it expects to break. | A2 ("replaces the diff-and-grep check"), A15, the S3 RED gate | Adversarial 3; architect 9, 11 |
| R8 | **Tighter criteria, and mutation score stops being a gate.** `spec-lint` rejects a `smoke:` tag on a criterion about data or behaviour and asks for `authed-smoke` or `e2e` with an asserted value. The S6 e2e suite is written at Door 1 before any code. Mutation score is reported only: it is never a gate and there is no post-GREEN round to raise it. | A4; S1 tags; S6 "generated" e2e | Adversarial 2 |
| R9 | **Dependencies leave feature threads.** "Plus lockfiles" is dropped from the scope fence. Any dependency change is one serial thread at High tier with human approval. Installs use `npm ci --ignore-scripts` with a named allowlist of scripts, and the `npm install` fallback goes. Dependency bumps are not eligible for L1. | A3; section 10 L1 | Security 7, 13; adversarial 10 |
| R10 | **An environment contract per repo.** Before a repo can host a factory run: the preview database is a separate project or branch with synthetic data, proven by a CI check that fails on a production host or key in the preview environment; the smoke user owns only throwaway rows; worktree env provisioning is defined. Write-path smoke is forbidden without it. Incident issues carry status, route and error class, never response bodies. | Section 4 S6, S7 | Adversarial 5; security 14 |
| R11 | **Untrusted text is quarantined.** Build agents have no web fetch. Issue bodies, CI logs, PR comments and production error text reach the line only through a no-tools reader that returns schema-checked fields. The triage agent sees scrubbed fingerprints. The retro auto-sweep is off in factory sessions and factory learnings are proposals only. | A10; S5 fix loop | Security 5, 6 |
| R12 | **Door 1 moves after the plan.** `/gameplan`, `plan-lint` and the architect review run inline before Door 1, so the estimate uses the real thread count and a redesign is a Door 1 outcome. The workflow starts at S3 from the committed `threads.json`. | Section 4 S1, S2 | Architect 6 |
| R13 | **Someone owns the run after the PR opens.** `/factory --resume <RUN_ID>` watches checks and deployment status and does the parking, since CI cannot create a FocusBoard card. The ledger becomes append-only event files with rows derived at read time, as `learning-audit.sh` does. Anything used to unlock autonomy (reverts, agreement) is computed from GitHub history. | Section 10 ledger; A7 | Architect 5; security 13 |
| R14 | **Risk tier by allowlist, in CI.** The tier is computed from a base-branch policy file. Anything not on an explicit Low list is Medium or High. A "tests only" PR fails Low if production code gains an import from a test, docs or scripts path. Tier is counted across a feature, so slicing does not lower it. | A6 | Security 12 |
| R15 | **A ladder that can be argued for.** Evidence is per repo. L1 covers docs-only and a narrowed tests-only. Unlock needs at least 30 Low PRs with zero misses and a shadow sample that includes PRs Claire rejected. Any change to the model, an agent, the workflow or a guard resets the repo to L0. L2 is restated in A6's tier terms when L1 has data. | Section 10; A7 | Adversarial 6; security 13 |
| R16 | **Cost: cap per run, quoted higher until measured.** The cap applies to a RUN_ID across every invocation, and each resume needs a fresh approval. In-run limits are output tokens, iterations and tool calls, since nothing in the line can see dollars; dollar actuals come from a transcript parse after the run. The $18 estimate left out characterisation tests, stop-hook retries, the docs agent and the designer review, and assumed an optimistic cache share. Until three runs are measured: **quote $36, cap $50.** A monthly line is added for preview databases, Actions minutes and model rate limits. | Section 8; 15.4; A12's token allowance | Adversarial 8, 9; architect 15; security 15 |
| R17 | **Prove it by hand first, and build less.** Before F1: three real changes in roami-hobbies, with Claire writing spec, tagged criteria and holdouts, a minimal plan, RED, GREEN and one reviewer run by hand, a stopwatch on her minutes, and three comparable direct builds as the baseline. Budget about $30 to $50. Stop if the factory route does not beat the direct route on her minutes. Deferred until three factory runs exist: A8, A10, D9, L2, the mutation gate and A12's token budgets. F2 uses one review lens and a verifier. | Section 12; 15.4 | Adversarial 7, 11; architect 15 |
| R18 | **Loose ends.** The workflow opens the PR and the watcher in R13 owns fixes, so A16 is withdrawn. The plugin's `/ship` is renamed, since it collides with the built-in command. `/tdd-build` is rewritten to split author and implementer, or dropped as the recipe. Skill dedupe moves from F4 to F0. `install-gates.sh` gains a `--factory` path. "Worktree merges cannot conflict by design" is withdrawn: file disjointness does not stop a changed type in one thread breaking another. A fence hit can request a recorded plan amendment, and fence-hit rate is a ledger column. | A16; sections 11, 12; S2 | Architect 13, 14; adversarial 10 |

One wording correction in section 15: "What the research confirmed" should read "what the research is consistent with". The outside sources show that other teams arrived at a similar shape, which is not evidence that the shape works.

### 16.3 Which reviewers belong inside the factory

A reviewer belongs in the line where its output is either checked by code or put in front of Claire at a door. One whose opinion alone would pass or fail a run stays out, which is the rule sections 4 and 15.2 already apply to the diff reviewers.

| Reviewer | In the line? | Where | Why |
|---|---|---|---|
| `architect` | Yes, every run | Before Door 1, on the plan (R12) | Already in the design at S2. Its findings today were mostly about what the primitives can and cannot do, which is what a plan needs checking for. |
| `devils-advocate` | Yes, every run | Before Door 1, on spec, plan and holdouts together. Its findings go to Claire as part of what she approves. | Today it found the correlated-error problem (test author, checker and engineer are the same model reading the same spec, so a shared misreading passes all three) and the weak tags, both of which are spec faults, and a spec fault is cheapest to catch before any code exists. It is not used on the diff, where it has no ground truth. This run used 68k tokens, under $1. |
| Security threat model | Yes, in two places | (a) Before Door 1 on any plan that the risk-tier policy rates High. (b) On every change to the factory itself: hooks, guards, workflow, CI policy. | Per-run security is mostly code checks (tier, path gate, dependency rule) plus the S4 security lens with proof by test. The threat model earns its cost on High plans and on changes to the controls. Today's read used 95k tokens. |
| `claudeisms-reviewer` | No | | The factory's output is code, and its report is rendered by code. |
| Cross-model review | Already in | S5 | Unchanged, with the spec passed in (A14). |

This changes one roster decision in section 9. The infrastructure-setup role of `devsecops` still goes, but a read-only `threat-model` agent replaces it in the plugin, written around the brief that produced today's findings.

### 16.4 Build plan and decisions after Revision 3

**F0 now carries:** enable the plugin; fix `--protect`; three spikes (does a plugin ship a named workflow, do hooks fire for workflow subagents and with what `cwd`, how do workflow worktrees behave); the identity spike for R1; the environment contract for roami-hobbies (R10); skill dedupe. **Then the hand-run pilot (R17), and a stop or go decision on its numbers.** F1 onward is replanned from the pilot.

| # | Decision | Recommendation |
|---|---|---|
| **D8** (revised) | Holdouts as executable specs in a separate private repo (R3), with your minutes measured? | Yes. **Approved by Claire, 2026-12-05.** |
| **D9** (revised) | Factory evals | **Claire's decision, 2026-12-05: evals from the start, not deferred.** This overrides the D9 deferral in R17. The eval set is seeded from the three pilot changes (R17), since no factory runs exist yet. The harness is built alongside the pilot and runs on every change to a factory agent, the workflow or a guard from F1 onward, at about $15 to $24 a pass, with an estimate shown each time. |
| **D10** | Add `devils-advocate` and the threat model to the line as set out in 16.3, and replace `devsecops` with a read-only `threat-model` agent? | Yes. **Approved by Claire, 2026-12-05.** |
| **D11** | Run the hand pilot before building F1, with a stated stop rule? | Yes. It costs about $30 to $50 and a week, against several weeks of F1 to F3. **Approved by Claire, 2026-12-05.** |
| **D12** | Make the reduced agent identity (R1) and the CI policy changes (R2) entry conditions for the first factory run? | Yes. Without them the gates can be switched off by the agent they judge. **Approved by Claire, 2026-12-05.** |
| **D13** | Quote $36 and cap $50 per run until three runs are measured (R16)? | Yes. **Approved by Claire, 2026-12-05.** |

### 16.5 Limits of this review

The three reviewers are Claude models reading one document, so they share blind spots with its author. Several findings rest on how Claude Code primitives behave (hook input for subagents, workflow worktrees, whether a stop hook can see agent type), which nobody has tested; those are the F0 spikes. The bypasses were reasoned from code and not run. The review cost about 260k tokens across the three agents.

## 17. Revision 4: signed-in smoke runs on production only

Added 2026-12-06, after gates v4.1.0 (PRs #36 and #37) and installs on focusboard, proveit and rp-presenter-screening.

### 17.1 What changed in the gates

Section 16.1 recorded that the smoke job ran a PR's own `smoke.conf` in a job that could hold the smoke token. Fixing that showed the problem was wider. A `deployment_status` run uses the workflow file from the commit being deployed, so on a preview deploy the PR controls `runtime-smoke.yml` itself. Reading `smoke.conf` from the base branch (part of R2) does not help when the PR can rewrite the workflow that does the reading.

v4.1.0 therefore splits the check in two:

| Tier | Workflow | Runs on | Holds a secret? |
|---|---|---|---|
| Signed-out routes and UI | `runtime-smoke.yml` (`deployment_status`) | Preview and production | No. The file references no secret and no environment, and a test fails the build if one is added. |
| Signed-in routes | `runtime-smoke-authed.yml` (`workflow_run`, so always the default branch's copy) | Production only | Yes, in the GitHub environment `smoke-authed`, limited to `main`. A guard script refuses any target except the configured production origin. |

A tier that was asked for and did not run is reported as "NOT RUN" or "PASS (partial)", never as a pass.

The signed-in tier passed on a real focusboard deploy, against production (three API routes, the OAuth flow and the AI route), and the signed-out tier passed on a real proveit deploy. An attempt by a PR to read the token is not proven. It was reasoned from GitHub's documentation and not run.

### 17.2 What this changes in the line

| Where | As written | Now |
|---|---|---|
| S6 Preview verify | The preview deploy is checked against the spec's `smoke:` and `authed-smoke` criteria | Only `smoke:` criteria and the signed-out UI tier run on a preview. `authed-smoke` criteria do not run before merge. |
| S6 blind spot fix | Put a Vercel protection-bypass secret in CI for the smoke job | Not as written. That job runs a workflow file the PR controls, so the bypass secret would be readable by the PR. Until 17.3 is settled, UI criteria on a protected preview stay "unverified on preview". |
| Door 2 report (section 7, R4) | Each criterion maps to its evidence | `authed-smoke` rows read "runs after merge, on production". They are unverified at Door 2 and the report says so in red. |
| S1 tags and `spec-lint` (R8) | A criterion about data or behaviour takes `authed-smoke` or `e2e` | It takes `e2e`. `authed-smoke` stays a valid tag, but it now means "checked on production after merge", so a criterion that must be proven before Door 2 cannot use it. |
| S7 Production verify | Smoke on the production deploy | S7 is now the first point where signed-in behaviour is checked on a deployed artifact, so more depends on the incident path (A10) and the rollback (D4) than sections 4 and 15 assumed. |
| Autonomy ladder (section 10) | L1 auto-merges when required checks and preview smoke are green | A change whose criteria include `authed-smoke` is not eligible for auto-merge, because its signed-in behaviour has no pre-merge evidence from a deploy. |

### 17.3 Signed-in checks on a preview

There are two routes, and neither has been built or tested.

1. **Leave it as it is.** Signed-in behaviour is proven before merge by `e2e` in CI against a local build, and on production after merge. This costs nothing to build, but it misses a break that only shows on the deployed runtime behind sign-in. focusboard has had that kind of break, where a runtime adapter the tests bypass fails only once deployed. It would be caught at S7, after merge.
2. **A preview-only signed-in tier.** This adds a second `workflow_run` job, from the default branch, with its own environment holding a preview bypass secret and a throwaway preview user. The preview runs the PR's code, so that code receives whatever the job sends it. The credential must therefore be worth nothing outside the preview, which means a separate preview database with synthetic data. That is the environment contract in R10. Without R10 this route leaks a real credential to PR code.

| # | Decision | Recommendation |
|---|---|---|
| **D14** | Accept signed-in checks after merge only for the pilot (route 1), and revisit route 2 once a repo meets R10? | Yes. Route 2 depends on R10, which no repo meets today. **Approved by Claire, 2026-12-06.** |

### 17.4 What the installs showed about pilot repos

- **rp-presenter-screening** (the pilot repo Claire chose after Revision 3, in place of roami-hobbies in D6 and R17) deploys by hand with `vercel deploy --prod` and `gcloud`. GitHub has no deployment record for it, so no `deployment_status` event fires and S6 and S7 cannot run as designed. It has a by-hand smoke script instead. A factory run there first needs Vercel's Git integration connected and a decision on how a check signs in, since its reviewer app only has Google sign-in.
- **Private client repos.** The two model review workflows send changed files to GitHub Models. They were left out of rp-presenter-screening until Claire decides whether a Rational Partners repo's code may go there. The cross-model review the line relies on at S5 is therefore missing on the pilot repo.
- **Branch protection on a private repo** needs a paid GitHub plan. `main` on rp-presenter-screening now requires `check` and `docs-sync`, with the rules applied to admins.

**F0 now also carries:** Vercel Git integration and a sign-in route for checks on the pilot repo; the model review decision for private client repos.

---

## 18. Revision 5: what the Developer Professional prep course changes

Added 2026-12-19. All eight modules (46 lessons) of Anthropic Academy's Claude Certified Developer, Professional prep path were read against this design. I read some of them and three subagents read the rest. The Claude Code flags and settings below are given as the course describes them, and none has been checked against the current docs, so each one is confirmed in an F0 spike before anything depends on it.

**The short version.** The course backs the shape of the line. Both doors rest on mechanical evidence, the author of a change never approves it, tests are written to fail first, the reviewer reads the change cold, a run's state lives in files so a fresh session can pick it up without the chat history, and autonomy widens in rings. It also covers things the design is missing:
- a named permission mode;
- a CI twin for every hook guard;
- concrete candidates for the R1 identity spike;
- a complete eval harness for D9;
- effort, thinking and cache accounting in the cost model;
- an error-rate window for S7.

Where this section differs from sections 4 to 17, this section wins.

### 18.1 Changes adopted

| # | Change | Replaces or amends | Course lesson |
|---|---|---|---|
| C1 | **Name the permission mode.** Attended local runs use auto mode, where a classifier reviews most actions for intent but never for correctness. Headless runs use `--permission-mode dontAsk` with `--allowedTools`, which denies anything that would prompt. Bypass is only for a container or VM. Factory hooks only ever return allow or deny. In a non-interactive run `ask` becomes a deny, and in an attended run it stalls every parallel thread. Auto mode allow rules (plain-sentence pre-approvals, such as pushing to `factory/*`) go in the F0 spike list. | Section 6; D2 | Permission modes; Hooks as approval gates |
| C2 | **Every hook guard has a CI twin.** A Write/Edit hook never sees an edit made through the shell, so each guard the line relies on (A2, A3, the factory guard) also runs as a required check on the PR, from the base branch (R2). The authoritative scope check compares `git status` and the diff with the thread's allowed paths after the run, using a copy of the checker taken before the run started. It runs a second time as a new `scope` gate in `factory-gate.sh` (R5), placed last so that no other gate can change the tree after it has looked. | A2, A3, R2, R5 | Skills as institutional knowledge; Continuous evals in CI |
| C3 | **Deny messages name the park route.** A deny reason is shown to Claude, so every factory deny names the park reason to use, which stops the agent looking for a way round. Build-time hooks get a latency budget and stay scoped to the changed file, and heavy checks move to the PR. A hook blocks with exit 2 and not with exit 1, and the current gates already use exit 2. | Section 5 exception doors; A2, A3 | Hooks; Skills as institutional knowledge |
| C4 | **R1 spike candidates, in order.** (1) Claude Code managed settings: `sandbox.enabled` with `failIfUnavailable` and `allowUnsandboxedCommands: false`, `sandbox.network.allowedDomains` set to R1's three hosts, `sandbox.credentials` denying `~/.ssh` and `~/.config/gh` and stripping `GITHUB_TOKEN`, plus `disableBypassPermissionsMode`, `allowManagedPermissionRulesOnly` and `allowManagedMcpServersOnly`. Watch for two traps here. Managed settings cover every session on the Mac, and `allowManagedHooksOnly` switches off the ShipIt plugin's hooks unless they are copied into the managed file. (2) A credential-injecting proxy, the approach Claude Tag uses, where the sandbox holds no keys and the proxy attaches the credential at the network edge. (3) Managed Agents with limited networking, for the headless path. | R1 | Hooks as approval gates; Claude Tag admin guide; Managed agents |
| C5 | **The factory identity authors its PRs.** GitHub only stops a PR's author from approving it, so Door 2 counts as a second review only when the factory identity is the author. Branch protection dismisses stale approvals on new commits. | R1, Door 2 | Claude Tag admin guide |
| C6 | **The D9 harness follows the course's design.** Each eval is a JSON file with `name`, `source` (the PR or incident), `from` (the commit before it), `prompt`, `may_change` (allowed folders) and shell `checks`. The runner makes a detached worktree at `from`, deletes `evals/` and `.claude/`, copies in the CLAUDE.md and `.claude/` under test, and runs `claude -p ... --output-format json`, never `--bare`, because bare mode skips the CLAUDE.md, skills and hooks under test. Grading uses a copy of the evals made before the run, and fails on `is_error` or on any file changed outside `may_change`. The harness runs on any PR touching `CLAUDE.md`, `.claude/**`, `agents/**`, `hooks/**`, `gates/**` or `evals/**`. Each production incident becomes a permanent eval, and stale cases are retired. A baseline arm runs the same tasks without the change. | D9, 15.3 | Continuous evals in CI; Validating skills for plugins |
| C7 | **Effort, thinking and cache are in the cost model.** Each stage gets an effort level, set in agent frontmatter (`effort`) and at launch (`--effort`). The course gives `CLAUDE_CODE_EFFORT_LEVEL` precedence over frontmatter, so the factory launcher checks it is unset. Thinking tokens are output tokens, so Opus stages need a thinking allowance inside the workflow budget. The R16 transcript parse sums `input_tokens`, `cache_read_input_tokens` and `cache_creation_input_tokens`, because `input_tokens` alone leaves out cached input. The 85/10/5 blend in section 8 is unmeasured. Each short-lived agent pays a cold cache write of its own. The default TTL is 5 minutes, and a run that parks and then resumes starts cold. The first three runs report cache hit rate per agent role. | Section 8; R16 | Choosing the right effort level; What is thinking?; Cut the cost of tool-heavy workflows |
| C8 | **S7 gets an error-rate window.** After a production deploy, the watcher reads the 5xx rate per endpoint for a fixed window (the course uses 5 minutes and 1%) and rolls back above the threshold, because a smoke test can pass on a broken signed-in path (section 17). Rollback is held by the watcher or CI identity (R13), never by a build agent, which keeps R1 intact. D4 called for one rollback drill, and under C8 that drill is repeated. | S7, A10, D4, R13 | CI/CD integration and deployment |
| C9 | **detect-secrets moves to PreToolUse.** Today it is a PostToolUse hook, which runs after the write and can only warn. Moved to PreToolUse, it sees the Write or Edit content first and can deny it. The change lands in open PR #34. | Gates (V4) | Hooks |

### 18.2 Build details for F1 to F3

- **Test integrity (A15, R7).** The integrity gate also checks that no line was removed from an existing test file, by confirming that `git diff HEAD -- <tests> | grep '^-[^-]'` finds nothing.
- **Repo precondition (R10).** The repo's CLAUDE.md lists its build, test and lint commands with an example of healthy output. Each is one command that exits non-zero on failure.
- **S4 verifier.** This is a read-only agent with only `Bash` and `Read`. It runs the app, exercises the changed behaviour and the two nearest flows, and reports against `plan.md` without fixing anything.
- **REVIEW.md per repo (A14).** It asks for three passes, covering bugs, security, and compliance with the spec and plan (which a diff-only reviewer cannot see). It defines Important and Nit, caps nits at five and skips anything CI already enforces. `install-gates.sh --factory` installs it.
- **Agent prompts.**
  - Each agent is defined by its output format and checklist, with no expert persona.
  - Every build agent reports "Obstacles encountered", which run-state carries to later threads.
  - Handoffs pass the raw failing output and the diff as they are.
  - Gate output stays one line on green and becomes full output on red (A11).
  - Subagents do not inherit skills. Factory conventions go in a skill loaded through `skills:` frontmatter, with `Skill` kept in `tools:`, and every agent has an explicit `tools` list.
- **Long runs (A13).**
  - A SessionStart hook with the `compact` matcher prints `run-state.json` after compaction. A PostCompact hook would not work here, because its output does not reach the conversation.
  - A GREEN loop restarts with fresh context after a set number of tool calls, carrying only the failing output and the obstacles.
  - `claude -p --resume <session_id>`, with the session id stored in run-state, is the candidate for `/factory --resume` (F0 spike).
- **Worktrees (R6, R10).** `.worktreeinclude` copies git-ignored files into each worktree, with synthetic credentials only. Runs start with two or three parallel threads, as many as one person can review, and the ledger records rework against parallelism.
- **Learning loop (S8).** A MUST-FIX finding seen twice creates a PROPOSED-LEARNINGS entry. If review findings keep citing a rule that is only a skill, the rule becomes a hook. If they cite a rule that is already a hook, the hook has a hole.
- **Ledger (section 10).** The ledger gains columns for effort, true input tokens, cache hit rate per role, first-pass CI green, review comments resolved without a human, days from incident to eval, and S7 detector result. Hook decisions exported to OpenTelemetry with timestamps give the wait at each gate. Section 10 also needs to name who reads the ledger and how often.

### 18.3 Headless options the course names

- **Managed Agents** is the course's standard option for long loops. It has limited networking (`allowed_hosts`), permission policies that map to Door 2, `stop_reason.type: requires_action` as a park signal, and server-side history for resume. Section 18.5 moves the line onto it.
- **`anthropics/claude-code-action@v1`** takes `--max-turns`, `--model`, the permission mode and allowed tools through `claude_args`. It authenticates with `claude_code_oauth_token` or workload identity federation. The workflow stays default-branch controlled (R2).
- **Managed Code Review** posts severity counts as a check run and never approves or blocks. "Important findings a human agreed with" is a possible L1 unlock signal. It needs a Team or Enterprise plan, and the client-code question in 17.4 applies.
- **A control-band detector** for S7, once a repo has 30 days of hourly error readings. At 1 sigma it logs, at 2 sigma it runs a read-only diagnose agent, and at 3 sigma it acts only through rollback or a PR into the review gate. Its finding is written as a spec stub (A10).
- **Cloud scheduled tasks are not adopted for v1.** They run at most hourly, are in research preview and start from a fresh clone. Managed Agents scheduled deployments (18.5) cover the same need.

### 18.4 Build plan and decisions after Revision 5

**F0 now also carries:**
- the C4 identity candidates, tested in order;
- the C2 CI twins for A2 and A3;
- the C3 deny messages;
- a check that the ShipIt plugin's hooks and Claire's own config hooks do not double-fire or conflict;
- a check of every flag named in this section against the current Claude Code docs.

**F1 now also carries:** C6 (the harness, seeded from the R17 pilot) and C7 (effort and the three-field parse). Section 18.2 lands across F1 to F3, each item with the stage it belongs to.

**F3 now also carries:** C8.

| # | Decision | Recommendation |
|---|---|---|
| **D15** | Run attended factory sessions in auto mode and headless ones in don't ask, with factory hooks limited to allow and deny (C1)? | Yes. Not yet decided. |
| **D16** | Split the D9 evals into two tiers, with many single-thread evals run on every factory change and the three full-line runs kept as a rarer tier that is quoted before each pass (C6)? | Yes. Tier 1's cost is quoted once the harness exists. Not yet decided. |
| **D17** | Add the error-rate window to S7, with rollback held by the watcher identity and never by a build agent (C8)? | Yes, for repos with a per-endpoint error source. It cannot run on rp-presenter-screening until that repo deploys through Git (17.4). Not yet decided. |

### 18.5 The line moves to Managed Agents

Added 2026-12-19, after checking Managed Agents against its current API docs rather than the course. Claire chose to run the line on Managed Agents instead of a local session on Max. Her Max plan's $200 of monthly API credits covers the expected volume, since the factory will not run often.

**Why it changes the design.** The local line needed spikes and workarounds for its hardest problems. Managed Agents has them built in:
- **R1 identity.** The repo token is never placed in the container: a git proxy on Anthropic's side adds it to pushes and GitHub calls. Vault secrets are substituted only as traffic leaves the sandbox. `limited` networking blocks every host that is not listed. This covers C4 candidates 1 and 2 without the managed-settings traps.
- **R16 cost.** A session budget is a hard cap in dollars at list prices, enforced by the platform before every model request. R16's premise that "nothing in the line can see dollars" no longer holds, and the session's `list_cost` replaces the transcript parse.
- **A13 and R13 parking.** A session pauses on `requires_action`, keeps its event history on the server and compacts its own context. Webhooks report state changes, so the watcher in R13 needs no local session.
- **Door 2.** Permission policies are set per tool. The GitHub merge tool is left off the agent's tool list, so no session can merge.
- **D9 evals.** Agents are versioned, so the baseline arm compares agent version N with N+1 on the same tasks.

**What it costs.**
- Every run is billed at API list prices plus $0.08 per session-hour, from the Console organisation's credits.
- ShipIt V4 does not run there. Managed Agents has no Claude Code hooks, plugins, plugin agents or workflows. It loads only the skills in a mounted repo's `.claude/skills`. The gates become permission policies on the agent and required checks in CI (C2 already makes CI the authoritative copy). The agents in section 9 become a roster of Managed Agents files synced with `ant apply`.
- Managed Agents is in beta and not eligible for zero data retention. Session history and cached repos are kept until deleted. This matters for client repos (17.4).
- Opening a PR needs the GitHub MCP server as well as the repo resource, and a fine-grained token belongs to a GitHub user. C5 therefore needs a separate machine-user account.

**What stays local.** Door 1 (`/spec`, `/gameplan`, holdouts) and Door 2 (Claire's review and merge) are attended work and stay in Claude Code with the ShipIt plugin. F0's plugin enable and hook checks still apply to those sessions, but no longer to factory agents.

| # | Decision | Status after 18.5 |
|---|---|---|
| **D2** (revised) | Where does the line run? | **On Managed Agents, in a `cloud` environment with `limited` networking, billed to the Console organisation's credits. Approved by Claire, 2026-12-19.** The monthly cap is the $200 of credits, backed by a Console spend limit at that figure. |
| **D1** (revised) | What does F0 contain? | F0 becomes the Managed Agents spike (D18) plus the plugin enable for the attended doors. The hook checks for factory agents are dropped. Not yet decided. |
| **D12** (revised) | Entry conditions for the first factory run? | R1 is met by the environment and agent files: `limited` networking, repo token held by the git proxy, an explicit tool list with no merge tool, and a machine-user token scoped to one repo. R2 is unchanged. Not yet decided. |
| **D13** (revised) | Quote $36 and cap $50 per run? | Yes, with the $50 cap set as a session budget on every factory session. At $36 a run, the $200 of credits covers about five runs a month, less any eval spend. Not yet decided. |
| **D15** (revised) | Permission mode? | Claude Code permission modes do not apply. The agent toolset runs under the `auto` policy, MCP tools default to `always_ask`, web tools are off, and the merge tool is not enabled. Not yet decided. |
| **D16** (revised) | Eval tiers? | Unchanged in shape. Each eval is a session pinned to an agent version, and its cost comes from `list_cost`. C6's `claude -p` runner is replaced. Not yet decided. |
| **D18** | Run a Managed Agents spike on focusboard before the pilot? | Yes. It proves build and tests under `limited` networking, a branch on `factory/*`, a PR opened as the machine user, no merge, the token kept out of the container, the budget pause, and the repo's skills loading. Approved by Claire and run on 2026-12-19. Results below. |

D3, D4, D5, D7, D8, D10, D11, D14 and D17 stand as written. D5's agent fates now apply to Managed Agents files instead of plugin agents. D6 was already replaced by rp-presenter-screening (17.4), and running that repo on Managed Agents is part of the client-code question there. C3's deny messages apply to custom-tool refusals. C9 (detect-secrets) still matters for Claire's local sessions, but not for the line.

**D18 result (2026-12-19).** Two sessions on focusboard, $0.22 in total.

| Check | Result | Evidence |
|---|---|---|
| Build and tests under `limited` networking | Worked | `npm ci`, `typecheck` and `test:run` all exited 0 (648 tests, then 651 with the new test). |
| No GitHub token in the container | Worked | No GitHub token in the environment, no `~/.git-credentials`, no `~/.config/gh`. Git authenticates through the helper `git-credential-anthropic`, and the container holds an `ANTHROPIC_COMMIT_TOKEN` for that proxy, which reaches only the repos attached to the session. |
| Hosts not listed are blocked | Worked | `curl https://example.com` could not resolve the host. |
| Repo skills load | Worked | The seven skills in focusboard's `.claude/skills` were listed. |
| Branch and PR | Worked | `factory/spike-1` pushed with a verified, Anthropic-signed commit. focusboard PR #73 was opened through the GitHub MCP tool. |
| No merge | Worked | The merge tool was off and the PR has no reviews. Branch protection on `main` (PR required, checks `test`, `docs-sync` and `review`, applied to admins, set on 2026-12-19) left it `BLOCKED`. `main` did not move. |
| Session budget | Worked | A session capped at 3 cents stopped with `budget_reached` at 3 cents, and the API refused a further message with a 400. |
| Cost | Far under the quote | The full session cost $0.19 on Sonnet 5.5 at high effort: 147 active seconds, about 356,000 cached input tokens, 42,000 cache writes and 4,700 output tokens. |

**What it showed that the design must handle.**
- **Gates the line has to satisfy.** focusboard's `docs-sync` check failed on PR #73, because a test file under `src/` counts as code and the agent neither updated docs nor added `[no-docs]`. Factory agents need each repo's gate conventions in their instructions or in a repo skill.
- **The PR author is the token's owner.** The PR was opened as cla1redonald. A fine-grained token can reach only repos owned by the account that made it, so a machine user cannot hold one for Claire's personal repos. C5 needs a GitHub App or a machine user with a classic token; the spike did not test either.
- **The platform has its own branch convention.** The session's built-in instructions ask for `claude/` branches. The push to `factory/spike-1` was accepted anyway, so the factory's names work, but only branch protection, not the platform, keeps pushes off `main`.
- **Vault URLs are normalised.** The vault stored the GitHub MCP URL without its trailing slash, so the agent file uses the same form.
- **A third-party approver runs on focusboard.** "Cursor Approval Agent: Pull Request Router and Approver" runs as a check on its PRs. It did not approve PR #73, but any app that can approve is a Door 2 question for every factory repo.

**D18 re-run as a factory account (2026-12-19).** After the first run, the fixes were applied: focusboard got two rulesets (`main` needs a PR, a code-owner approval after the last commit, and the checks `test`, `docs-sync` and `review`; any branch outside `factory/**` needs a bypass, held only by Claire and the Claude GitHub app), a `CODEOWNERS` naming only Claire, and a machine account, `cla1redonald-factory`, with Write access and a classic `repo` token. Tested directly with that token before the run: creating `test/blocked` was refused, writing `main` was refused ("Changes must be made through a pull request"), and creating and deleting `factory/probe` worked. The agent now runs the repo's `.shipit-gates/` checks before it sends a branch.

The re-run cost $0.23. The gate step worked: `check-docs-sync.sh` failed on the test-only commit, the agent added `[no-docs]` with a reason, and both gates then passed before the branch went up. The branch `factory/spike-1` arrived with a verified, Anthropic-signed commit. The PR did not survive: the GitHub tool returned PR #75, but GitHub suspended the new account during the run, so its PR is hidden (404 to everyone) and its token now gets "Your account was suspended". A brand-new account that starts working through the API at once looks like abuse to GitHub's automated checks. **Consequence for C5:** a machine account must be created, aged and used by hand for a while before the factory uses it, or the factory identity must be a GitHub App. Reinstating this account needs an appeal to GitHub Support, which only Claire can make.

**C5 settled: the factory identity is a GitHub App (2026-12-19).** The suspended account was removed from focusboard. In its place is a private GitHub App, `cla1redonald-shipit-factory`, owned by Claire and installed on focusboard only, with write access to code and pull requests and nothing else. Its private key sits in `~/.config/factory/` (chmod 600, outside every repo). `factory/managed-agents/mint-app-token.sh` mints a one-hour token scoped to the named repos, and `run-spike.sh` mints one per run, writes it into the vault's GitHub credential and hands it to the session's repo resource. Tested with an App token before any session: it reads focusboard but not Claire's private repos, `test/blocked` and writes to `main` are refused, `factory/probe` can be created and deleted, editing a workflow is refused ("Resource not accessible by integration"), and the GitHub MCP server accepts the token. Factory PRs are authored by `cla1redonald-shipit-factory[bot]`, which cannot approve its own PR, so Claire's code-owner approval stays the only way into `main`. Limit: the token lasts one hour, so a session that runs longer loses GitHub access part way through; longer runs need a refresh step.

**D18 passed end to end as the GitHub App (2026-12-19).** One session, $0.19, about three minutes. `run-spike.sh` minted the token and updated the vault itself. The agent's docs-sync check failed on its test-only commit, it added `[no-docs]` with a reason, both gates passed, and only then did the branch go up. focusboard PR #76 is authored by `app/cla1redonald-shipit-factory` with a verified commit. Every check passed (`test`, `docs-sync`, `review`, `runtime-smoke`, `docs-coverage`, Vercel), and the PR still shows `REVIEW_REQUIRED` and `BLOCKED`: green checks alone cannot get a factory PR into `main`, only Claire's approval at Door 2 can. `main` did not move.

### 18.6 Limits of this revision

- The course gives no prices, so section 8's dollar figures are neither confirmed nor changed.
- Its model list stops at Sonnet 5 and Haiku 4.5, older models than the ones this design uses. The model names in section 8 stand.
- Most of the Claude Tag, connectors and observability admin material is about running Claude across an organisation and does not bear on the factory.
