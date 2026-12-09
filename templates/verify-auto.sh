#!/usr/bin/env bash
# Default verify when the project has no .ocgo/verify.sh: detects the project type and runs the existing test, lint and typecheck.
# Only runs what the project already declares (package.json scripts, installed tools); installs nothing.
# For anything different (add UI, skip heavy builds, no local build...): copy a template from templates/ to .ocgo/verify.sh.
set -uo pipefail
fail=0; ran=0; i=0
check() {  # check "<command>"
  i=$((i + 1)); ran=$((ran + 1))
  if bash -c "$1" > "$VERIFY_OUT/check-$i.log" 2>&1; then echo "PASS $1"
  else echo "FAIL $1 (log: $VERIFY_OUT/check-$i.log)"; tail -8 "$VERIFY_OUT/check-$i.log" | sed 's/^/     /'; fail=1; fi
}
have() { command -v "$1" >/dev/null 2>&1; }

# Always check: no whitespace errors / merge-conflict markers in the changes against the base branch.
base="$(git rev-parse --verify -q origin/main >/dev/null && echo origin/main || (git rev-parse --verify -q main >/dev/null && echo main) || true)"
if [ -n "$base" ]; then check "git diff --check $base...HEAD"; fi

# Node / TypeScript
if [ -f package.json ]; then
  pm=npm
  [ -f pnpm-lock.yaml ] && pm=pnpm; [ -f yarn.lock ] && pm=yarn; { [ -f bun.lockb ] || [ -f bun.lock ]; } && pm=bun
  [ -d node_modules ] || echo "WARN no node_modules: run '$pm install' first if needed"
  scripts="$(node -e 'const s=require("./package.json").scripts||{};for(const k of Object.keys(s))console.log(k+"\t"+s[k])' 2>/dev/null || true)"
  has_script() { printf '%s\n' "$scripts" | awk -F'\t' -v k="$1" '$1==k && $2 !~ /no test specified/ {f=1} END{exit !f}'; }
  for s in typecheck type-check lint test; do
    if has_script "$s"; then check "$pm run -s $s"; fi
  done
  if [ -f tsconfig.json ] && ! has_script typecheck && ! has_script type-check; then check "npx --no-install tsc --noEmit"; fi
fi

# Python
if [ -f pyproject.toml ] || [ -f setup.py ] || [ -f requirements.txt ]; then
  py="python3"; [ -x .venv/bin/python ] && py=".venv/bin/python"
  if $py -c 'import ruff' >/dev/null 2>&1 || have ruff; then check "ruff check ."; fi
  if grep -qs mypy pyproject.toml setup.cfg mypy.ini; then check "$py -m mypy ."; fi
  if $py -c 'import pytest' >/dev/null 2>&1 && { [ -d tests ] || [ -d test ] || ls ./*_test.py ./test_*.py >/dev/null 2>&1; }; then check "$py -m pytest -q"; fi
fi

# Rust
if [ -f Cargo.toml ] && have cargo; then
  check "cargo test --quiet"
  if cargo clippy --version >/dev/null 2>&1; then check "cargo clippy --quiet -- -D warnings"; fi
fi

# Go
if [ -f go.mod ] && have go; then check "go vet ./..."; check "go test ./..."; fi

# Swift package
if [ -f Package.swift ] && have swift; then check "swift test"; fi

# Shell scripts in the diff: syntax check
if [ -n "$base" ]; then
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    case "$f" in *.sh) check "bash -n '$f'" ;; esac
  done < <(git diff --name-only "$base...HEAD" 2>/dev/null)
fi

# Xcode project or Gradle without its own verify.sh: do not build automatically (heavy; some projects forbid local builds).
ls ./*.xcodeproj >/dev/null 2>&1 && echo "WARN Xcode project found: add build/test commands to .ocgo/verify.sh if you want them checked"
{ [ -f gradlew ] || ls ./*/gradlew >/dev/null 2>&1; } && echo "WARN Gradle found: not built automatically; add it to .ocgo/verify.sh or check via CI (ocgo-check ci-green)"

[ "$ran" -gt 0 ] || echo "WARN no check command detected: relying on the brief's Checks section"
exit "$fail"
