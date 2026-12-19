---
name: claude-delegate
description: Delegate a well-scoped task to a second Claude Code profile (another account with its own quota) running headless, then review only its short final message and the git diff. Use to save this account's quota and context on exploratory or mechanical work with clear acceptance criteria (sweeping many files, repetitive edits across many files, end-to-end checks with curl/docker, digging through logs). Not for tiny edits or tasks that need decisions from the user. Usage: /claude-delegate <task description>
---

Delegate work to a **second Claude Code profile** (another account, started by the launcher in `CLAUDE_DELEGATE_BIN`) as a worker. The worker spends its own account's quota on reading files, running commands and retrying; this session only pays for writing the prompt and reading back a compact result. This session stays responsible for the decision, the review and the final verification.

The worker loads the repo's `CLAUDE.md`/`AGENTS.md`, the shared global `CLAUDE.md`, the shared per-project memory and the same MCP servers. `run.sh` forbids it to write memories (Hindsight writes are blocked, local memory writes are forbidden by its system prompt), to ask questions, to commit/push and to delegate again.

Requires a logged-in worker profile and its launcher in `CLAUDE_DELEGATE_BIN` (no default): see "Worker setup" in the marketplace README. If `run.sh` reports the launcher missing or the variable unset, tell the user instead of improvising another worker.

The user chooses the worker account. `CLAUDE_DELEGATE_BIN` from the profile is the default; if the user names another account for a task, prefix the run with `CLAUDE_DELEGATE_BIN=<that account's launcher>`. You may suggest the least loaded account when usage data is available, but never pick another one on your own.

## When to delegate

Good fit (tell the user in one line that you are delegating, then do it):
- exploration with a compact answer (search many files, collect data from logs);
- mechanical edits across many files with a clear rule;
- end-to-end verification on a local stack (curl, docker, DB checks) with explicit pass/fail criteria;
- a whole block of work (implement + build + verify) once the user approved the approach: hand over the verification too, not only the edits.

Do it yourself instead when:
- the change is a few lines (prompt + review would cost as much);
- the task needs decisions or approvals from the user mid-way (the worker cannot ask);
- it touches production, real credentials or secrets, unless the repo rules explicitly allow that read-only access and you say so in the prompt.

Never run two workers, or a worker and your own edits, on the same working tree at the same time.

## Pick the worker model

Pass it via `CLAUDE_DELEGATE_MODEL` (default `sonnet`). The second account has its own usage limits: bigger models drain them faster.

| Model | Use for |
|---|---|
| `haiku` | Read-only recon with a compact answer (find usages, list files matching a rule, collect values from logs); one-shot checks (run the build, report the result). |
| `sonnet` (default) | Most delegated work: edits across files with a clear rule, end-to-end verification with setup/check/cleanup, debugging with retries. |
| `opus` | Multi-step work that needs real design judgment or long-horizon debugging where Sonnet already failed. |

If a run comes back incomplete or confused, rerun one tier up instead of retrying with a longer prompt. Add `CLAUDE_DELEGATE_ARGS="--max-turns <n>"` to cap runaway tasks.

## Step 1 — write the prompt to a file

Write the prompt in English to `${TMPDIR:-/tmp}/claude-delegate/<task-name>-prompt.txt` (create the directory). Always include:

1. **Repo and rules**: "Work in the <repo> repo. Follow its AGENTS.md/CLAUDE.md."
2. **Approval**: an explicit first line stating what the user approved for this task (e.g. "APPROVAL: the user approved implementing X as described below, including running the build"). Without it the worker will stop on the repo's "wait for approval" rules.
3. **Non-interactive**: "You are running non-interactively: you cannot ask questions. If something blocks you, stop and report it."
4. **Context you already have**: the verified facts the worker needs ("do not re-investigate").
5. **Scope**: what it may change and what it must not touch; "smallest diff that does the job, do not remove unrelated code". If it must not fix code on failure, say "report, do not fix".
6. **Approvals for side effects, explicit and narrow**: any local writes approved for this task only (e.g. "create a temporary record, delete it at the end, confirm cleanup with a query").
7. **Acceptance criteria**: a checklist with the evidence to show for each item.
8. **Git**: "Do not commit or push."
9. **Final message format**: "Final message (it is all the reviewer will read): under 25 lines, in <user's language>: result of each check with evidence, cleanup confirmation, files changed (and why any line was removed)."

## Step 2 — run it in the background

```bash
bash "<this skill's base directory>/run.sh" "<repo_dir>" "<prompt_file>" "<task-name>"
# with an explicit model (see "Pick the worker model"):
CLAUDE_DELEGATE_MODEL=haiku bash "<this skill's base directory>/run.sh" ...
```

Tell the user in the same line which model you picked and why (e.g. "delegating to claude-2 (Haiku: read-only sweep)").

Run it with the Bash tool and `run_in_background: true` (tasks take minutes). You are notified when it ends; do not poll. The script:
- runs `$CLAUDE_DELEGATE_BIN -p "<prompt>" --output-format stream-json --verbose --permission-mode bypassPermissions --model <model>` from the repo directory, with stdin closed;
- if `CLAUDE_DELEGATE_RATE_LIMIT_FILE` is set, keeps the worker's latest plan usage (from its `rate_limit_event`s) in that file while it runs;
- prints only: exit code, elapsed time, turns, tokens, the worker's final message, `git status --short`, `git diff --stat`, and the path of the full JSON output.

If the output says the worker hit its usage limit or is not logged in, tell the user and do the task yourself or wait; do not retry in a loop.

## Step 3 — review (mandatory)

- Read the script output. **Do not read the full JSON output** unless the final message is missing or something does not add up.
- Read the actual `git diff` of the changed code files (not only the stat) and check it against the scope and the repo's conventions (compare with existing modules).
- Verify side effects yourself with one cheap check (e.g. the cleanup query, a build, a curl) instead of trusting the summary.
- Report to the user: outcome, what you checked yourself, files changed, worker model and tokens. Do not commit unless the user asks.

If the worker went out of scope or failed, say so plainly; send a precise fix prompt back to the worker, or do the task yourself if the user prefers.
