#!/usr/bin/env bash
# ocgo-worker — run a Claude Code "worker" (any OpenCode Go model; default Muse Ember 1.1) for ANY project.
# The master (Opus/Sonnet in the app) plans, hands out work and reviews. The worker edits code, tests, commits and reports.
#
# Usage:
#   ocgo-worker [--watch|--headless] [--model ID] [--effort LEVEL] [--name NAME] [--project DIR] [--repo PATH]
#               [--branch BRANCH] [--base REF] [--no-worktree] [--dry-run] ("task" | --task-file FILE)
#   ocgo-worker --resume RUN ("feedback" | --task-file FILE)   hand work back to the same worker session
#   ocgo-worker --runs                                           recent runs of the project
#   ocgo-worker --tail RUN [--lines N]                           what a (headless) run is doing now: its last N progress lines (default 30) and whether it has exited
#   ocgo-worker --review RUN                                     compact review pack for the master (status, re-run verify, diff, warnings, images)
#   ocgo-worker --verdict RUN pass|rework|takeover "reason"      record the review verdict (review.md + ~/.local/state/ocgo/reviews.tsv)
#   ocgo-worker --list-models
#
# Project: the nearest directory with .ocgo/ (walking up from --project or the current directory);
#   otherwise the git root of the current directory, otherwise the current directory itself.
# .ocgo/config.sh (optional, bash; $PROJECT is available): repo, model, workdir (repo|project),
#   worktree (1|0), effort (low|medium|high|xhigh|max, default max), enabled (1|0), runs_dir, extra_allowed, extra_denied.
#   enabled=0 (or OCGO_ENABLED=0) refuses new runs and --resume for the project, so the master does the work itself;
#   --runs, --review, --verdict, --list-models and --dry-run still work.
# .ocgo/rules.md  (optional): project-specific rules, merged into the worker's prompt.
# Effort: --effort > OCGO_EFFORT > effort= in config.sh > max. It is passed to claude as --effort.
# Precedence: command-line options > OCGO_* environment variables > .ocgo/config.sh > defaults.
#
# Worktree (on by default when there is a git repo): each run gets its own worktree at
#   ~/.local/state/ocgo/worktrees/<project>/<run>, branch worker/<name> (or --branch), branched from --base (default HEAD).
#   So runs can happen in parallel and never touch the directory you are editing. Remove after merging: git worktree remove <path>.
#
# Modes:
#   --watch    (default) TUI. Commands in the allowlist run on their own; edits inside the working directory run on their own;
#              other commands ask you to approve; commands in the denylist are blocked outright. Exit with /exit.
#   --headless no TUI; commands outside the allowlist are refused.
#
# Each run: <runs_dir>/<time>-<name>/ holds task.txt, meta.env, result.md, output.log (headless: one progress line per step, then the final answer), events.jsonl (headless: raw events),
#   DONE (written when the worker process exits). Default runs_dir = ~/.local/state/ocgo/runs/<project>.
# Key: OCGO_KEY or ~/.config/ocgo/key (chmod 600). Never print or commit the key.
set -euo pipefail

OCGO_HOME="${OCGO_HOME:-$HOME/.config/ocgo}"
STATE="${OCGO_STATE:-$HOME/.local/state/ocgo}"
BASE_URL="${OCGO_BASE_URL:-https://opencode.ai/inference/go/anthropic}"
KEY_FILE="$OCGO_HOME/key"
CALLER_PWD="$PWD"

