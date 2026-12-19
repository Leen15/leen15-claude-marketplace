#!/usr/bin/env bash
# Run a task on a second Claude Code profile (another account, own quota) non-interactively
# and print only what the reviewer needs: the worker's final message, the repo's git
# status/diff stat, turns, tokens and cost.
#
# Usage: run.sh <repo_dir> <prompt_file> [task_name]
# Env:
#   CLAUDE_DELEGATE_BIN    launcher for the worker profile (required: no implicit default, so a
#                          session can never delegate to an account nobody chose)
#   CLAUDE_DELEGATE_MODEL  worker model alias or id (default: sonnet)
#   CLAUDE_DELEGATE_ARGS   extra claude flags (e.g. "--max-turns 60")
#   CLAUDE_DELEGATE_RATE_LIMIT_FILE  optional path: while the worker runs, the latest
#                          rate_limit_event info it receives (plan usage windows read from
#                          the API response headers) is written there atomically as
#                          {"updatedAt": <epoch s>, "rate_limit_info": {...}}. Lets external
#                          tools show the worker account's usage without polling the usage API.
set -u

repo="${1:?usage: run.sh <repo_dir> <prompt_file> [task_name]}"
prompt_file="${2:?usage: run.sh <repo_dir> <prompt_file> [task_name]}"
name="${3:-task}"
bin="${CLAUDE_DELEGATE_BIN:-}"
model="${CLAUDE_DELEGATE_MODEL:-sonnet}"

[ -n "$bin" ] || { echo "CLAUDE_DELEGATE_BIN is not set: point it at the worker launcher (see \"Worker setup\" in the marketplace README)"; exit 127; }
command -v "$bin" >/dev/null 2>&1 || { echo "worker launcher not found: $bin (set CLAUDE_DELEGATE_BIN; see \"Worker setup\" in the marketplace README)"; exit 127; }
command -v jq >/dev/null 2>&1 || { echo "jq not found in PATH"; exit 127; }
[ -d "$repo" ] || { echo "repo dir not found: $repo"; exit 2; }
[ -s "$prompt_file" ] || { echo "prompt file missing or empty: $prompt_file"; exit 2; }

out_dir="${TMPDIR:-/tmp}/claude-delegate"
mkdir -p "$out_dir"
stamp="$(date +%Y%m%d-%H%M%S)"
result="$out_dir/$name-$stamp.json"
raw="$out_dir/$name-$stamp.jsonl"
rl_file="${CLAUDE_DELEGATE_RATE_LIMIT_FILE:-}"
[ -n "$rl_file" ] && mkdir -p "$(dirname "$rl_file")"
log="$out_dir/$name-$stamp.stderr.log"

# The worker shares memory with the orchestrator: it may read it but must not write it.
worker_rules="You are a delegated worker run headless by another Claude session, which reviews your work.
Overrides any memory instructions loaded from CLAUDE.md: do NOT write memories (no Hindsight writes,
no files in the auto-memory folder); reading/recalling memory is fine.
Do not commit, push or open pull requests. Do not delegate to other agents or CLIs.
Your final message is all the reviewer reads: keep it in the format the task asks for."

deny="AskUserQuestion,mcp__hindsight__retain,mcp__hindsight__sync_retain,mcp__hindsight__update_memory,mcp__hindsight__invalidate_memory,mcp__hindsight__delete_document,mcp__hindsight__create_mental_model,mcp__hindsight__update_mental_model,mcp__hindsight__delete_mental_model,mcp__hindsight__clear_mental_model,mcp__hindsight__refresh_mental_model,mcp__hindsight__create_directive,mcp__hindsight__delete_directive,mcp__hindsight__create_page,mcp__hindsight__create_page_folder,mcp__hindsight__update_page_node,mcp__hindsight__delete_page_node,mcp__hindsight__update_bank,mcp__hindsight__cancel_operation"

start=$(date +%s)
# stdin closed so the CLI never waits for input; cwd = repo so its CLAUDE.md/AGENTS.md and
# project memory are loaded. No session persistence: the projects folder is shared with the
# orchestrator profile and headless runs must not clutter its /resume list.
# shellcheck disable=SC2086
(cd "$repo" && "$bin" -p "$(cat "$prompt_file")" \
  --output-format stream-json --verbose \
  --no-session-persistence \
  --permission-mode bypassPermissions \
  --model "$model" \
  --append-system-prompt "$worker_rules" \
  --disallowedTools "$deny" \
  ${CLAUDE_DELEGATE_ARGS:-}) < /dev/null 2> "$log" | while IFS= read -r line || [ -n "$line" ]; do
  printf '%s\n' "$line" >> "$raw"
  [ -n "$rl_file" ] || continue
  case "$line" in
    *rate_limit_event*)
      tmp="$rl_file.tmp.$$"
      if printf '%s' "$line" | jq -ce 'select(.type == "rate_limit_event") | {updatedAt: (now | floor), rate_limit_info}' > "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$rl_file"
      else
        rm -f "$tmp"
      fi
      ;;
  esac
done
status=${PIPESTATUS[0]}
# The final "result" event has the same shape as --output-format json.
jq -c 'select(.type == "result")' "$raw" 2>/dev/null | tail -1 > "$result"
elapsed=$(( $(date +%s) - start ))

echo "=== worker exit=$status elapsed=${elapsed}s model=$model args=${CLAUDE_DELEGATE_ARGS:-(none)}"
if jq -e . "$result" >/dev/null 2>&1; then
  jq -r '"=== turns=\(.num_turns // "?") is_error=\(.is_error | tostring) cost_usd=\(.total_cost_usd // "?")\n=== tokens: in=\(.usage.input_tokens // 0) out=\(.usage.output_tokens // 0) cache_read=\(.usage.cache_read_input_tokens // 0) cache_write=\(.usage.cache_creation_input_tokens // 0)"' "$result"
  echo "=== final message"
  jq -r '.result // "(no result field)"' "$result"
else
  echo "=== no JSON result; last lines of output and stderr below"
  tail -20 "$raw"
  tail -20 "$log"
fi
echo
if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
  echo "=== git status"
  git -C "$repo" status --short
  echo "=== git diff --stat"
  git -C "$repo" diff --stat
fi
echo "=== full output (do not read unless needed): $raw (stderr: $log)"
exit $status
