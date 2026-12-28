#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PASCAL_API_KEY="${PASCAL_API_KEY:-}"
PASCAL_WORKSPACE_ID="${PASCAL_WORKSPACE_ID:-}"
PASCAL_PROJECT_ID="${PASCAL_PROJECT_ID:-}"
PASCAL_MAX_CREDITS="${PASCAL_MAX_CREDITS:-300}"
PASCAL_MAX_DURATION_SEC="${PASCAL_MAX_DURATION_SEC:-600}"
BRIDGE_HOST="${BRIDGE_HOST:-127.0.0.1}"
BRIDGE_PORT="${BRIDGE_PORT:-18765}"
RESTART_CLAUDE="1"
CONFIGURE_CLAUDE_CODE="1"

usage() {
  cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --api-key <key>           Pascal API key (sk_live_...), or set env PASCAL_API_KEY
  --workspace-id <id>       Optional Pascal workspaceId (personal:... or organization:...)
  --project-id <id>         Optional Pascal projectId (auto-detected if omitted)
  --port <port>             Local bridge port (default: 18765)
  --max-credits <num>       Max credits per Pascal run (default: 300)
  --no-claude-code-settings Skip updating ~/.claude/settings.json
  --no-restart              Do not restart Claude Desktop after installation
  -h, --help                Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --api-key) PASCAL_API_KEY="$2"; shift 2 ;;
    --workspace-id) PASCAL_WORKSPACE_ID="$2"; shift 2 ;;
    --project-id) PASCAL_PROJECT_ID="$2"; shift 2 ;;
    --port) BRIDGE_PORT="$2"; shift 2 ;;
    --max-credits) PASCAL_MAX_CREDITS="$2"; shift 2 ;;
    --no-claude-code-settings) CONFIGURE_CLAUDE_CODE="0"; shift ;;
    --no-restart) RESTART_CLAUDE="0"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

if [[ -z "$PASCAL_API_KEY" ]]; then
  read -r -s -p "Enter your Pascal API key (sk_live_...): " PASCAL_API_KEY
  echo ""
fi

if [[ -z "$PASCAL_API_KEY" ]]; then
  echo "Error: PASCAL_API_KEY is required." >&2
  exit 1
fi

NODE_BIN="$(command -v node || true)"
if [[ -z "$NODE_BIN" ]]; then
  echo "Error: node (v18+) not found in PATH." >&2
  exit 1
fi

CLAUDE_3P_DIR="$HOME/Library/Application Support/Claude-3p"
BRIDGE_DIR="$CLAUDE_3P_DIR/pascal-bridge"
CONFIG_LIB_DIR="$CLAUDE_3P_DIR/configLibrary"
PLIST_PATH="$HOME/Library/LaunchAgents/local.claude-pascal-bridge.plist"
PROFILE_ID="7f4c9a2e-8b3d-4c1f-9a6e-3d5b8c2e1f4a"

mkdir -p "$BRIDGE_DIR" "$CONFIG_LIB_DIR" "$HOME/Library/LaunchAgents"

# 1. Install bridge server
cp "$SCRIPT_DIR/server.mjs" "$BRIDGE_DIR/server.mjs"
chmod 700 "$BRIDGE_DIR/server.mjs"
"$NODE_BIN" --check "$BRIDGE_DIR/server.mjs"

# 2. Write LaunchAgent plist
"$NODE_BIN" - "$PLIST_PATH" "$NODE_BIN" "$BRIDGE_DIR" "$BRIDGE_HOST" "$BRIDGE_PORT" \
  "$PASCAL_API_KEY" "$PASCAL_WORKSPACE_ID" "$PASCAL_PROJECT_ID" "$PASCAL_MAX_CREDITS" "$PASCAL_MAX_DURATION_SEC" <<'NODE'
const fs = require("node:fs");
const [
  plistPath, nodeBin, bridgeDir, host, port,
  apiKey, workspaceId, projectId, maxCredits, maxDuration
] = process.argv.slice(2);