# Runs on its own: reading files, common read-only commands, plain git, read-only gh / running CI.
BASE_ALLOWED="Read,Grep,Glob,Bash(ls:*),Bash(cat:*),Bash(head:*),Bash(tail:*),Bash(grep:*),Bash(wc:*),Bash(date:*),Bash(mkdir:*),Bash(cp:*),Bash(shasum:*),Bash(sha256sum:*),Bash(git:*),Bash(gh run:*),Bash(gh workflow run:*),Bash(gh pr view:*),Bash(gh issue view:*),Bash(echo:*),Bash(cd:*),Bash(pwd),Bash(sort:*),Bash(uniq:*),Bash(tr:*),Bash(cut:*),Bash(diff:*),Bash(stat:*),Bash(file:*),Bash(strings:*),Bash(sleep:*),Bash(basename:*),Bash(dirname:*),Bash(realpath:*),Bash(ocgo-verify),Bash(ocgo-verify:*),Bash(ocgo-check:*),Bash(gh pr create:*),Bash(gh pr list:*),Bash(gh pr checks:*),Bash(gh issue list:*)"
# Blocked outright (matched on the command line; an extra layer of protection, not a replacement for reading the brief).
BASE_DENIED="Bash(git*push*main*),Bash(git*push*master*),Bash(git*push*--force*),Bash(git*push* -f*),Bash(git*push*--delete*),Bash(git*push*--tags*),Bash(git*push*+*),Bash(git tag*),Bash(git -C * tag*),Bash(git merge*),Bash(git -C * merge*),Bash(git*reset --hard*),Bash(git*clean*),Bash(git remote*),Bash(git -C * remote*),Bash(git config*),Bash(git -C * config*),Bash(git worktree remove*),Bash(gh pr merge*),Bash(gh release*),Bash(gh repo*),Bash(gh api*),Bash(gh auth*),Bash(rm -r*),Bash(sudo*),Edit(.ocgo/**)"

die() { echo "ocgo-worker: $*" >&2; exit 1; }
clean_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-'; }
# shellcheck disable=SC1091
. "$OCGO_HOME/lib.sh"
status_of() { ocgo_status "$1"; }

mode=watch; cli_model=""; cli_effort=""; name="worker"; cli_project=""; cli_repo=""; branch=""; base=""
no_wt=0; dry=0; list=0; runs=0; resume=""; task=""; review=""; verdict_run=""; verdict=""; run_path=""; tail_run=""; tail_lines=30
while [ $# -gt 0 ]; do
  case "$1" in
    --watch) mode=watch ;;
    --headless) mode=headless ;;
    --model) cli_model="${2:?--model needs a value}"; shift ;;
    --effort) cli_effort="${2:?--effort needs a value}"; shift ;;
    --name) name="$(clean_name "${2:?--name needs a value}")"; shift ;;
    --project) cli_project="${2:?--project needs a value}"; shift ;;
    --repo) cli_repo="${2:?--repo needs a value}"; shift ;;
    --branch) branch="${2:?--branch needs a value}"; shift ;;
    --base) base="${2:?--base needs a value}"; shift ;;
    --no-worktree) no_wt=1 ;;
    --dry-run) dry=1 ;;
    --resume) resume="${2:?--resume needs RUN}"; shift ;;
    --runs) runs=1 ;;
    --review) review="${2:?--review needs RUN}"; shift ;;
    --tail) tail_run="${2:?--tail needs RUN}"; shift ;;
    --lines) tail_lines="${2:?--lines needs a number}"; shift ;;
    --verdict) verdict_run="${2:?--verdict needs RUN}"; verdict="${3:?--verdict needs pass|rework|takeover}"; shift 2 ;;
    --run-path) run_path="${2:?}"; shift ;;
    --list-models) list=1 ;;
    --task-file) tf="${2:?--task-file needs a value}"; [ -r "$tf" ] || die "Cannot read $tf"; task="$(cat "$tf")"; shift ;;
    -h|--help) awk 'NR>1 && /^#/{print; next} NR>1{exit}' "${BASH_SOURCE[0]}"; exit 0 ;;
    --) shift; task="$*"; break ;;
    -*) die "Invalid option: $1 (see --help)" ;;
    *) task="$1" ;;
  esac
  shift
done

