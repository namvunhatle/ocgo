#!/usr/bin/env bash
# Stop hook của worker OCGO: không cho worker dừng với status: done khi chưa có bằng chứng verify.
# Chỉ chạy khi có OCGO_RUN_DIR (do ocgo-worker đặt). exit 2 + stderr = chặn dừng, lý do được gửi lại cho worker.
# Sau OCGO_GATE_MAX lần chặn (mặc định 3) thì cho dừng, nhưng hạ status: done → partial và ghi chú lý do.
set -uo pipefail
cat > /dev/null   # bỏ input JSON của hook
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
      sed -i '' 's/^status:[[:space:]]*done/status: partial/' "$res"
      printf '\ngate: hạ xuống partial sau %s lần chặn. Lý do cuối: %s\n' "$max" "$1" >> "$res"
    fi
    log "cho dừng sau $max lần chặn, hạ partial: $1"
    exit 0
  fi
  log "chặn $n/$max: $1"
  echo "[ocgo gate $n/$max] $1" >&2
  exit 2
}

st="$(ocgo_status "$res")"
[ -n "$st" ] || block "Chưa có $res với khối '## Trạng thái' (status: done | partial | blocked). Cần hỏi master hay người dùng thì ghi status: blocked kèm câu hỏi."
if [ "$st" != done ]; then log "cho dừng: status $st"; exit 0; fi

code="${OCGO_CODE_DIR:-${OCGO_PROJECT:-}}"
# Luôn đòi verify: ocgo-verify chạy .ocgo/verify.sh (hoặc mẫu tự nhận diện) + mục Kiểm tra của brief.
m="$run/verify/meta"
[ -f "$m" ] || block "status: done nhưng chưa chạy verify. Chạy 'ocgo-verify', sửa đến khi PASS, rồi dán dòng 'VERIFY: ...' vào mục Bằng chứng."
ex="$(sed -n 's/^exit=//p' "$m")"
[ "$ex" = 0 ] || block "verify đang FAIL (exit $ex). Đọc $run/verify/full.log, sửa (không sửa .ocgo/, test có sẵn hay mục Kiểm tra để qua), chạy lại 'ocgo-verify'. CI chưa xong thì chờ bằng 'gh run watch <id>' rồi chạy lại. Không sửa được thì ghi status: partial và lý do."
fp="$(sed -n 's/^fingerprint=//p' "$m")"
[ "$(ocgo_fingerprint "$code")" = "$fp" ] || block "Code đã đổi sau lần verify cuối. Chạy lại 'ocgo-verify' rồi cập nhật mục Bằng chứng."
ev_lines="$(awk '/^## Bằng chứng/{f=1;next} /^## /{f=0} f && NF' "$res" 2>/dev/null | wc -l | tr -d ' ')"
[ "${ev_lines:-0}" -ge 1 ] || block "Mục '## Bằng chứng' trống. Dán dòng 'VERIFY: ...' và lệnh/output chính."
log "cho dừng: done, bằng chứng đạt"
exit 0
