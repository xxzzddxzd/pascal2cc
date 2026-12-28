#!/usr/bin/env bash
set -euo pipefail

CLAUDE_3P_DIR="$HOME/Library/Application Support/Claude-3p"
BRIDGE_DIR="$CLAUDE_3P_DIR/pascal-bridge"
PLIST_PATH="$HOME/Library/LaunchAgents/local.claude-pascal-bridge.plist"
DESKTOP_CFG="$CLAUDE_3P_DIR/claude_desktop_config.json"

echo "Stopping LaunchAgent..."
launchctl bootout "gui/$(id -u)/local.claude-pascal-bridge" 2>/dev/null || true
rm -f "$PLIST_PATH"

echo "Removing bridge directory..."
rm -rf "$BRIDGE_DIR"

if [[ -f "$DESKTOP_CFG" ]] && command -v node >/dev/null 2>&1; then
  node - "$DESKTOP_CFG" <<'NODE'
const fs = require("node:fs");
const p = process.argv[2];
try {
  const cfg = JSON.parse(fs.readFileSync(p, "utf8"));
  cfg.deploymentMode = "1p";
  fs.writeFileSync(p, JSON.stringify(cfg, null, 2) + "\n", { mode: 0o600 });
} catch {}
NODE
  echo "Switched Claude Desktop deploymentMode back to 1p."
fi

echo "Uninstalled. Restart Claude Desktop to apply."