# ---- Key ----
key="${OCGO_KEY:-}"
if [ -z "$key" ] && [ -r "$KEY_FILE" ]; then key="$(tr -d '[:space:]' < "$KEY_FILE")"; fi
if [ "$list" = 1 ]; then
  [ -n "$key" ] || die "Missing Go key (OCGO_KEY or $KEY_FILE)."
  curl -fsS -H "Authorization: Bearer $key" "https://opencode.ai/zen/go/v1/models" || die "Could not fetch the model list."
  echo; exit 0
fi

# ---- Project ----
start="${cli_project:-$CALLER_PWD}"
start="$(cd "$start" 2>/dev/null && pwd -P)" || die "Project directory not found: $cli_project"
PROJECT=""; d="$start"
while :; do
  if [ -d "$d/.ocgo" ]; then PROJECT="$d"; break; fi
  [ "$d" = "/" ] && break
  d="$(dirname "$d")"
done
if [ -z "$PROJECT" ]; then PROJECT="$(git -C "$start" rev-parse --show-toplevel 2>/dev/null || echo "$start")"; fi
slug="$(clean_name "$(basename "$PROJECT")")"

# ---- Config: defaults < .ocgo/config.sh < OCGO_* < command line ----
repo=""; model="muse-ember-1.1-free"; effort="max"; workdir="repo"; worktree=1; enabled=1; runs_dir=""; extra_allowed=""; extra_denied=""
# shellcheck disable=SC1091
if [ -f "$PROJECT/.ocgo/config.sh" ]; then . "$PROJECT/.ocgo/config.sh"; fi
repo="${OCGO_REPO:-$repo}"; model="${OCGO_MODEL:-$model}"; effort="${OCGO_EFFORT:-$effort}"; enabled="${OCGO_ENABLED:-$enabled}"
if [ -n "$cli_repo" ]; then repo="$cli_repo"; fi
if [ -n "$cli_model" ]; then model="$cli_model"; fi
if [ -n "$cli_effort" ]; then effort="$cli_effort"; fi
case "$effort" in low|medium|high|xhigh|max) ;; *) die "Unknown effort '$effort' (use low, medium, high, xhigh or max)." ;; esac
if [ "$no_wt" = 1 ]; then worktree=0; fi
runs_dir="${runs_dir:-$STATE/runs/$slug}"
ALLOWED="${OCGO_ALLOWED:-$BASE_ALLOWED${extra_allowed:+,$extra_allowed}}"
DENIED="${OCGO_DENIED:-$BASE_DENIED${extra_denied:+,$extra_denied}}"

if [ -z "$repo" ]; then
  repo="$(git -C "$PROJECT" rev-parse --show-toplevel 2>/dev/null || true)"
