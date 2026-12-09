#!/usr/bin/env bash
# Mẫu verify cho project không có UI. Copy thành <project>/.ocgo/verify.sh rồi sửa CHECKS.
# Chạy bởi ocgo-verify với cwd = thư mục code; in PASS/FAIL từng lệnh; exit 1 nếu có lệnh fail.
set -uo pipefail

# --- CẤU HÌNH: mỗi lệnh kiểm một dòng ---
CHECKS=(
  "npm test --silent"
  "npm run -s lint"
)
# --- HẾT CẤU HÌNH ---

fail=0; i=0
for c in ${CHECKS[@]+"${CHECKS[@]}"}; do
  i=$((i + 1))
  if bash -c "$c" > "$VERIFY_OUT/check-$i.log" 2>&1; then echo "PASS $c"
  else echo "FAIL $c (log: $VERIFY_OUT/check-$i.log)"; tail -5 "$VERIFY_OUT/check-$i.log" | sed 's/^/     /'; fail=1; fi
done
exit "$fail"
