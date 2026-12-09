# Hàm dùng chung cho ocgo-worker, ocgo-verify và stop-gate. Được source, không chạy trực tiếp.

# Dấu vân tay trạng thái code: HEAD + file đã đổi + nội dung diff. Đổi code là đổi dấu.
ocgo_fingerprint() {
  local d="$1"
  if git -C "$d" rev-parse --git-dir >/dev/null 2>&1; then
    { git -C "$d" rev-parse HEAD; git -C "$d" status --porcelain; git -C "$d" diff HEAD
      # nội dung file mới chưa track (status chỉ báo tên, không báo nội dung)
      git -C "$d" ls-files --others --exclude-standard -z | (cd "$d" && xargs -0 shasum 2>/dev/null)
    } 2>/dev/null | shasum | cut -c1-16
  else
    echo "nogit"
  fi
}

# status trong khối "## Trạng thái" của result.md (done|partial|blocked), rỗng nếu chưa có.
ocgo_status() { { sed -n 's/^status:[[:space:]]*//p' "$1" 2>/dev/null || true; } | tail -1 | tr -cd 'a-z'; }
