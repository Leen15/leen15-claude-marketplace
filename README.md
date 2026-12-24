# leen15-claude-marketplace

**Long [Claude Code](https://claude.com/claude-code) sessions fill the context
window and burn through your plan quota.** These plugins let you clear the
context without losing the thread, and hand the heavy work to another agent.

| Plugin | When you need it | What it does |
|---|---|---|
| [`handoff`](#handoff) | The session is long and you want to `/clear` without explaining everything again | Saves decisions, dead ends and next steps to a brief, and resumes from it in a fresh session |
| [`codex-delegate`](#codex-delegate) | A sweep or a mechanical edit would eat your Claude context | Runs the task in the Codex CLI; Claude reads back a short summary and reviews the diff |
| [`claude-delegate`](#claude-delegate) | Same, but you have a second Claude account | Runs the task headless on the other account, with its own quota |

Each plugin works on its own: install only the ones you need.

## Install

Inside Claude Code, add the marketplace:

```
/plugin marketplace add Leen15/leen15-claude-marketplace
```

Then install the plugins you want:

```
/plugin install handoff@leen15-claude-marketplace
/plugin install codex-delegate@leen15-claude-marketplace
/plugin install claude-delegate@leen15-claude-marketplace
```

`handoff` needs `python3` for its reminder hook, which asks for a one-time
approval the first time it runs. `codex-delegate` needs the `codex` CLI logged
in. `claude-delegate` needs a [worker profile](#worker-setup).

To update:

```
/plugin marketplace update leen15-claude-marketplace
```

## Quick start: `handoff`

When a session gets long, save a brief and clear the context:

```
/handoff
/clear
```

Then pick up where you left off:

```
/handoff resume
```

`/handoff list` shows the saved briefs. If autocomplete shows the skill as
`/handoff:handoff`, it is the same command.

## Plugins

### `handoff`

Cold-start **resume briefs** plus an automatic context reminder.

- **`/handoff [save] | resume [ticket] | list`** — save a compact brief of the
  current session (decisions, dead ends, next steps) outside the repo at
  `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/handoff/<repo>/<ref>.md`, so you can `/clear` and resume cold with
  one line. Resume and list modes read those briefs back.
- **Optional Hindsight sync** — if a [Hindsight](https://github.com/vectorize-io/hindsight)
  MCP server is connected (name from `HANDOFF_HINDSIGHT_MCP`, default
  `hindsight`; set it to `off` to disable), save also retains the brief's
  objective, decisions and pitfalls as document `handoff:<repo>:<ref>`
  (re-saving replaces it), and resume recalls related memories tagged
  `project:<repo>`. The brief file stays the source of truth.
- **Context reminder hook** (`UserPromptSubmit`) — when the live context grows
  past ~200k tokens, injects a note so Claude suggests saving a brief before
  `/clear`. Anti-nag: fires once per threshold, then only after +50k more.

### `codex-delegate`

Delegate well-scoped tasks to the **Codex CLI** (GPT) to save Claude context tokens.

- **`/codex-delegate <task>`** — Claude writes a non-interactive prompt (scope,
  approvals, acceptance criteria, short final message), runs
  `codex exec --approve-for-me` in the background with stdin closed, then reads
  back only Codex's final message, `git status` and `git diff --stat`, and
  reviews the diff itself.
- Requires the `codex` CLI installed and logged in; model and reasoning effort
  come from your Codex config (extra flags via `CODEX_DELEGATE_ARGS`).

### `claude-delegate`

Delegate well-scoped tasks to a **second Claude Code profile** (another account
with its own quota) running headless.

- **`/claude-delegate <task>`** — same flow as `codex-delegate`: Claude writes a
  non-interactive prompt, runs the worker in the background with
  `claude -p --output-format stream-json --verbose --no-session-persistence --permission-mode bypassPermissions` from the
  repo directory, then reads back only the final message, turns/tokens,
  `git status` and `git diff --stat`, and reviews the diff itself.
- The worker is launched through `CLAUDE_DELEGATE_BIN`, **required** (no
  default): the launcher of the worker account, i.e. a command that sets
  `CLAUDE_CONFIG_DIR` to the worker profile. You choose the account; to use
  another one for a single task, tell Claude which account to use. Model via
  `CLAUDE_DELEGATE_MODEL` (default `sonnet`), extra flags via
  `CLAUDE_DELEGATE_ARGS`.
- Optional `CLAUDE_DELEGATE_RATE_LIMIT_FILE`: while the worker runs, its latest
  `rate_limit_event` (5-hour and weekly plan usage read from the API response
  headers) is written there as `{"updatedAt": <epoch s>, "rate_limit_info": {...}}`.
  Useful to show the worker account's usage in an external tool without polling
  the usage API. Unset by default; not needed with claude-tribe, which records
  usage itself.
- The worker may read shared memory but cannot write it (Hindsight write tools
  are disallowed, local memory writes are forbidden in its system prompt),
  cannot ask questions, commit/push or delegate again.

#### Worker setup

The plugin does not create the worker: it needs a separate Claude Code profile
logged in with the second account, and a launcher command for it.

**Recommended: [claude-tribe](https://github.com/Leen15/claude-tribe).** It
creates a launcher per account (`claude-<alias>`), keeps worker profiles in sync
with the main one (`CLAUDE.md`, skills, project memory, MCP servers), sets
`CLAUDE_DELEGATE_BIN` in each profile, blocks self-delegation, workers calling
the main account and delegation chains, and shows every account's usage. Follow
its README, log in once with `claude-<alias>` (`/login`), and the plugin works.

**Manual setup**, without claude-tribe:

1. **Launcher.** A small script in your `PATH` that starts Claude Code with the
   worker's config dir (`CLAUDE_CONFIG_DIR` keeps profiles, logins and quotas
   apart). It must set the variable itself, so the orchestrator's own
   `CLAUDE_CONFIG_DIR` (inherited by the Bash tool) does not leak into the worker:

   ```bash
   #!/usr/bin/env bash
   # ~/.local/bin/claude-worker
   CLAUDE_CONFIG_DIR="$HOME/.claude-worker" exec claude "$@"
   ```

   Replace `claude` with the full path of the binary if it is not in `PATH`.
   `chmod +x` the script.

2. **Login once.** Run the launcher interactively, `/login` with the second
   account, then `/mcp` to authenticate the MCP servers the worker needs.
   To skip the first-run wizard set `"hasCompletedOnboarding": true` in
   `~/.claude-worker/.claude.json`.

3. **Share what the worker should see** (optional), via symlinks from the
   orchestrator profile into the worker profile: the global `CLAUDE.md`,
   `projects/` (per-project auto memory; also makes interactive sessions
   resumable from either account), local `skills/`. Copy `mcpServers` from the
   orchestrator's `.claude.json` with `jq` rather than symlinking that file: it
   holds the account login. Keep the worker's `settings.json` without
   `claude-delegate` enabled, so the worker cannot delegate again.

4. **Point the orchestrator at the launcher.** Set `CLAUDE_DELEGATE_BIN` in the
   orchestrator profile's `settings.json`, so every session (and its Bash tool)
   gets it:

   ```json
   {
     "env": {
       "CLAUDE_DELEGATE_BIN": "/Users/you/.local/bin/claude-worker",
       "CLAUDE_DELEGATE_MODEL": "sonnet"
     }
   }
   ```

5. **Check it.** `claude-worker auth status` must show the second account, and
   `claude-worker -p "Reply with exactly: OK" --model haiku --no-session-persistence`
   must print `OK` (this also proves it runs from inside another Claude session).

## Layout

```
.claude-plugin/marketplace.json      catalog (lists plugins + source paths)
plugins/handoff/
  .claude-plugin/plugin.json         plugin manifest
  skills/handoff/SKILL.md            the /handoff skill
  hooks/hooks.json                   UserPromptSubmit -> scripts/handoff-reminder.py
  scripts/handoff-reminder.py        context-size reminder (uses ${CLAUDE_PLUGIN_ROOT})
plugins/codex-delegate/
  .claude-plugin/plugin.json         plugin manifest
  skills/codex-delegate/SKILL.md     the /codex-delegate skill
  skills/codex-delegate/run.sh       runs codex exec and prints summary + diff stat
plugins/claude-delegate/
  .claude-plugin/plugin.json         plugin manifest
  skills/claude-delegate/SKILL.md    the /claude-delegate skill
  skills/claude-delegate/run.sh      runs the worker profile headless and prints summary + diff stat
```

## Notes

- Hook script paths use `${CLAUDE_PLUGIN_ROOT}` so they work from any install location.
- Briefs are written under `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/handoff/`,
  never inside a repo. This keeps handoffs isolated when multiple Claude Code
  profiles use different `CLAUDE_CONFIG_DIR` values.