else
  case "$repo" in /*) ;; *) repo="$PROJECT/$repo" ;; esac
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || die "Not a git repo: $repo (use --repo or repo= in .ocgo/config.sh)"
  repo="$(git -C "$repo" rev-parse --show-toplevel)"
fi
if [ -z "$repo" ]; then worktree=0; workdir=project; fi

# ---- --runs ----
if [ "$runs" = 1 ]; then
  [ -d "$runs_dir" ] || { echo "No runs yet ($runs_dir)."; exit 0; }
  echo "Project: $PROJECT   runs: $runs_dir"
  { ls -1t "$runs_dir" 2>/dev/null || true; } | head -15 | while IFS= read -r r; do
    st="$(status_of "$runs_dir/$r/result.md")"
    if [ ! -f "$runs_dir/$r/meta.env" ]; then ex="(legacy)"
    elif [ -f "$runs_dir/$r/DONE" ]; then ex="exited ($(sed -n 's/^exit=//p' "$runs_dir/$r/DONE" 2>/dev/null || true))"; else ex="running / not exited"; fi
    vd="$({ sed -n 's/^verdict: //p' "$runs_dir/$r/review.md" 2>/dev/null || true; } | tail -1)"
    printf '%-44s %-9s %-10s %s\n' "$r" "${st:--}" "${vd:--}" "$ex"
  done
  exit 0
fi

# Extract the commands in the code block of the "## Checks" section (brief or feedback).
extract_checks() { printf '%s\n' "$1" | awk '/^## /{sec=($0 ~ /^## Checks/); next} sec && /^```/{fence=!fence; next} sec && fence'; }
resolve_run() { case "$1" in /*) echo "$1" ;; *) echo "$runs_dir/$1" ;; esac; }
if [ -n "$run_path" ]; then resolve_run "$run_path"; exit 0; fi

# ---- --tail: live progress of a run (read-only) ----
if [ -n "$tail_run" ]; then
  run_dir="$(resolve_run "$tail_run")"
  [ -f "$run_dir/meta.env" ] || die "Run not found: $run_dir (see --runs)."
  case "$tail_lines" in ''|*[!0-9]*) die "--lines needs a number." ;; esac
  if [ -f "$run_dir/DONE" ]; then echo "state: exited ($(sed -n 's/^exit=//p' "$run_dir/DONE"))"; else echo "state: running"; fi
  if [ -s "$run_dir/output.log" ]; then tail -n "$tail_lines" "$run_dir/output.log"
  else echo "(no progress yet: --watch runs have no log, headless runs write progress to output.log)"; fi
  exit 0
fi

# ---- --review: compact info pack for the master ----
if [ -n "$review" ]; then
  run_dir="$(resolve_run "$review")"
  [ -f "$run_dir/meta.env" ] || die "Run not found: $run_dir (see --runs)."
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  code="${worktree_path:-$repo}"
  echo "== Run: $run_dir"
  echo "== Status (reported by the worker)"
  awk '/^## Status/{f=1;next} /^## /{f=0} f && NF' "$run_dir/result.md" 2>/dev/null || echo "(no result.md yet)"
  rounds="$(grep -cE '^=== Round ' "$run_dir/task.txt" 2>/dev/null || true)"; echo "rework rounds: ${rounds:-0}"
  [ -f "$run_dir/gate.log" ] && echo "gate: $(grep -cE blocked "$run_dir/gate.log" || true) block(s)"
  echo "== Verify (re-run independently by the master: the project's verify + the brief's Checks section)"
  [ -n "${accept_file:-}" ] && [ -s "$accept_file" ] && echo "INFO task-specific checks: $(grep -cv '^#' "$accept_file" || true) command(s) ($accept_file)"
  "$OCGO_HOME/ocgo-verify.sh" --run "$run_dir" --as master || true
  if [ -n "$code" ] && git -C "$code" rev-parse --git-dir >/dev/null 2>&1; then
    b="${base_commit:-$(git -C "$code" merge-base HEAD main 2>/dev/null || git -C "$code" merge-base HEAD master 2>/dev/null || echo HEAD~1)}"
    echo "== Commit (${b:0:8}..HEAD)"
    git -C "$code" log --oneline "$b..HEAD" | head -10
    echo "== Diff stat"
    git -C "$code" diff --stat "$b" | tail -25
    "$OCGO_HOME/review-scan.sh" "$code" "$b" "$run_dir/result.md"
  fi
  echo "== Images"
  for c in "$run_dir/evidence/contact.png" "$run_dir/evidence-master/contact.png"; do [ -f "$c" ] && echo "$c"; done
  echo "(look at the contact sheet first; open single images only where in doubt)"
  exit 0
fi

# ---- --verdict: record the review verdict ----
if [ -n "$verdict_run" ]; then
  case "$verdict" in pass|rework|takeover) ;; *) die "verdict must be pass, rework or takeover." ;; esac
  run_dir="$(resolve_run "$verdict_run")"
  [ -f "$run_dir/meta.env" ] || die "Run not found: $run_dir."
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  rounds="$(grep -cE '^=== Round ' "$run_dir/task.txt" 2>/dev/null || true)"
  reason="$(printf '%s' "$task" | tr '\t\n' '  ')"
  printf '\n## %s\nverdict: %s\nrounds: %s\nmodel: %s\nreason: %s\n' "$(date '+%Y-%m-%d %H:%M')" "$verdict" "${rounds:-0}" "$model" "$reason" >> "$run_dir/review.md"
  mkdir -p "$STATE"
  [ -f "$STATE/reviews.tsv" ] || printf 'time\tproject\trun\tmodel\trounds\tverdict\treason\n' > "$STATE/reviews.tsv"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M')" "$slug" "$(basename "$run_dir")" "$model" "${rounds:-0}" "$verdict" "$reason" >> "$STATE/reviews.tsv"
  echo "Written: $run_dir/review.md and $STATE/reviews.tsv"
  exit 0
fi

if [ "$enabled" = 0 ] && [ "$dry" != 1 ]; then
  die "Worker is disabled for this project (enabled=0 in .ocgo/config.sh or OCGO_ENABLED=0). Do the task yourself, or run this one call with OCGO_ENABLED=1."
fi
[ -n "$task" ] || die "Missing task description (or feedback with --resume). See --help."
command -v claude >/dev/null || die "The claude command was not found in PATH."

export_env() {
  # The worker must always go through OpenCode and never use the user's Claude account.
  [ -n "$key" ] || die "Missing Go key: stopping so the worker does not fall back to a Claude account."
  case "$BASE_URL" in https://opencode.ai/*) ;; *) die "BASE_URL is not OpenCode: $BASE_URL" ;; esac
  export CLAUDE_CONFIG_DIR="$OCGO_HOME/claude-home"
  export ANTHROPIC_BASE_URL="$BASE_URL"
  export ANTHROPIC_AUTH_TOKEN="$key"
  # The OpenCode endpoint rejects requests without a session id (400 MissingSessionID, shown by Claude Code as "Authentication error").
  export ANTHROPIC_CUSTOM_HEADERS="x-opencode-session: $session_id"
  unset ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX
  # Claude Code cloud sessions (CCR) inject their own OAuth token, which would replace ANTHROPIC_AUTH_TOKEN
  # and make OpenCode answer 401 "Invalid credential". Drop the host-managed auth switches for the worker only.
  unset CLAUDE_CODE_REMOTE CLAUDE_CODE_USE_CCR_V2 CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST \
        CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR CLAUDE_CODE_SESSION_ACCESS_TOKEN CLAUDE_CODE_WEBSOCKET_AUTH_FILE_DESCRIPTOR
  export ANTHROPIC_SMALL_FAST_MODEL="$model"
  export ANTHROPIC_DEFAULT_SONNET_MODEL="$model" ANTHROPIC_DEFAULT_HAIKU_MODEL="$model" ANTHROPIC_DEFAULT_OPUS_MODEL="$model"
  export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
  export OCGO_HOME OCGO_RUN_DIR="$run_dir" OCGO_PROJECT="$1" OCGO_CODE_DIR="$2" OCGO_ACCEPT="${accept_file:-}" OCGO_BASE_COMMIT="${base_commit:-}"
}

finish() {
  local rc="$1" st
  printf 'exit=%s\ntime=%s\n' "$rc" "$(date '+%Y-%m-%d %H:%M:%S')" > "$run_dir/DONE"
  st="$(status_of "$result")"
  osascript -e "display notification \"$name: ${st:-no status yet}\" with title \"ocgo-worker done\"" >/dev/null 2>&1 || true
  printf '\a' >&2
  echo ">> worker '$name' exited (exit $rc, status: ${st:-not written}). Result: $result" >&2
}

# Pin the permission mode and disable auto mode. The approval dialog preselects "Yes, and switch to auto mode";
# pressing Enter would switch the session to auto, and auto does not go through opencode.ai, so every command would be asked.
# Default is bypassPermissions (no approval prompts); the denylist still blocks hard. Switch back with OCGO_PERMISSION_MODE=acceptEdits.
PERM_MODE="${OCGO_PERMISSION_MODE:-bypassPermissions}"
PIN_SETTINGS="{\"permissions\":{\"defaultMode\":\"$PERM_MODE\",\"disableAutoMode\":\"disable\"}}"

run_claude() {  # $1 = prompt, the rest: extra flags (session)
  local prompt="$1"; shift
  local rc
  set +e
  if [ "$mode" = headless ]; then
    if command -v python3 >/dev/null && [ -f "$OCGO_HOME/ocgo-progress.py" ]; then
      # Progress lines (one per step) in output.log and on stdout; raw events in events.jsonl.
      claude -p "$prompt" "$@" --model "$model" --effort "$effort" --permission-mode "$PERM_MODE" --settings "$PIN_SETTINGS" "${add_args[@]}" \
        --allowedTools "$ALLOWED" --disallowedTools "$DENIED" --output-format stream-json --verbose </dev/null 2>&1 \
        | python3 "$OCGO_HOME/ocgo-progress.py" --events "$run_dir/events.jsonl" | tee -a "$run_dir/output.log"
    else
      claude -p "$prompt" "$@" --model "$model" --effort "$effort" --permission-mode "$PERM_MODE" --settings "$PIN_SETTINGS" "${add_args[@]}" \
        --allowedTools "$ALLOWED" --disallowedTools "$DENIED" </dev/null 2>&1 | tee -a "$run_dir/output.log"
    fi
    rc=${PIPESTATUS[0]}
    [ -s "$result" ] || cp "$run_dir/output.log" "$result"
  else
    claude "$prompt" "$@" --model "$model" --effort "$effort" --permission-mode "$PERM_MODE" --settings "$PIN_SETTINGS" "${add_args[@]}" \
      --allowedTools "$ALLOWED" --disallowedTools "$DENIED"
    rc=$?
  fi
  set -e
  finish "$rc"
  return "$rc"
}

# ---- --resume: hand work back to the same session ----
if [ -n "$resume" ]; then
  case "$resume" in /*) run_dir="$resume" ;; *) run_dir="$runs_dir/$resume" ;; esac
  [ -f "$run_dir/meta.env" ] || die "Run not found: $run_dir (see --runs)."
  # shellcheck disable=SC1091
  . "$run_dir/meta.env"
  if [ -n "$cli_model" ]; then model="$cli_model"; fi
  result="$run_dir/result.md"
  prev="$(grep -cE '^=== Round ' "$run_dir/task.txt" 2>/dev/null || true)"
  round=$(( ${prev:-0} + 2 ))
  add_args=(); for a in "${meta_add_dirs[@]}"; do add_args+=(--add-dir "$a"); done
  prompt="=== Master feedback (round $round) ===
$task

Address the feedback above, in the same directory and branch. When done, OVERWRITE $result using the same template, including the \"## Status\" block."
  if [ "$dry" = 1 ]; then
    printf 'RESUME %s\n  session=%s  cwd=%s  model=%s  mode=%s\n--- prompt ---\n%s\n' "$run_dir" "$session_id" "$meta_cwd" "$model" "$mode" "$prompt"; exit 0
  fi
  [ -n "$key" ] || die "Missing Go key (OCGO_KEY or $KEY_FILE)."
  printf '\n=== Round %s ===\n%s\n' "$round" "$task" >> "$run_dir/task.txt"
  rm -f "$run_dir/DONE" "$run_dir/.gate-count"
  newchecks="$(extract_checks "$task")"
  if [ -n "$newchecks" ]; then
    accept_file="${accept_file:-$STATE/accept/$(basename "$(dirname "$run_dir")")/$(basename "$run_dir").sh}"
    mkdir -p "$(dirname "$accept_file")"; [ -f "$accept_file" ] && chmod 644 "$accept_file"
    printf '# round %s\n%s\n' "$round" "$newchecks" >> "$accept_file"; chmod 444 "$accept_file"
    grep -q '^accept_file=' "$run_dir/meta.env" || printf 'accept_file=%q\n' "$accept_file" >> "$run_dir/meta.env"
  fi
  if [ "$round" -gt 3 ]; then echo "!! Round $round: more than 2 rework rounds. Consider a stronger --model, rewriting the brief, or having the master do it." >&2; fi
  export_env "$project" "${worktree_path:-${repo:-$project}}"; cd "$meta_cwd"
  echo ">> resume '$name' round $round | model=$model | mode=$mode | run=$run_dir" >&2
  run_claude "$prompt" --resume "$session_id"
  exit $?
fi

# ---- New run ----
stamp="$(date +%Y%m%d-%H%M%S)"; run_id="$stamp-$name"; run_dir="$runs_dir/$run_id"; result="$run_dir/result.md"
wt=""; existing=0
if [ "$worktree" = 1 ]; then
  if [ -n "$branch" ]; then
    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then existing=1; fi
  else
    branch="worker/$name"
    if git -C "$repo" show-ref --verify --quiet "refs/heads/$branch"; then branch="worker/$name-$stamp"; fi
  fi
  wt="$STATE/worktrees/$slug/$run_id"
fi
code_dir="${wt:-$repo}"
if [ "$workdir" = project ] || [ -z "$code_dir" ]; then cwd="$PROJECT"; else cwd="$code_dir"; fi
add_dirs=("$run_dir")
if [ -n "$code_dir" ] && [ "$code_dir" != "$cwd" ]; then add_dirs+=("$code_dir"); fi
if [ "$PROJECT" != "$cwd" ] && [ "$PROJECT" != "$repo" ]; then add_dirs+=("$PROJECT"); fi
add_args=(); for a in "${add_dirs[@]}"; do add_args+=(--add-dir "$a"); done

rules=""
if [ -f "$PROJECT/.ocgo/rules.md" ]; then rules="
Project-specific rules ($PROJECT/.ocgo/rules.md):
$(cat "$PROJECT/.ocgo/rules.md")"; fi
if [ -n "$wt" ]; then
  where="- Code: dedicated worktree $wt, branch \`$branch\` (original repo $repo). Work and commit on this branch; do not switch branches and do not edit the original repo."
elif [ -n "$repo" ]; then
  where="- Code: repo $repo. Work on ONE dedicated feature branch for this task; do not commit to main/master."
else
  where="- Working directory: $PROJECT (no git repo)."
fi

prompt="$task

---
Worker conventions:
- You are the worker: do the work yourself (edit code, run tests, commit), then report. The master only reviews, so your report must be enough for the master to re-check it.
- Do exactly what the brief scopes, in the order of its steps if given. Do not refactor, rename, add libraries, edit files outside the scope, or "improve" anything the brief did not ask for. If the brief already chose an approach, follow it. If you think something else or more is needed, write it under 'Unsure / remaining' for the master to decide; do not do it yourself.
$where
- Commit with Conventional Commits: type(scope): summary.
- Only push your own branch, and only when the brief or the project rules ask for it; check for personal data, keys, secrets and proprietary files before pushing. Do not merge, tag/release or force-push.
- If permissions block you, or the work needs a judgment call outside the brief: stop, write status: blocked and the reason. Do not look for another way around.
- Do not report 'done' without evidence.
- Verify yourself before reporting done: if the project has .ocgo/verify.sh, run \`ocgo-verify\` (it prints only a summary; the full log goes to a file), fix until PASS, then paste the 'VERIFY: ...' line into the Evidence section. A hook blocks status: done if you have not verified, verify fails, or the code changed after the last verify. If it still fails after about 3 tries, write status: partial and the reason.
- Do not edit .ocgo/, and do not edit, delete or loosen existing tests, unless the brief allows it. Do not use shortcuts to get past checks (.skip/.only, @ts-ignore, eslint-disable, empty catch, editing CI workflows).
- If you change logic, write or update tests for that change, unless the brief says it is not needed.
- The brief's \"## Checks\" section (if any) holds the commands the master uses for acceptance; ocgo-verify runs them itself. For things GitHub checks via ocgo-check (ci-green, pushed, pr...): if CI is not finished, wait with gh run watch and then verify again.
- When you finish (including when you stop midway), write the report to $result using this template:
  # Result: <task name>
  ## Done
  ## Evidence   (commands run + main output, test/benchmark table if any)
  ## Unsure / remaining
  ## Status
  status: done | partial | blocked
  branch: <branch or ->
  commit: <hash or ->
  ci: <CI run URL or ->
  pr: <PR number or ->$rules"

if [ "$dry" = 1 ]; then
  cat <<EOF
project   = $PROJECT
config    = $( [ -f "$PROJECT/.ocgo/config.sh" ] && echo "$PROJECT/.ocgo/config.sh" || echo "(none)" )
rules     = $( [ -f "$PROJECT/.ocgo/rules.md" ] && echo "$PROJECT/.ocgo/rules.md" || echo "(none)" )
repo      = ${repo:-(none)}
worktree  = ${wt:-(off)}
branch    = ${branch:--} $( [ "$existing" = 1 ] && echo "(exists, will check out)" )
base      = ${base:-HEAD}
cwd       = $cwd
add-dirs  = ${add_dirs[*]}
run_dir   = $run_dir
model     = $model   effort = $effort   mode = $mode
allowed   = $ALLOWED
denied    = $DENIED
--- prompt ---
$prompt
EOF
  exit 0
fi

[ -n "$key" ] || die "Missing Go key. Set OCGO_KEY or write the key to $KEY_FILE (chmod 600)."
mkdir -p "$run_dir" "$OCGO_HOME/claude-home"
if [ -n "$wt" ]; then
  mkdir -p "$(dirname "$wt")"
  if [ "$existing" = 1 ]; then
    git -C "$repo" worktree add "$wt" "$branch" >&2 || die "Could not create a worktree for branch $branch (it may be checked out elsewhere)."
  else
    git -C "$repo" worktree add -b "$branch" "$wt" "${base:-HEAD}" >&2 || die "Could not create worktree $wt."
  fi
fi
base_commit=""
if [ -n "$repo" ]; then base_commit="$(git -C "$repo" rev-parse "${base:-HEAD}" 2>/dev/null || true)"; fi
printf '%s\n' "$task" > "$run_dir/task.txt"
accept_file="$STATE/accept/$slug/$run_id.sh"
checks="$(extract_checks "$task")"
if [ -n "$checks" ]; then mkdir -p "$(dirname "$accept_file")"; printf '%s\n' "$checks" > "$accept_file"; chmod 444 "$accept_file"; fi
session_id="$( { uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid 2>/dev/null || python3 -c 'import uuid;print(uuid.uuid4())' 2>/dev/null; } | tr 'A-Z' 'a-z')"
[ -n "$session_id" ] || die "Could not create a session id (needs uuidgen, /proc/sys/kernel/random/uuid or python3)."
{
  printf 'name=%q\nsession_id=%q\nmodel=%q\nmode=%q\nmeta_cwd=%q\nproject=%q\nrepo=%q\nworktree_path=%q\nbranch=%q\n' \
    "$name" "$session_id" "$model" "$mode" "$cwd" "$PROJECT" "$repo" "$wt" "$branch"
  printf 'base_commit=%q\naccept_file=%q\n' "$base_commit" "$accept_file"
  printf 'meta_add_dirs=('; printf '%q ' "${add_dirs[@]}"; printf ')\n'
  printf 'ALLOWED=%q\nDENIED=%q\n' "$ALLOWED" "$DENIED"
} > "$run_dir/meta.env"

export_env "$PROJECT" "${code_dir:-$PROJECT}"; cd "$cwd"
echo ">> worker '$name' | model=$model | mode=$mode | project=$PROJECT" >&2
echo ">> code=${code_dir:-(none)} ${branch:+| branch=$branch}" >&2
echo ">> run=$run_dir" >&2
run_claude "$prompt" --session-id "$session_id"
