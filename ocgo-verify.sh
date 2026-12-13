#!/usr/bin/env bash
# ocgo-verify — runs the project's .ocgo/verify.sh. The full log goes to a file; the screen only gets a short
# summary (so the master spends few tokens reading it).
#
# Usage:
#   ocgo-verify                              called by the worker while working (reads OCGO_RUN_DIR/OCGO_CODE_DIR/OCGO_PROJECT)
#   ocgo-verify --run <run> [--as master]    the master re-runs it independently on that run's worktree
#   ocgo-verify --dir <code dir> [--project DIR]   standalone, not tied to any run
#
# verify.sh runs with cwd = the code directory and these variables: VERIFY_OUT (extra logs), EVIDENCE_DIR (images), PROJECT, OCGO_HOME.
# Lines starting with "PASS ", "FAIL ", "WARN ", "INFO " go into the summary. verify.sh's exit code decides pass or fail.
# Output: <run>/verify/{full.log,meta} and <run>/evidence/ (master: verify-master/, evidence-master/).
set -euo pipefail
OCGO_HOME="${OCGO_HOME:-$HOME/.config/ocgo}"
# shellcheck disable=SC1091
. "$OCGO_HOME/lib.sh"

run="${OCGO_RUN_DIR:-}"; code="${OCGO_CODE_DIR:-}"; proj="${OCGO_PROJECT:-}"; accept="${OCGO_ACCEPT:-}"; as=worker; cli_run=""
while [ $# -gt 0 ]; do
  case "$1" in
    --run) cli_run="${2:?}"; shift ;;
    --as) as="${2:?}"; shift ;;
    --dir) code="${2:?}"; run=""; shift ;;
    --project) proj="${2:?}"; shift ;;
    -h|--help) awk 'NR>1 && /^#/{print; next} NR>1{exit}' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "ocgo-verify: invalid option: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ -n "$cli_run" ]; then
  run="$cli_run"
  case "$run" in /*) ;; *) [ -d "$run" ] || run="$("$OCGO_HOME/ocgo-worker.sh" --run-path "$run")" ;; esac
  [ -f "$run/meta.env" ] || { echo "ocgo-verify: $run/meta.env not found" >&2; exit 2; }
  # shellcheck disable=SC1091
  . "$run/meta.env"
  proj="$project"; code="${worktree_path:-$repo}"; [ -n "$code" ] || code="$project"; accept="${accept_file:-}"
fi
code="${code:-$PWD}"
if [ -z "$proj" ]; then
  d="$code"; while :; do if [ -d "$d/.ocgo" ]; then proj="$d"; break; fi; [ "$d" = / ] && break; d="$(dirname "$d")"; done
  proj="${proj:-$code}"
fi
verify="$proj/.ocgo/verify.sh"
# No project verify.sh: use the auto-detecting template (test/lint/typecheck by project type).
[ -f "$verify" ] || verify="$OCGO_HOME/templates/verify-auto.sh"

if [ -n "$run" ]; then
  if [ "$as" = master ]; then out="$run/verify-master"; ev="$run/evidence-master"; else out="$run/verify"; ev="$run/evidence"; fi
else
  out="$(mktemp -d)"; ev="$out/evidence"
fi
rm -rf "$out" "$ev"; mkdir -p "$out" "$ev"

fp="$(ocgo_fingerprint "$code")"
set +e
( cd "$code" && VERIFY_OUT="$out" EVIDENCE_DIR="$ev" PROJECT="$proj" OCGO_HOME="$OCGO_HOME" bash "$verify" ) > "$out/full.log" 2>&1
rc=$?
# Task-specific checks (the brief's "## Checks" section; written by the master, the worker cannot edit them).
if [ -n "$accept" ] && [ -s "$accept" ]; then
  echo "INFO --- task-specific checks ($accept)" >> "$out/full.log"
  i=0
  while IFS= read -r c || [ -n "$c" ]; do
    case "$c" in ''|'#'*) continue ;; esac
    i=$((i + 1))
    if ( cd "$code" && PATH="$OCGO_HOME/bin:$PATH" OCGO_BASE_COMMIT="${base_commit:-}" bash -c "$c" ) > "$out/accept-$i.log" 2>&1; then
      grep -E '^(PASS|FAIL|WARN) ' "$out/accept-$i.log" >> "$out/full.log" || echo "PASS [task] $c" >> "$out/full.log"
    else
      grep -E '^FAIL ' "$out/accept-$i.log" >> "$out/full.log" || echo "FAIL [task] $c (log: $out/accept-$i.log)" >> "$out/full.log"
      grep -E '^     ' "$out/accept-$i.log" >> "$out/full.log" || true
      rc=1
    fi
  done < "$accept"
fi
set -e
nimg="$(find "$ev" -name '*.png' ! -name contact.png 2>/dev/null | wc -l | tr -d ' ')"
printf 'exit=%s\nfingerprint=%s\ntime=%s\nevidence=%s\nas=%s\n' "$rc" "$fp" "$(date '+%Y-%m-%d %H:%M:%S')" "$nimg" "$as" > "$out/meta"

lines="$(grep -E '^(PASS|FAIL|WARN|INFO) ' "$out/full.log" || true)"
n="$(printf '%s\n' "$lines" | grep -c . || true)"
# FAIL and WARN first, at most 30 lines.
{ printf '%s\n' "$lines" | grep -E '^FAIL ' || true; printf '%s\n' "$lines" | grep -E '^WARN ' || true; printf '%s\n' "$lines" | grep -E '^(PASS|INFO) ' || true; } | head -30
[ "${n:-0}" -gt 30 ] && echo "... (+$((n - 30)) lines, see full.log)"
if [ "$rc" != 0 ] && ! printf '%s\n' "$lines" | grep -q '^FAIL '; then
  echo "--- last 15 lines of full.log ---"; tail -15 "$out/full.log"
fi
contact=""; [ -f "$ev/contact.png" ] && contact=" · contact: $ev/contact.png"
if [ "$rc" = 0 ]; then verdict=PASS; else verdict=FAIL; fi
echo "VERIFY: $verdict (exit $rc) · $nimg images$contact · log: $out/full.log"
exit "$rc"
