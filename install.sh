#!/usr/bin/env bash
# Install ocgo-worker into ~/.config/ocgo, ~/.local/bin and the Claude Code skills dir. Safe to re-run.
#   ./install.sh            desktop / local master: installs skill/ocgo-worker-local (--watch, you approve commands)
#   ./install.sh --cloud    Claude Code cloud session: installs skill/ocgo-worker (--headless, background)
#   --reset-settings        also rewrite the worker settings.json from the template (the old file is saved as settings.json.bak-<time>)
# By default an existing worker settings.json is kept, so your own additions survive a reinstall.
# With no flag, a cloud session (CLAUDE_CODE_REMOTE set) gets the cloud skill, anything else the local one.
set -euo pipefail
variant=""; reset_settings=0
for a in "$@"; do
  case "$a" in
    --cloud) variant=cloud ;;
    --local) variant=local ;;
    --reset-settings) reset_settings=1 ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) echo "install.sh: unknown option $a" >&2; exit 2 ;;
  esac
done
[ -n "$variant" ] || { [ -n "${CLAUDE_CODE_REMOTE:-}" ] && variant=cloud || variant=local; }
here="$(cd "$(dirname "$0")" && pwd)"
dest="${OCGO_HOME:-$HOME/.config/ocgo}"
mkdir -p "$dest/claude-home" "$HOME/.local/bin" "$HOME/.claude/skills/ocgo-worker"
cp "$here"/ocgo-*.sh "$here"/review-scan.sh "$here"/lib.sh "$here"/ocgo-progress.py "$dest"/
cp -r "$here"/hooks "$here"/templates "$dest"/
mkdir -p "$dest/bin" && ln -sf "$dest/ocgo-check.sh" "$dest/bin/ocgo-check"
cp "$here"/bin/ocgo-worker "$HOME/.local/bin/"
if [ "$variant" = cloud ]; then skill_src="$here/skill/ocgo-worker/SKILL.md"; else skill_src="$here/skill/ocgo-worker-local/SKILL.md"; fi
cp "$skill_src" "$HOME/.claude/skills/ocgo-worker/SKILL.md"
chmod +x "$dest"/*.sh "$dest"/ocgo-progress.py "$dest"/hooks/*.sh "$HOME/.local/bin/ocgo-worker"
ln -sf "$dest/ocgo-verify.sh" "$HOME/.local/bin/ocgo-verify"
ln -sf "$dest/ocgo-check.sh" "$HOME/.local/bin/ocgo-check"
# worker settings (deny rules + stop-gate hook), paths for this machine.
# An existing file is kept unless --reset-settings is given; the old one is backed up first.
settings="$dest/claude-home/settings.json"
if [ -f "$settings" ] && [ "$reset_settings" = 0 ]; then
  echo "Kept existing $settings (use --reset-settings to rewrite it from the template)."
else
  if [ -f "$settings" ]; then
    bak="$settings.bak-$(date +%Y%m%d-%H%M%S)"; cp "$settings" "$bak"; echo "Backed up settings to $bak"
  fi
  sed "s#__OCGO_HOME__#$dest#g" "$here/claude-home-settings.template.json" > "$settings"
fi
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "Note: add $HOME/.local/bin to PATH." ;; esac
echo "Installed ($variant skill). Set OCGO_KEY (never commit it). Cloud: ocgo-worker --headless ..."
