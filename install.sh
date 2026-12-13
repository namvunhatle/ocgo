#!/usr/bin/env bash
# Install ocgo-worker into ~/.config/ocgo, ~/.local/bin and the Claude Code skills dir. Safe to re-run.
#   ./install.sh            desktop / local master: installs skill/ocgo-worker-local (--watch, you approve commands)
#   ./install.sh --cloud    Claude Code cloud session: installs skill/ocgo-worker (--headless, background)
# With no flag, a cloud session (CLAUDE_CODE_REMOTE set) gets the cloud skill, anything else the local one.
set -euo pipefail
variant=""
for a in "$@"; do
  case "$a" in
    --cloud) variant=cloud ;;
    --local) variant=local ;;
    -h|--help) sed -n '2,5p' "$0"; exit 0 ;;
    *) echo "install.sh: unknown option $a" >&2; exit 2 ;;
  esac
done
[ -n "$variant" ] || { [ -n "${CLAUDE_CODE_REMOTE:-}" ] && variant=cloud || variant=local; }
here="$(cd "$(dirname "$0")" && pwd)"
dest="${OCGO_HOME:-$HOME/.config/ocgo}"
mkdir -p "$dest/claude-home" "$HOME/.local/bin" "$HOME/.claude/skills/ocgo-worker"
cp "$here"/ocgo-*.sh "$here"/review-scan.sh "$here"/lib.sh "$dest"/
cp -r "$here"/hooks "$here"/templates "$dest"/
mkdir -p "$dest/bin" && ln -sf "$dest/ocgo-check.sh" "$dest/bin/ocgo-check"
cp "$here"/bin/ocgo-worker "$HOME/.local/bin/"
if [ "$variant" = cloud ]; then skill_src="$here/skill/ocgo-worker/SKILL.md"; else skill_src="$here/skill/ocgo-worker-local/SKILL.md"; fi
cp "$skill_src" "$HOME/.claude/skills/ocgo-worker/SKILL.md"
chmod +x "$dest"/*.sh "$dest"/hooks/*.sh "$HOME/.local/bin/ocgo-worker"
ln -sf "$dest/ocgo-verify.sh" "$HOME/.local/bin/ocgo-verify"
ln -sf "$dest/ocgo-check.sh" "$HOME/.local/bin/ocgo-check"
# worker settings (deny rules + stop-gate hook), paths for this machine
sed "s#__OCGO_HOME__#$dest#g" "$here/claude-home-settings.template.json" > "$dest/claude-home/settings.json"
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "Note: add $HOME/.local/bin to PATH." ;; esac
echo "Installed ($variant skill). Set OCGO_KEY (never commit it). Cloud: ocgo-worker --headless ..."
