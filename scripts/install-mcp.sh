#!/bin/zsh
# Builds Momentum's MCP server and registers it with Claude Code for every project, so Claude can
# read and change your goals: "add a goal to read 20 pages a day", "log 30 minutes on Git Course".
#
# Usage:
#   scripts/install-mcp.sh                       build, install and register it
#   scripts/install-mcp.sh --sync-folder PATH    the same, for a sync folder other than iCloud Drive/Momentum
#   scripts/install-mcp.sh --uninstall           unregister it and remove it
#
# It works through Momentum's sync folder, as one more device (it shows in Settings → Sync), so
# turn sync on in the app first. The binary lives in ~/Library/Application Support/Momentum MCP.
set -euo pipefail
cd "${0:A:h}/.."

DEST="$HOME/Library/Application Support/Momentum MCP"
BIN="$DEST/momentum-mcp"
NAME=momentum

if [[ "${1:-}" == --uninstall ]]; then
  claude mcp remove --scope user "$NAME" >/dev/null 2>&1 || true
  rm -f "$BIN"
  print "Removed the Momentum MCP server. Its copy in the sync folder goes stale and is ignored; delete it there if you like."
  exit 0
fi

folder_args=()
if [[ "${1:-}" == --sync-folder ]]; then
  [[ -d "${2:-}" ]] || { print -u2 "No folder at ${2:-}"; exit 64; }
  folder_args=(--sync-folder "${2:A}")
elif [[ ! -d "$HOME/Library/Mobile Documents/com~apple~CloudDocs/Momentum" ]]; then
  print -u2 "There's no iCloud Drive/Momentum folder. Turn on sync in Momentum's settings, or pass --sync-folder PATH."
  exit 1
fi

swift build -c release --product momentum-mcp --package-path Packages/MomentumKit
mkdir -p "$DEST"
cp Packages/MomentumKit/.build/release/momentum-mcp "$BIN"

command -v claude >/dev/null || { print -u2 "Built $BIN, but the claude command isn't installed to register it."; exit 1; }
claude mcp remove --scope user "$NAME" >/dev/null 2>&1 || true
claude mcp add --scope user "$NAME" -- "$BIN" "${folder_args[@]}"
print "Installed. Start a new Claude Code session and ask it to add or log something in Momentum."
