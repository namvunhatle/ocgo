#!/usr/bin/env bash
# Verify template for projects without UI. Copy to <project>/.ocgo/verify.sh and edit CHECKS.
# Run by ocgo-verify with cwd = the code directory; prints PASS/FAIL per command; exits 1 if any fails.
set -uo pipefail

# --- CONFIG: one check command per line ---
CHECKS=(
  "npm test --silent"
  "npm run -s lint"
)
# --- END CONFIG ---

fail=0; i=0
for c in ${CHECKS[@]+"${CHECKS[@]}"}; do
  i=$((i + 1))
  if bash -c "$c" > "$VERIFY_OUT/check-$i.log" 2>&1; then echo "PASS $c"
  else echo "FAIL $c (log: $VERIFY_OUT/check-$i.log)"; tail -5 "$VERIFY_OUT/check-$i.log" | sed 's/^/     /'; fail=1; fi
done
exit "$fail"
