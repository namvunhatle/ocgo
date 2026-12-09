#!/usr/bin/env bash
# Mẫu verify cho project UI. Copy thành <project>/.ocgo/verify.sh rồi sửa phần CẤU HÌNH.
# Cần Playwright trong project: npm i -D playwright
# Làm: chạy các lệnh kiểm, bật dev server, chụp mọi trạng thái × kích thước màn hình vào EVIDENCE_DIR,
# kiểm tự động (lỗi console, trang không tải, cuộn ngang, chữ bị cắt, vùng chạm < 44px trên màn hình cảm ứng),
# ghép ảnh thành EVIDENCE_DIR/contact.png để master xem một ảnh thay vì nhiều ảnh.
set -uo pipefail

# --- CẤU HÌNH ---
# Port trống chọn ngẫu nhiên mỗi lần chạy, để nhiều worker verify song song không đụng nhau.
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
CHECKS=(                                   # lệnh kiểm không cần trình duyệt; để trống nếu không có
  "npx tsc --noEmit"
  "npm run -s lint"
)
DEV_CMD="npm run dev -- --port $PORT"      # để trống nếu server đã chạy sẵn ở BASE_URL
export BASE_URL="http://localhost:$PORT"
export STATES="home=/ empty=/?demo=empty long=/?demo=long"   # tên=đường dẫn, cách nhau bằng dấu cách
export VIEWPORTS="mobile=390x844 desktop=1440x900"           # tên=rộngxcao
export FAIL_ON="console,load,hscroll"      # lỗi nào tính là FAIL; còn lại (clip,tap) chỉ là WARN
# --- HẾT CẤU HÌNH ---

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
  curl -fsS -o /dev/null "$BASE_URL" 2>/dev/null || { echo "FAIL dev server không lên ở $BASE_URL sau 60s (log: $VERIFY_OUT/dev.log)"; exit 1; }
fi

node "$OCGO_HOME/templates/ui-shots.mjs" || fail=1
exit "$fail"
