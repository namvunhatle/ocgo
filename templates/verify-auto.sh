#!/usr/bin/env bash
# Verify mặc định khi project chưa có .ocgo/verify.sh: tự nhận diện loại project và chạy test, lint, typecheck có sẵn.
# Chỉ chạy những gì project đã khai báo (script trong package.json, công cụ đã cài), không cài thêm gì.
# Muốn khác (thêm UI, bỏ build nặng, không build local...): copy một mẫu trong templates/ thành .ocgo/verify.sh.
set -uo pipefail
fail=0; ran=0; i=0
check() {  # check "<lệnh>"
  i=$((i + 1)); ran=$((ran + 1))
  if bash -c "$1" > "$VERIFY_OUT/check-$i.log" 2>&1; then echo "PASS $1"
  else echo "FAIL $1 (log: $VERIFY_OUT/check-$i.log)"; tail -8 "$VERIFY_OUT/check-$i.log" | sed 's/^/     /'; fail=1; fi
}
have() { command -v "$1" >/dev/null 2>&1; }

# Luôn kiểm: không có lỗi khoảng trắng / dấu xung đột merge trong thay đổi so với nhánh gốc.
base="$(git rev-parse --verify -q origin/main >/dev/null && echo origin/main || (git rev-parse --verify -q main >/dev/null && echo main) || true)"
if [ -n "$base" ]; then check "git diff --check $base...HEAD"; fi

# Node / TypeScript
if [ -f package.json ]; then
  pm=npm
  [ -f pnpm-lock.yaml ] && pm=pnpm; [ -f yarn.lock ] && pm=yarn; { [ -f bun.lockb ] || [ -f bun.lock ]; } && pm=bun
  [ -d node_modules ] || echo "WARN chưa có node_modules: chạy '$pm install' trước nếu cần"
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

# Shell script trong diff: kiểm cú pháp
if [ -n "$base" ]; then
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    case "$f" in *.sh) check "bash -n '$f'" ;; esac
  done < <(git diff --name-only "$base...HEAD" 2>/dev/null)
fi

# Có Xcode project hoặc Gradle mà không có verify.sh riêng: không tự build (nặng, có project cấm build local).
ls ./*.xcodeproj >/dev/null 2>&1 && echo "WARN có Xcode project: thêm lệnh build/test vào .ocgo/verify.sh nếu muốn kiểm"
{ [ -f gradlew ] || ls ./*/gradlew >/dev/null 2>&1; } && echo "WARN có Gradle: không tự build; thêm vào .ocgo/verify.sh hoặc kiểm qua CI (ocgo-check ci-green)"

[ "$ran" -gt 0 ] || echo "WARN không nhận diện được lệnh kiểm nào: dựa vào mục Kiểm tra của brief"
exit "$fail"
