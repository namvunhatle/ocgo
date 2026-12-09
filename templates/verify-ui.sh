#!/usr/bin/env bash
# Verify template for UI projects. Copy to <project>/.ocgo/verify.sh and edit the CONFIG section.
# Needs Playwright in the project: npm i -D playwright
# It: runs the check commands, starts the dev server, screenshots every state × viewport size into EVIDENCE_DIR,
# runs automatic checks (console errors, page fails to load, horizontal scroll, clipped text, tap targets < 44px on touch screens),
# and merges the images into EVIDENCE_DIR/contact.png so the master looks at one image instead of many.
set -uo pipefail

# --- CONFIG ---
# A free port is picked at random each run, so several workers can verify in parallel without clashing.
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
CHECKS=(                                   # checks that need no browser; leave empty if none
  "npx tsc --noEmit"
  "npm run -s lint"
)
DEV_CMD="npm run dev -- --port $PORT"      # leave empty if the server already runs at BASE_URL
export BASE_URL="http://localhost:$PORT"
export STATES="home=/ empty=/?demo=empty long=/?demo=long"   # name=path, separated by spaces
export VIEWPORTS="mobile=390x844 desktop=1440x900"           # name=WIDTHxHEIGHT
export FAIL_ON="console,load,hscroll"      # which problems count as FAIL; the rest (clip,tap) are only WARN
# --- END CONFIG ---

fail=0; i=0
for c in ${CHECKS[@]+"${CHECKS[@]}"}; do
  i=$((i + 1))
  if bash -c "$c" > "$VERIFY_OUT/check-$i.log" 2>&1; then echo "PASS $c"
  else echo "FAIL $c (log: $VERIFY_OUT/check-$i.log)"; tail -5 "$VERIFY_OUT/check-$i.log" | sed 's/^/     /'; fail=1; fi
done

pgid=""
if [ -n "$DEV_CMD" ]; then
  set -m
  bash -c "$DEV_CMD" > "$VERIFY_OUT/dev.log" 2>&1 &
  pgid=$!
  set +m
  trap '[ -n "$pgid" ] && kill -- -"$pgid" 2>/dev/null' EXIT
  for _ in $(seq 1 60); do curl -fsS -o /dev/null "$BASE_URL" 2>/dev/null && break; sleep 1; done
  curl -fsS -o /dev/null "$BASE_URL" 2>/dev/null || { echo "FAIL dev server did not come up at $BASE_URL after 60s (log: $VERIFY_OUT/dev.log)"; exit 1; }
fi

node "$OCGO_HOME/templates/ui-shots.mjs" || fail=1
exit "$fail"
