#!/usr/bin/env bash
# Stop hook of the OCGO worker: do not let the worker stop with status: done without verify evidence.
# Only runs when OCGO_RUN_DIR is set (by ocgo-worker). exit 2 + stderr = block stop; the reason is sent back to the worker.
# After OCGO_GATE_MAX blocks (default 3) it lets the worker stop, but downgrades status: done -> partial and notes why.
set -uo pipefail
cat > /dev/null   # discard the hook JSON input
run="${OCGO_RUN_DIR:-}"
[ -n "$run" ] && [ -d "$run" ] || exit 0
OCGO_HOME="${OCGO_HOME:-$HOME/.config/ocgo}"
# shellcheck disable=SC1091
. "$OCGO_HOME/lib.sh"

max="${OCGO_GATE_MAX:-3}"
cnt_file="$run/.gate-count"
n="$(cat "$cnt_file" 2>/dev/null || echo 0)"
res="$run/result.md"
log() { printf '%s %s\n' "$(date '+%H:%M:%S')" "$1" >> "$run/gate.log"; }

block() {
  n=$((n + 1)); echo "$n" > "$cnt_file"
  if [ "$n" -gt "$max" ]; then
    if [ -f "$res" ]; then
      sed 's/^status:[[:space:]]*done/status: partial/' "$res" > "$res.tmp" && mv "$res.tmp" "$res"
      printf '\ngate: downgraded to partial after %s blocks. Last reason: %s\n' "$max" "$1" >> "$res"
    fi
    log "allowed stop after $max blocks, downgraded to partial: $1"
    exit 0
  fi
  log "blocked $n/$max: $1"
  echo "[ocgo gate $n/$max] $1" >&2
  exit 2
}

st="$(ocgo_status "$res")"
[ -n "$st" ] || block "No $res with a '## Status' block (status: done | partial | blocked). If you need to ask the master or the user, write status: blocked with the question."
if [ "$st" != done ]; then log "allowed stop: status $st"; exit 0; fi

code="${OCGO_CODE_DIR:-${OCGO_PROJECT:-}}"
# Always require verify: ocgo-verify runs .ocgo/verify.sh (or an auto-detected template) + the brief's Checks section.
m="$run/verify/meta"
[ -f "$m" ] || block "status: done but verify has not run. Run 'ocgo-verify', fix until PASS, then paste the 'VERIFY: ...' line into the Evidence section."
ex="$(sed -n 's/^exit=//p' "$m")"
[ "$ex" = 0 ] || block "verify is FAILING (exit $ex). Read $run/verify/full.log, fix the code (do not edit .ocgo/, existing tests or the Checks section to get past it), then re-run 'ocgo-verify'. If CI is not finished, wait with 'gh run watch <id>' and re-run. If you cannot fix it, write status: partial and the reason."
fp="$(sed -n 's/^fingerprint=//p' "$m")"
[ "$(ocgo_fingerprint "$code")" = "$fp" ] || block "Code changed since the last verify. Re-run 'ocgo-verify' and update the Evidence section."
ev_lines="$(awk '/^## (Evidence|Bằng chứng)/{f=1;next} /^## /{f=0} f && NF' "$res" 2>/dev/null | wc -l | tr -d ' ')"
[ "${ev_lines:-0}" -ge 1 ] || block "The '## Evidence' section is empty. Paste the 'VERIFY: ...' line and the main commands/output."
log "allowed stop: done, evidence OK"
exit 0
