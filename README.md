# pascal2cc

## 环境要求

- macOS（支持 Claude Desktop 3P Gateway 模式）
- Node.js 18+（无第三方 npm 依赖）
- 有效的 Pascal API Key（在 `https://editor.pascal.app/settings` 创建，形如 `sk_live_...`），且账号下至少已有 1 个 Pascal 项目与可用付费积分

---

## 安装

### 方式一：一键脚本安装（推荐）

```bash
git clone https://github.com/xxzzddxzd/pascal2cc.git
cd pascal2cc
chmod +x install.sh uninstall.sh
./install.sh --api-key "sk_live_YOUR_PASCAL_API_KEY"
```

可选参数：

```bash
./install.sh \
  --api-key "sk_live_YOUR_PASCAL_API_KEY" \
  --workspace-id "personal:YOUR_USER_ID" \
  --project-id "project_YOUR_PROJECT_ID" \
  --port 18765 \
  --max-credits 300
```

- 未传 `--workspace-id` / `--project-id` 时，服务会自动读取账号下第一个项目及对应工作区。
- 添加 `--no-claude-code-settings` 可跳过修改 `~/.claude/settings.json`。
- 添加 `--no-restart` 可跳过自动重启 Claude Desktop。

### 方式二：手动运行桥接

```bash
export PASCAL_API_KEY="sk_live_YOUR_PASCAL_API_KEY"
# 可选：
# export PASCAL_WORKSPACE_ID="personal:YOUR_USER_ID"
# export PASCAL_PROJECT_ID="project_YOUR_PROJECT_ID"
# export BRIDGE_PORT="18765"
# export PASCAL_MAX_CREDITS="300"
# export PASCAL_ENABLE_ASSET_OVERFLOW="1"
# export PASCAL_MAX_CONTEXT_CHARS="2800000"

node server.mjs
```

手动配置模板见 `config/` 目录：

- `config/claude-3p-profile.example.json`：复制到 `~/Library/Application Support/Claude-3p/configLibrary/<uuid>.json`，并在 `_meta.json` 指向该 `<uuid>`，同时在 `~/Library/Application Support/Claude-3p/claude_desktop_config.json` 中设置 `"deploymentMode": "3p"`。
- `config/claude-code-settings.example.json`：合并到 `~/.claude/settings.json`。
- `config/launchd.example.plist`：替换路径和 Key 后放到 `~/Library/LaunchAgents/local.claude-pascal-bridge.plist` 并用 `launchctl bootstrap gui/$(id -u) ...` 加载。

---

## 使用说明

### 1. 在 Claude Desktop 中使用

安装完成并重启 Claude Desktop 后，在模型选择器中直接选择：

- `Claude Opus 5.6 (Pascal)`（`claude-opus-5-6`，走 Automations + 项目文件 1M 上下文）
- `Architect Pro / Opus 5.6 (Pascal Responses)`（`claude-opus-5-6-architect-pro`，走 `/api/v1/responses` + `previous_response_id`）
- `Architect High (Pascal Responses)`（`claude-opus-5-6-architect-high`，走 `/api/v1/responses` + `previous_response_id`）
- `Claude Sonnet 5.6 (Pascal)`（`claude-sonnet-5-6`）
- `Claude Fable 5.2 (Pascal)`（`claude-fable-5-2`）
- `Claude Sonnet 5.6 Fast (Pascal)`（`claude-haiku-5-5` → `claude-sonnet-5-6` low effort）

### 2. 在 Claude Code CLI 或其他 Anthropic 协议客户端中使用

```bash
export ANTHROPIC_BASE_URL="http://127.0.0.1:18765"
export ANTHROPIC_AUTH_TOKEN="sk_live_YOUR_PASCAL_API_KEY"
claude --model claude-opus-5-6
```

也可直接用 `curl` 测试：

```bash
curl http://127.0.0.1:18765/health

curl -N -X POST http://127.0.0.1:18765/v1/messages \
  -H "Authorization: Bearer sk_live_YOUR_PASCAL_API_KEY" \
  -H "anthropic-version: 2023-06-01" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "claude-opus-5-6",
    "max_tokens": 1024,
    "stream": true,
    "messages": [{"role": "user", "content": "Hello"}]
  }'
```

### 3. 环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `BRIDGE_HOST` | `127.0.0.1` | 本地监听地址 |
| `BRIDGE_PORT` | `18765` | 本地监听端口 |
| `PASCAL_API_ORIGIN` | `https://editor.pascal.app` | Pascal 服务地址 |
| `PASCAL_API_KEY` | 空（可由请求头传入） | 默认 Pascal API Key |
| `PASCAL_WORKSPACE_ID` | 自动探测 | 工作区 ID（`personal:...` / `organization:...`） |
| `PASCAL_PROJECT_ID` | 自动探测 | 无工作区时的默认回退 Pascal 项目 ID |
| `PASCAL_AUTO_PROJECT_PER_WORKSPACE` | `1` | 根据 Claude Code 当前工作区目录自动查找/创建对应私有 Pascal 项目（如 `cc:项目名`），隔离不同项目的会话与并发锁（设为 `0` 统一使用默认项目） |
| `PASCAL_AUTO_PROJECT_PREFIX` | `cc:` | 自动创建的 Pascal 项目名称前缀 |
| `PASCAL_ROTATE_PROJECT_ON_COMPACT` | `1` | 检测到 Claude Code `/compact` 或高 token 项目开启新会话时，自动轮换到 `cc:项目名-r2/-r3` 新线程（设为 `0` 关闭） |
| `PASCAL_ROTATE_PROJECT_TOKENS` | `260000` | 同一项目开启新会话时触发自动轮换新线程的输入 token 阈值（设为 `0` 仅在 `/compact` 时轮换） |
| `PASCAL_MAX_CREDITS` | `300` | 单次运行最大积分上限 |
| `PASCAL_ARCHITECT_PRO_MAX_CREDITS` | 空（不设上限） | `architect-pro` 专用单次积分上限（留空以避免最坏情况预检直接返回 `incomplete`） |
| `PASCAL_MAX_DURATION_SEC` | `600` | 单次运行超时时间（秒） |
| `PASCAL_MAX_SLOTS` | `5` | 单个模型/档位的 Saved Automation 槽位数（每槽 60 次/小时，满额自动轮换） |
| `PASCAL_ENABLE_ASSET_OVERFLOW` | `1` | 超过 32 KB 时自动通过临时项目文件传递完整上下文（支持最高 ~1M tokens；设为 `0` 仅走 32 KB 内联） |
| `PASCAL_MAX_CONTEXT_CHARS` | `2800000` | 项目文件模式最大上下文字符数（约 900K–1M tokens） |
| `PASCAL_FULL_RECENT_TOOL_TURNS` | `3` | 项目文件模式下原样无截断保留的最近工具返回轮数（更早轮次保留完整对话、折叠旧文件正文） |
| `INTERCEPT_AUTO_MODE_CLASSIFIER` | `1` | 本地放行 Claude Code Auto Mode 分类器请求（设为 `0` 关闭） |

### 4. 常用维护命令

```bash
# 查看运行日志
tail -f "$HOME/Library/Application Support/Claude-3p/pascal-bridge/bridge.log"

# 重启后台桥接服务
launchctl kickstart -k "gui/$(id -u)/local.claude-pascal-bridge"

# 卸载并切回 Claude Desktop 原官方账号（1P）
./uninstall.sh
```
