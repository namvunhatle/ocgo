#!/usr/bin/env bash
# ocgo-verify — chạy .ocgo/verify.sh của project. Log đầy đủ ghi ra file, màn hình chỉ in tóm tắt ngắn
# (để master đọc tốn ít token).
#
# Dùng:
#   ocgo-verify                              worker gọi trong lúc làm (đọc OCGO_RUN_DIR/OCGO_CODE_DIR/OCGO_PROJECT)
#   ocgo-verify --run <run> [--as master]    master chạy lại độc lập trên worktree của lần chạy đó
#   ocgo-verify --dir <thư mục code> [--project DIR]   chạy rời, không gắn với lần chạy nào
#
# verify.sh chạy với cwd = thư mục code, và các biến: VERIFY_OUT (log phụ), EVIDENCE_DIR (ảnh), PROJECT, OCGO_HOME.
# Dòng bắt đầu bằng "PASS ", "FAIL ", "WARN ", "INFO " được đưa vào tóm tắt. Exit code của verify.sh quyết định đạt hay không.
# Kết quả: <run>/verify/{full.log,meta} và <run>/evidence/ (master: verify-master/, evidence-master/).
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
    -h|--help) sed -n '2,13p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "ocgo-verify: tuỳ chọn không hợp lệ: $1" >&2; exit 2 ;;
  esac
  shift
done

if [ -n "$cli_run" ]; then
  run="$cli_run"
  case "$run" in /*) ;; *) [ -d "$run" ] || run="$("$OCGO_HOME/ocgo-worker.sh" --run-path "$run")" ;; esac
  [ -f "$run/meta.env" ] || { echo "ocgo-verify: không thấy $run/meta.env" >&2; exit 2; }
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
# Project chưa có verify.sh riêng: dùng mẫu tự nhận diện (test/lint/typecheck theo loại project).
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
# Kiểm tra riêng của việc này (mục "## Kiểm tra" trong brief, master viết, worker không sửa được).
if [ -n "$accept" ] && [ -s "$accept" ]; then
  echo "INFO --- kiểm tra riêng của việc ($accept)" >> "$out/full.log"
  i=0
  while IFS= read -r c || [ -n "$c" ]; do
    case "$c" in ''|'#'*) continue ;; esac
    i=$((i + 1))
    if ( cd "$code" && PATH="$OCGO_HOME/bin:$PATH" bash -c "$c" ) > "$out/accept-$i.log" 2>&1; then
      grep -E '^(PASS|FAIL|WARN) ' "$out/accept-$i.log" >> "$out/full.log" || echo "PASS [việc] $c" >> "$out/full.log"
    else
      grep -E '^FAIL ' "$out/accept-$i.log" >> "$out/full.log" || echo "FAIL [việc] $c (log: $out/accept-$i.log)" >> "$out/full.log"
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
# FAIL và WARN lên trước, tối đa 30 dòng.
{ printf '%s\n' "$lines" | grep -E '^FAIL ' || true; printf '%s\n' "$lines" | grep -E '^WARN ' || true; printf '%s\n' "$lines" | grep -E '^(PASS|INFO) ' || true; } | head -30
[ "${n:-0}" -gt 30 ] && echo "... (+$((n - 30)) dòng, xem full.log)"
if [ "$rc" != 0 ] && ! printf '%s\n' "$lines" | grep -q '^FAIL '; then
  echo "--- 15 dòng cuối full.log ---"; tail -15 "$out/full.log"
fi
contact=""; [ -f "$ev/contact.png" ] && contact=" · contact: $ev/contact.png"
if [ "$rc" = 0 ]; then verdict=PASS; else verdict=FAIL; fi
echo "VERIFY: $verdict (exit $rc) · $nimg ảnh$contact · log: $out/full.log"
exit "$rc"
