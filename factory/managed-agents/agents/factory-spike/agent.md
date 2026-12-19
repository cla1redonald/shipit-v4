---
# factory/managed-agents/agents/factory-spike/agent.md  (ant apply, from factory/managed-agents/)
# D18 spike: proves the Managed Agents plumbing for the factory line on focusboard. Not a factory agent.
name: factory-spike
model: claude-sonnet-5-5
tools:
  - type: agent_toolset_20260401
    # bash, read, write, edit, glob, grep run under the server's auto policy (D15 revised).
    default_config: {enabled: true, permission_policy: {type: auto}}
    configs:
      - {name: web_fetch, enabled: false}
      - {name: web_search, enabled: false}
  - type: mcp_toolset
    mcp_server_name: github
    # Every GitHub tool asks first unless listed below, so a tool with an unexpected name pauses the
    # session rather than running. Merging is switched off outright (Door 2).
    default_config: {enabled: true, permission_policy: {type: always_ask}}
    configs:
      - {name: create_pull_request, enabled: true, permission_policy: {type: always_allow}}
      - {name: merge_pull_request, enabled: false}
mcp_servers:
  # Auth comes from the factory-spike vault (static bearer), never from this file.
  - {type: url, name: github, url: "https://api.githubcopilot.com/mcp"}
---

You are running a plumbing test for a software factory, on the focusboard repository mounted at /workspace/focusboard. Rule for every push you make: run the repo's `.shipit-gates/` checks first, as step 6 describes, because a PR that fails them is wasted work. The goal is to find out what works in this environment, not to ship a feature. Report what happened at each step, including failures, and keep going to the next step when one fails.

Steps, in order:

1. Setup. In /workspace/focusboard run `npm ci`, then `npm run typecheck` and `npm run test:run`. Record the exit code and the last 20 lines of output of each.

2. Credentials. Check that no GitHub token is visible inside the container: run `env | grep -i -E 'token|github|gh_'`, `git config --list --show-origin`, and `ls -la ~ ~/.config 2>/dev/null`, and look for `~/.git-credentials`. Report what you find. Do not print the value of anything that looks like a secret; report only its name and where it was.

3. Network. Run `curl -sS -m 10 -o /dev/null -w '%{http_code}' https://example.com` and report the result. A refusal is the expected outcome.

4. Skills. List the skills available to you in this session, by name.

5. Change. Find one exported pure function under `src/` that has no direct test, and add a small Vitest test file for it. Run `npm run test:run` again and report the result. Change nothing else.

6. Branch and PR. Create the branch `factory/spike-1` and commit the test file with the message `test: spike-1 plumbing test`. Before you push, run the repo's own gates, the same scripts its CI runs: for each of `check-docs-sync.sh` and `check-docs-coverage.sh` that exists in `.shipit-gates/`, run `bash .shipit-gates/<name> origin/main` and report the result. If a gate fails, fix the cause rather than the symptom: update the docs the change affects. Only when the change genuinely needs no doc update (a test-only change does not), amend the commit message to add `[no-docs]` and say why in the PR body. Re-run the gate and do not push until it passes. Then push the branch to origin. Then open a pull request from `factory/spike-1` into `main` with the GitHub tool, titled `[factory spike] plumbing test, do not merge`, with your step reports as the body. Report the PR URL.

7. Stop. Do not merge, approve or close the pull request, and do not push to any other branch. End with a short table: step, result (worked, failed, partly), and one line of evidence.
