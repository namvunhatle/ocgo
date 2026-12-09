#!/usr/bin/env bash
# Cài ocgo-worker vào ~/.config/ocgo, ~/.local/bin và skill của Claude Code.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dest="$HOME/.config/ocgo"
mkdir -p "$dest" "$HOME/.local/bin" "$HOME/.claude/skills/ocgo-worker"
cp -r "$here"/ocgo-*.sh "$here"/review-scan.sh "$here"/lib.sh "$here"/hooks "$here"/templates "$dest"/
mkdir -p "$dest/bin" && cp "$here"/bin/ocgo-check "$dest/bin/"
cp "$here"/bin/ocgo-worker "$HOME/.local/bin/"
cp "$here"/skill/ocgo-worker/SKILL.md "$HOME/.claude/skills/ocgo-worker/"
chmod +x "$dest"/*.sh "$dest"/hooks/*.sh "$dest"/bin/* "$HOME/.local/bin/ocgo-worker"
echo "Đã cài. Đặt OCGO_KEY (secret) hoặc ghi key vào $dest/key (chmod 600). Trên cloud chạy: ocgo-worker --headless ..."
