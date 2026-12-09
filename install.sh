#!/usr/bin/env bash
# Install ocgo-worker into ~/.config/ocgo, ~/.local/bin and the Claude Code skills dir. Safe to re-run.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
dest="${OCGO_HOME:-$HOME/.config/ocgo}"
mkdir -p "$dest/claude-home" "$HOME/.local/bin" "$HOME/.claude/skills/ocgo-worker"
cp "$here"/ocgo-*.sh "$here"/review-scan.sh "$here"/lib.sh "$dest"/
cp -r "$here"/hooks "$here"/templates "$dest"/
mkdir -p "$dest/bin" && cp "$here"/bin/ocgo-check "$dest/bin/"
cp "$here"/bin/ocgo-worker "$HOME/.local/bin/"
cp "$here"/skill/ocgo-worker/SKILL.md "$HOME/.claude/skills/ocgo-worker/"
chmod +x "$dest"/*.sh "$dest"/hooks/*.sh "$dest"/bin/* "$HOME/.local/bin/ocgo-worker"
ln -sf "$dest/ocgo-verify.sh" "$HOME/.local/bin/ocgo-verify"
ln -sf "$dest/ocgo-check.sh" "$HOME/.local/bin/ocgo-check"
# worker settings (deny rules + stop-gate hook), paths for this machine
sed "s#__OCGO_HOME__#$dest#g" "$here/claude-home-settings.template.json" > "$dest/claude-home/settings.json"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "Note: add $HOME/.local/bin to PATH." ;; esac
echo "Installed. Set OCGO_KEY (never commit it). Cloud: ocgo-worker --headless ..."
