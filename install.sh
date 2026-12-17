#!/usr/bin/env bash
# Installs the Claude Code status line:
#   - copies statusline-command.sh to ~/.claude/
#   - sets the "statusLine" key in ~/.claude/settings.json, leaving every other key alone
# Files that get replaced are backed up first. Usage: bash install.sh [--yes]
set -euo pipefail
cd "$(dirname "$0")"

assume_yes=0
case "${1:-}" in
  "") ;;
  -y|--yes) assume_yes=1 ;;
  *) echo "Usage: bash install.sh [--yes]" >&2; exit 2 ;;
esac

for c in jq git; do
  command -v "$c" >/dev/null 2>&1 || { echo "MISSING: $c (Ubuntu: sudo apt install $c, macOS: brew install $c)" >&2; exit 1; }
done
# Check the bash that "#!/usr/bin/env bash" will resolve to, not the one running this script
if ! bash -c '(( BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 402 ))'; then
  echo "MISSING: bash 4.2+ is required, found $(bash -c 'echo "$BASH_VERSION"') (macOS: brew install bash)" >&2; exit 1
fi

CLAUDE_DIR="$HOME/.claude"
DEST="$CLAUDE_DIR/statusline-command.sh"
SETTINGS="$CLAUDE_DIR/settings.json"
STAMP=$(date +%Y%m%d%H%M%S)
WANTED='{"type":"command","command":"~/.claude/statusline-command.sh","refreshInterval":60}'

mkdir -p "$CLAUDE_DIR"
current=""
if [ -s "$SETTINGS" ]; then
  jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 || { echo "ERROR: $SETTINGS is not a valid JSON object; fix it and run this again." >&2; exit 1; }
  current=$(jq -c '.statusLine // empty' "$SETTINGS")
fi

# Ask before touching anything, so that "no" really leaves the current setup as it was
if [ -n "$current" ] && [ "$current" != "$WANTED" ] && [ "$assume_yes" -eq 0 ]; then
  echo "You already have a status line: $current"
  answer=""
  read -r -p "Replace it? [y/N] " answer || true
  case "$answer" in
    y|Y|yes|YES|Yes) ;;
    *) echo; echo "Nothing was changed. (Use --yes to replace it without the question.)"; exit 1 ;;
  esac
fi

if [ -e "$DEST" ] && ! cmp -s statusline-command.sh "$DEST"; then
  cp "$DEST" "$DEST.backup.$STAMP"
  echo "Backup:    $DEST.backup.$STAMP"
fi
install -m 0755 statusline-command.sh "$DEST"
echo "Installed: $DEST"

if [ "$current" = "$WANTED" ]; then
  echo "Settings:  already up to date"
else
  if [ -s "$SETTINGS" ]; then
    cp "$SETTINGS" "$SETTINGS.backup.$STAMP"
    echo "Backup:    $SETTINGS.backup.$STAMP"
    updated=$(jq --argjson s "$WANTED" '.statusLine = $s' "$SETTINGS")
  else
    updated=$(jq -n --argjson s "$WANTED" '{statusLine: $s}')
  fi
  # Write in place: mv would turn a symlinked settings.json (dotfiles) into a regular file
  printf '%s\n' "$updated" > "$SETTINGS"
  echo "Settings:  statusLine set in $SETTINGS"
fi

# Smoke test with sample input
out=$(jq -n --arg d "$PWD" '{session_id: "install-test", model: {display_name: "Opus 5.5"}, workspace: {current_dir: $d},
  context_window: {context_window_size: 1000000, total_input_tokens: 120000}}' | "$DEST")
rm -f "${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline/ctx-install-test"
case "$out" in
  *"12%"*) echo "Test run:  OK"; echo; echo "Restart Claude Code to see the status line." ;;
  *) echo "Test run:  FAILED, unexpected output: $out" >&2; exit 1 ;;
esac
