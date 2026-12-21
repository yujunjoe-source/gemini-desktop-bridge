<div align="center">

# ✦ Gemini Desktop Bridge

### 架在「编程 Agent」与「官方 Gemini Desktop」之间的 MCP 桥梁 — 让两边订阅能力与可用权益都不再闲置

[![macOS](https://img.shields.io/badge/macOS-13%2B-000000?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/yujunjoe-source/gemini-desktop-bridge)
[![MCP](https://img.shields.io/badge/MCP-stdio%20%7C%20JSON--RPC%202.0-4285F4?style=for-the-badge)](https://modelcontextprotocol.io/)
[![Python](https://img.shields.io/badge/Python-3.9%2B%20stdlib-3776AB?style=for-the-badge&logo=python&logoColor=white)](https://www.python.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-34A853?style=for-the-badge)](./LICENSE)

**零 API Key · 零私有接口逆向 · 零凭据窃取 · 零抢焦点后台静默执行**

[📖 官网介绍页](https://yujunjoe-source.github.io/gemini-desktop-bridge/) · [🚀 2 分钟安装](#-二2-分钟快速上手macos) · [💬 怎么用最爽](#-三怎么用才最爽直接对你的-ai-说这些话) · [🔄 多账号切换](#-四多-google-账号切换指南安全合规) · [❓ 小白 FAQ](#-五小白常见排雷-faq)

</div>

---

> **🌉 为什么叫 `Bridge（桥梁）`？**
> 很多订阅了 **Google AI Pro** 的开发者同时在用两套产品：一边是 **Antigravity / Codex / Claude Code** 等编程 Agent（写代码、改重构、跑 Debug，额度非常珍贵）；另一边是官方 **Gemini Desktop** 桌面端（自带 Deep Research、超长上下文读 PDF/代码、高清生图等权益，但平时只能手动切窗口操作，常常白白闲置）。
>
> **`Gemini Desktop Bridge` 就是把这两边连通的桥梁**：让你的编程 Agent 专注于写代码、拆任务和决策，把**深度调研、多 PDF 核对、大仓库只读盲审、高清配图**这些独立重活，通过标准 MCP 异步卸载给你已登录的官方 Gemini Desktop——**把两边的产品能力与正常订阅权益都充分用起来，不花额外 API 钱，不弹窗打扰你写代码**。*(注：具体额度归属与限制以 Google 官方产品规则为准，本工具绝不绕过任何配额或授权限制。)*
>
> **English TL;DR**: Many **Google AI Pro** subscribers use both coding agents (Antigravity / Codex / Claude Code) and the official **Gemini Desktop** app, leaving desktop capabilities (Deep Research, long-context PDF/code analysis, image generation) underutilized because they require manual clicking. **Gemini Desktop Bridge** bridges the two via standard local stdio MCP — letting your coding agent offload standalone heavy tasks to your signed-in Gemini Desktop app silently in the background. Zero API keys, zero private endpoints, zero credential scraping.

---

## ✦ 一、它能全自动帮你干哪 6 件最值钱的活？

| 能力 | 自动程度 | 实机验证效果 |
|---|---|---|
| **🌐 公开网络调研** (`research`) | ✅ **100% 全自动** | 自动联网查资料，返回真实 URL 来源与日期，全程后台静默 |
| **🔬 专用 Deep Research** (`deep_research`) | ✅ **100% 全自动** | 自动打开官方 Deep Research → 自动点「开始研究」→ 跑完直接从 Canvas 纯 AX 抓出完整万字长报告（不碰剪贴板） |
| **📑 批量多 PDF 交叉分析** (`pdf_analysis`) | ✅ **100% 全自动** | 原生 `PDFKit` 本地逐页提取（带精确页码）后后台发送，**零权限弹窗、100% 物理只读** |
| **🔍 完整代码库只读盲审** (`code_review`) | ✅ **100% 全自动** | 自动把源码带精确路径与行号只读打包发给 Gemini 找 Bug，**绝不改你仓库一个字节** |
| **🎨 标准生图 + PNG 落盘** (`image`) | ✅ **100% 全自动** | 自动生成并导出 2048×2048 高清 PNG 到任务目录，自动备份并恢复你的剪贴板 |
| **✍️ 独立文本分析 / 评审** (`general`) | ✅ **100% 全自动** | 支持 Standard / Task 双模式，适合长文本评审、文案起草与红队挑刺 |
| **🎬 视频生成** (`video`) | ⚠️ **自动生成，手动点保存** | 自动提交并等视频生成就绪；受 macOS XPC `NSSavePanel` 安全沙箱限制，生成后提醒你顺手点一下「保存」 |

---

## ✦ 二、2 分钟快速上手（macOS）

### 环境要求
- **macOS**（Apple Silicon 或 Intel）
- 已安装并登录官方 **Gemini Desktop** App
- **Python 3.9+** 与 **Xcode Command Line Tools**（没装的话在终端运行 `xcode-select --install`）

### 第 1 步：一键安装
```sh
git clone https://github.com/yujunjoe-source/gemini-desktop-bridge.git
cd gemini-desktop-bridge
chmod +x install.sh
./install.sh
```

`install.sh` 会全自动替你完成：
1. 安装到 `~/.local/share/gemini-desktop-bridge`（自动避开 macOS `~/Documents` 后台沙箱拦截）；
2. 编译 3 个原生 helper（`gemini-ax`、`media-export`、`pdf-extract`）并跑完 13 项单测；
3. 配好开机后台自启（`LaunchAgent`，开机时若 Gemini 还没开会自动静默等待，永不掉线）；
4. **唯一需要你手动点一次的**：自动弹出 **「系统设置 → 辅助功能」** 和 Finder 窗口，把里面的 **`gemini-ax`** 和 **`media-export`** 拖进列表并打开开关，回到终端按回车即可。

### 第 2 步：接入你的 AI 客户端
- **Antigravity**：`install.sh` 自动注册，**重启一次 Antigravity** 即可生效。
- **Codex CLI**：
  ```sh
  codex mcp add gemini-desktop -- /usr/bin/python3 -B "$HOME/.local/share/gemini-desktop-bridge/bridge.py" mcp
  ```
- **Claude Code / Cursor / 其他任意 stdio MCP 客户端**：
  ```json
  {
    "mcpServers": {
      "gemini-desktop": {
        "command": "/usr/bin/python3",
        "args": ["-B", "/Users/YOUR_USERNAME/.local/share/gemini-desktop-bridge/bridge.py", "mcp"]
      }
    }
  }
  ```

### 第 3 步：1 秒体检
```sh
python3 -B ~/.local/share/gemini-desktop-bridge/bridge.py doctor
```
看到 `"ok": true` 与 `"worker_online": true` 即可开用！

---

## ✦ 三、怎么用才最爽？（直接对你的 AI 说这些话）

接好 MCP 后不需要背参数，直接用大白话吩咐你的 AI：

- **万字深度调研**：
  > “用 `gemini-desktop` 的 `deep_research` 帮我深度调研 2026 年主流开源本地向量数据库的架构对比，跑完把报告给我，期间你先继续写代码。”
- **多份 PDF 交叉核算**：
  > “把 `/path/to/q1.pdf`、`/path/to/q2.pdf`、`/path/to/policy.pdf` 通过 `gemini-desktop` 的 `input_files` 丢给它，核对跨文件金额并标出页码。”
- **跨模型只读代码盲审**：
  > “用 `gemini-desktop` 的 `input_dir` 只读审查 `/path/to/my-repo`，找出所有边界 Bug 和精确行号。”
- **高清配图落盘**：
  > “让 `gemini-desktop` 走 `standard` 模式画一张极简科技风封面图，保存为 `cover.png`。”
- **终极隐身摆法**：
  > 把 **Gemini Desktop** 窗口展开放在 **macOS 桌面 2**（别最小化），你在桌面 1 写代码，全程看不见它也绝不会误点。

---

## ✦ 四、多 Google 账号切换指南（安全合规）

本工具**绝不**存账号密码、不读 Cookie/Token、不自动点击登录切号。如果你有多个 Google 账号且某账号用完上限：
1. Bridge 自动识别官方达限提示，将任务标为 `quota_exceeded` 并**自动暂停 Worker**（绝不死循环重试）；
2. 你的主 AI 助手自动先把其他任务分流给别的 Worker，并提醒你；
3. 你自己在 Gemini Desktop 界面手动切换到另一个 Google 账号；
4. 告诉 AI “已切号，帮我 `resume` 一下”（或运行 `python3 -B ~/.local/share/gemini-desktop-bridge/bridge.py resume --account-label acct-2`），常驻 Worker 瞬间恢复继续干活。

---

## ✦ 五、小白常见排雷 FAQ

<details>
<summary><b>Q1：我在 Antigravity 的 /mcp 界面里没看到 gemini-desktop，正常吗？</b></summary>

正常！本地自定义 stdio MCP 在部分 GUI 列表里不单独显示，但底层已完整加载。直接对 AI 说“帮我调一下 `gemini-desktop` 的 `health`”，只要返回 `worker_online: true` 就说明 100% 正常工作。
</details>

<details>
<summary><b>Q2：为什么视频生成完要我手动点一下“保存”？</b></summary>

macOS 的文件保存对话框（`NSSavePanel`）运行在独立的系统安全沙箱进程中，不允许后台程序静默点保存。视频生成完成后会自动通知你顺手点一下保存，不冒充已落盘。
</details>

<details>
<summary><b>Q3：后台跑任务时，我自己切去 Gemini 看了别的对话会打断任务吗？</b></summary>

不会！Bridge 会记录任务对应的侧边栏对话 ID（`sidebar.conversation.*`），收结果时自动切回去读取。
</details>

<details>
<summary><b>Q4：不想用了怎么彻底卸载干净？</b></summary>

运行一行命令即可干净卸载（自动停服务、删 LaunchAgent、移除 AGY MCP 注册）：
```sh
~/.local/share/gemini-desktop-bridge/uninstall.sh
```
</details>

---

## ✦ 六、架构与技术细节（开发者参考）

```mermaid
flowchart LR
    A["AI Agent<br/>(Antigravity / Codex / Claude Code / Cursor)"] -->|"JSON-RPC 2.0 (stdio MCP)"| B["bridge.py mcp"]
    B -->|"Atomic JSON Queue"| C[("spool/jobs/")]
    C --> D["LaunchAgent Worker<br/>(bridge.py worker)"]
    D --> E["gemini-ax<br/>(macOS AX Driver)"]
    D --> F["media-export<br/>(Native PNG Copy)"]
    D --> G["pdf-extract<br/>(PDFKit Read-Only)"]
    E & F --> H["Official Gemini Desktop App<br/>(Signed in by User)"]
```

### 提供的 7 个标准 MCP 工具
`health` · `submit` · `status` · `result` · `list` · `cancel` · `resume`

### Security & Non-Goals
- **纯本地运行**：不开 HTTP 端口、无遥测、无远程共享。
- **零凭据接触**：绝不读取 Cookie、Keychain 或 OAuth Token。
- **零静默扩权**：绝不自动点击系统隐私授权、文件夹控制授权、支付或账号弹窗。
- **路径护栏**：自动拒绝家目录 `~`、根目录 `/`、队列目录 `spool/` 及敏感目录（`.ssh` / `.aws` / `.gnupg` / `.kube` / `.gemini` / `.config` / `Keychains`）。

### Roadmap（跨平台 Driver）
- [x] **macOS 原生 Driver**（Accessibility + PDFKit + AppKit）
- [ ] **外置选择器配置（`selectors.json`）**：随 Gemini Desktop 版本更新秒级适配多语言按钮
- [ ] **Windows Driver**（UI Automation / Playwright CDP，欢迎 PR）
- [ ] **Linux Driver**（Playwright CDP 复用用户已登录本地浏览器，欢迎 PR）

### 👑 推荐搭配：上层多模型首席架构师编排
想要把 `gemini-desktop-bridge` 与你的 **Claude Code / Codex / GLM / DeepSeek / Cursor / Antigravity** 自动编排成一支并行协作、异构交叉互审的 AI 开发团队？欢迎搭配同系列开源项目 👉 **[Agent Architect (`/architect`)](https://github.com/yujunjoe-source/agent-architect)**（内置 [30 秒在线可视化配置器](https://yujunjoe-source.github.io/agent-architect/)）！

---

<div align="center">
MIT License © 2026 · Built with ❤️ for Agent-to-Agent workflows
</div>
