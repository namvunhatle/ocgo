# Shared helpers for ocgo-worker, ocgo-verify and stop-gate. Sourced, not run directly.

# Fingerprint of the code state: HEAD + changed files + diff content. Any code change changes it.
ocgo_fingerprint() {
  local d="$1"
  if git -C "$d" rev-parse --git-dir >/dev/null 2>&1; then
    { git -C "$d" rev-parse HEAD; git -C "$d" status --porcelain; git -C "$d" diff HEAD
      # content of new untracked files (status only reports names, not content)
      git -C "$d" ls-files --others --exclude-standard -z | (cd "$d" && xargs -0 shasum 2>/dev/null)
    } 2>/dev/null | shasum | cut -c1-16
  else
    echo "nogit"
  fi
}

# status in the "## Status" block of result.md (done|partial|blocked), empty if missing.
ocgo_status() { { sed -n 's/^status:[[:space:]]*//p' "$1" 2>/dev/null || true; } | tail -1 | tr -cd 'a-z'; }