const esc = (s) =>
  String(s)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;");

const envEntries = [
  ["BRIDGE_HOST", host],
  ["BRIDGE_PORT", port],
  ["PASCAL_API_ORIGIN", "https://editor.pascal.app"],
  ["PASCAL_API_KEY", apiKey],
  ["PASCAL_MAX_CREDITS", maxCredits],
  ["PASCAL_MAX_DURATION_SEC", maxDuration],
  ["PASCAL_ENABLE_ASSET_OVERFLOW", "1"],
  ["PASCAL_MAX_CONTEXT_CHARS", "2800000"],
];
if (workspaceId) envEntries.push(["PASCAL_WORKSPACE_ID", workspaceId]);
if (projectId) envEntries.push(["PASCAL_PROJECT_ID", projectId]);

const envXml = envEntries
  .map(([k, v]) => `    <key>${esc(k)}</key>\n    <string>${esc(v)}</string>`)
  .join("\n");

const plist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.claude-pascal-bridge</string>
  <key>ProgramArguments</key>
  <array>
    <string>${esc(nodeBin)}</string>
    <string>${esc(bridgeDir)}/server.mjs</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
${envXml}
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${esc(bridgeDir)}/bridge.log</string>
  <key>StandardErrorPath</key>
  <string>${esc(bridgeDir)}/bridge.log</string>
</dict>
</plist>
`;

fs.writeFileSync(plistPath, plist, { mode: 0o600 });
NODE
chmod 600 "$PLIST_PATH"

# 3. Load LaunchAgent
launchctl bootout "gui/$(id -u)/local.claude-pascal-bridge" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"
sleep 1

# 4. Write Claude Desktop 3P Gateway config (merging existing desktop prefs if present)
"$NODE_BIN" - "$CLAUDE_3P_DIR" "$CONFIG_LIB_DIR" "$PROFILE_ID" "$BRIDGE_HOST" "$BRIDGE_PORT" "$PASCAL_API_KEY" <<'NODE'
const fs = require("node:fs");
const path = require("node:path");

const [claude3pDir, configLibDir, profileId, host, port, apiKey] = process.argv.slice(2);

const desktopCfgPath = path.join(claude3pDir, "claude_desktop_config.json");
let desktopCfg = {};
if (fs.existsSync(desktopCfgPath)) {
  try {
    desktopCfg = JSON.parse(fs.readFileSync(desktopCfgPath, "utf8"));
  } catch {}
}
desktopCfg.deploymentMode = "3p";
fs.writeFileSync(desktopCfgPath, JSON.stringify(desktopCfg, null, 2) + "\n", { mode: 0o600 });

const metaPath = path.join(configLibDir, "_meta.json");
let meta = { appliedId: profileId, entries: [] };
if (fs.existsSync(metaPath)) {
  try {
    meta = JSON.parse(fs.readFileSync(metaPath, "utf8"));
  } catch {}
}
if (!Array.isArray(meta.entries)) meta.entries = [];
if (!meta.entries.some((e) => e && e.id === profileId)) {
  meta.entries.push({ id: profileId, name: "Pascal (editor.pascal.app)" });
}
meta.appliedId = profileId;
fs.writeFileSync(metaPath, JSON.stringify(meta, null, 2) + "\n", { mode: 0o600 });

const profile = {
  inferenceProvider: "gateway",
  inferenceCredentialKind: "static",
  inferenceGatewayBaseUrl: `http://${host}:${port}`,
  inferenceGatewayApiKey: apiKey,
  inferenceGatewayAuthScheme: "bearer",
  inferenceStreamIdleTimeoutSec: 900,
  modelDiscoveryEnabled: false,
  modelPrefer1mContext: true,
  deploymentMode: "3p",
  inferenceModels: [
    {
      name: "claude-opus-5-6",
      labelOverride: "Claude Opus 5.6 (Pascal)",
      anthropicFamilyTier: "opus",
      isFamilyDefault: true,
      supports1m: true,
      prefer1m: true,
      maxEffort: "max",
    },
    {
      name: "claude-opus-5-6-architect-pro",
      labelOverride: "Architect Pro / Opus 5.6 (Pascal Responses)",
      anthropicFamilyTier: "opus",
      isFamilyDefault: false,
      supports1m: true,
      prefer1m: true,
      maxEffort: "max",
    },
    {
      name: "claude-opus-5-6-architect-high",
      labelOverride: "Architect High (Pascal Responses)",
      anthropicFamilyTier: "opus",
      isFamilyDefault: false,
      supports1m: true,
      prefer1m: true,
      maxEffort: "max",
    },
    {
      name: "claude-sonnet-5-6",
      labelOverride: "Claude Sonnet 5.6 (Pascal)",
      anthropicFamilyTier: "sonnet",
      isFamilyDefault: true,
      supports1m: true,
      prefer1m: true,
      maxEffort: "max",
    },
    {
      name: "claude-fable-5-2",
      labelOverride: "Claude Fable 5.2 (Pascal)",
      anthropicFamilyTier: "fable",
      isFamilyDefault: true,
      supports1m: true,
      prefer1m: true,
      maxEffort: "max",
    },
    {
      name: "claude-haiku-5-5",
      labelOverride: "Claude Sonnet 5.6 Fast (Pascal)",
      anthropicFamilyTier: "haiku",
      isFamilyDefault: true,
      supports1m: true,
      prefer1m: true,
      maxEffort: "max",
    },
  ],
};
fs.writeFileSync(
  path.join(configLibDir, `${profileId}.json`),
  JSON.stringify(profile, null, 2) + "\n",
  { mode: 0o600 },
);
NODE

# 5. Optionally update ~/.claude/settings.json with official 1M / 128K limits
if [[ "$CONFIGURE_CLAUDE_CODE" == "1" ]]; then
  mkdir -p "$HOME/.claude"
  "$NODE_BIN" - "$HOME/.claude/settings.json" <<'NODE'
const fs = require("node:fs");
const settingsPath = process.argv[2];
let cfg = {};
if (fs.existsSync(settingsPath)) {
  try {
    cfg = JSON.parse(fs.readFileSync(settingsPath, "utf8"));
  } catch {}
}
cfg.modelSettings = cfg.modelSettings || {};
for (const m of [
  "claude-opus-5-6",
  "claude-opus-5-6-architect-pro",
  "claude-opus-5-6-architect-high",
  "claude-sonnet-5-6",
  "claude-fable-5-2",
  "claude-haiku-5-5",
]) {
  cfg.modelSettings[m] = { ...(cfg.modelSettings[m] || {}), autoCompactWindow: 1000000 };
}
cfg.env = {
  ...(cfg.env || {}),
  CLAUDE_CODE_MAX_CONTEXT_TOKENS: "1000000",
  CLAUDE_CODE_MAX_OUTPUT_TOKENS: "128000",
  CLAUDE_CODE_AUTO_COMPACT_WINDOW: "1000000",
};
fs.writeFileSync(settingsPath, JSON.stringify(cfg, null, 2) + "\n");
NODE
fi

# 6. Health check
echo "Checking bridge health at http://${BRIDGE_HOST}:${BRIDGE_PORT}/health ..."
curl -fsS "http://${BRIDGE_HOST}:${BRIDGE_PORT}/health"
echo ""

# 7. Restart Claude Desktop if requested
if [[ "$RESTART_CLAUDE" == "1" && -d "/Applications/Claude.app" ]]; then
  echo "Restarting Claude Desktop..."
  osascript -e 'tell application "Claude" to quit' 2>/dev/null || true
  for _ in 1 2 3 4 5 6; do
    pgrep -x Claude >/dev/null || break
    sleep 1
  done
  open -a /Applications/Claude.app
fi

echo "Done."
