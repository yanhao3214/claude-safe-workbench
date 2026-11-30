# 04｜Claude Code CLI 与隔离版 VS Code 工程配置

> **对应阶段**：本地终端与 IDE 协同（🟢 **实机已验证**）  
> **核心目标**：让终端 `claude` CLI 与图形化 VS Code 插件都**强制走独立通道、独占隔离凭证金库、不污染同终端其他工具（`git`/`curl`/其他 Agent）**，并与日常开发用的普通 VS Code 彻底物理隔离。

---

## 一、为什么终端和 VS Code 比网页版更容易漏 IP？

1. **终端 CLI 不读 Windows 注册表系统代理**：即便你开着主系统代理，很多基于原生二进制或 Node 的命令行工具也依赖环境变量 `HTTP_PROXY` / `HTTPS_PROXY`；而如果你在 PowerShell 里把代理变量设成全局永久变量，同窗口接下来的 `git`、`npm`、`curl`、其他 Agent 全部会被一起拖进隧道。
2. **VS Code 默认单实例合并机制**：如果你平时已经开着一个日常 VS Code（走在日常网络下），此时直接用命令行传 `--proxy-server` 启动第二个普通 VS Code 窗口，Electron 单实例机制会把新窗口直接合并进已有主进程，**直接吞掉你的 `--proxy-server` 参数**！
3. **`--user-data-dir` 并不隔离扩展目录（真实盲点！）**：如果只传 `--user-data-dir` 而不传 `--extensions-dir`，你在隔离版 VS Code 里安装的官方 `Claude Code` 扩展依然会装进共享的 `%USERPROFILE%\.vscode\extensions`，导致日常普通 VS Code 启动时也会顺带加载它。
4. **默认配置目录冲突**：部分第三方 AI 工具或 IDE 包装器会自动向默认的 `%USERPROFILE%\.claude` 写入自定义 hooks 或扫描其中的凭证。

---

## 二、本项目的五重工程隔离方案

### 1. 专属隔离金库 (`CLAUDE_CONFIG_DIR`) + 内置代理兜底
- 通过环境变量 `CLAUDE_CONFIG_DIR` 将真实配置与凭证目录指向独立路径（默认 `%USERPROFILE%\.claude-isolated`，可在 `config/env.local.json` 中自定义）。
- 首次启动时自动生成干净的 `settings.json`（模板见 [`config/claude-vault.settings.example.json`](../config/claude-vault.settings.example.json)），同时在 `env` 字段中直接写死：
  - `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` → `http://127.0.0.1:10890`
  - `NO_PROXY` → `localhost,127.0.0.1,::1`
  - `TZ` → 你的目标时区（如 `America/Los_Angeles`）
  - 禁用遥测：`DISABLE_TELEMETRY=1`、`DISABLE_ERROR_REPORTING=1`、`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`、`DO_NOT_TRACK=1`
- **好处**：哪怕脱离外层启动脚本，只要程序读取这个隔离金库，自身内部依然自带第二道代理和时区兜底；同时保持默认的 `%USERPROFILE%\.claude` 与 `.claude.json` 零凭证残留。

### 2. 抗污染出口预检（解决 `NO_PROXY=*` 屏蔽 `-x` 的坑）
每次经包装器启动前，[`tunnel-lib.ps1`](../scripts/windows/tunnel-lib.ps1) 的 `Test-IsolatedTunnel` 会先拉起守护隧道，并用系统自带的 `System32\curl.exe` 检验出口 IP 必须严格等于 `expectedExitIp` 才允许放行启动。
- **关键细节**：`curl.exe` 强制把 `-q` 放在第一个参数（跳过用户个人 `.curlrc`），并在 `try/finally` 内临时清空进程 `NO_PROXY`/`no_proxy` 同时传 `--noproxy "localhost,127.0.0.1,::1"`——实测即使父终端带有恶意的 `NO_PROXY=*`，探针依然严格走 `127.0.0.1:10890`，绝不绕道误报。

### 3. PowerShell Profile 防漏函数 + `try/finally` 自动还原
将 [`scripts/windows/profile-snippet.ps1`](../scripts/windows/profile-snippet.ps1)（替换 `REPO_ROOT_PATH` 为你本机实际路径）追加到你的两个 PowerShell Profile 中：
- PowerShell 7：`$HOME\Documents\PowerShell\Microsoft.PowerShell_profile.ps1`
- Windows PowerShell 5.1：`$HOME\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1`

以后在任意 PowerShell 敲 `claude`，会自动先验出口再注入隔离环境运行，**退出时由 `try/finally` 瞬间还原父终端所有环境变量**，同窗口后续跑 `git`、`curl` 或其他 AI CLI 零污染！

> [!TIP]
> 当然，光靠 PowerShell Profile 防不住你手误在 CMD、Git Bash 或用 `pwsh -NoProfile` 启动 `claude.exe`——这就是为什么下一章 [`05-firewall-killswitch-and-testing.md`](./05-firewall-killswitch-and-testing.md) 要用 **Windows 防火墙内核级规则**做最终物理兜底的原因！

### 4. 隔离版 VS Code（双目录彻底隔离）
永远通过 [`scripts/windows/启动-VSCode-Claude安全版.bat`](../scripts/windows/启动-VSCode-Claude安全版.bat)（调用 [`start-vscode-claude.ps1`](../scripts/windows/start-vscode-claude.ps1)）打开需要用 Claude Code 扩展的工作区：
- 同时传入 `--user-data-dir` 与 `--extensions-dir`（放在独立目录如 `%USERPROFILE%\.vscode-claude-isolated\extensions`）以及 `--proxy-server="http://127.0.0.1:10890"`；
- 自动初始化独立的 `User\settings.json`（参考 [`config/vscode-isolated.settings.example.json`](../config/vscode-isolated.settings.example.json)），写入 `http.proxy`、`telemetry.telemetryLevel: "off"` 和 `claudeCode.environmentVariables`。

> [!IMPORTANT]
> **装完 VS Code 官方 `Claude Code` 插件后必做一步**：  
> 该扩展内部会自带一份**第二份独立的 `claude.exe`**（路径位于你的隔离扩展目录内）。装好扩展后，务必重新双击一次 [`启用-防火墙物理熔断.bat`](../scripts/windows/启用-防火墙物理熔断.bat)，它会自动扫描并把这个内置 `claude.exe` 也一并锁进 Windows 防火墙！

### 5. 可选：第三方宿主进程防冲突拦截
如果你本机装有会自动探测默认 `~/.claude` 或向子终端注入自定义变量的第三方工具/IDE，可以在 `config/env.local.json` 中填写 `blockedParentProcessRegex`（如某宿主进程名正则）和 `blockedParentEnvPrefix`（环境变量前缀）。`tunnel-lib.ps1` 会在最多 8 层父进程树中检测并直接拒绝在受污染环境中启动 Claude。

---

## 三、登录授权姿势与换机迁移清单

### 激活授权时的安全姿势
1. 运行 [`启动-Claude-Code终端.bat`](../scripts/windows/启动-Claude-Code终端.bat) 或在 PowerShell 敲 `claude`；
2. 当终端提示在浏览器打开 OAuth 登录授权页时，**严禁在普通日常浏览器里点开**——请复制该授权链接，**粘贴回到第 03 章配置好的 AdsPower 隔离浏览器窗口中打开并点击 `Authorize`**；
3. 切勿在系统级或用户级环境变量里长期保留无关的 `ANTHROPIC_API_KEY`（否则 CLI 会优先按 API 计费而不是走你的 Pro/Max 订阅额度）；
4. 切勿运行 `claude --resume` 去恢复旧电脑或旧封禁环境残留的无效会话 ID。

### 10 分钟无损迁移到新电脑 / 公司电脑
1. 把整个 `claude-safe-workbench` 文件夹（或连同你的专属 `env.local.json`、`sing-box.client.local.json` 和 `bin\sing-box.exe`）拷到新电脑（若改用 Wi-Fi 笔记本，记得调整或移除 `bind_interface`）；
2. 新电脑检查不存在旧 `%USERPROFILE%\.claude` / `.claude.json` 残留，调整好系统时区（关自动时区）与定位权限；
3. 安装 Node.js、`@anthropic-ai/claude-code`、AdsPower（登录同一管理账号同步浏览环境）与 VS Code；
4. 运行 `register-tunnel-task.ps1`（它不启用全局 TUN，**通常也不会与公司办公内网 VPN 冲突**），配置 PowerShell Profile，并以管理员运行一次 `启用-防火墙物理熔断.bat`；
5. 双击 `一键环境体检.bat` 看到全绿 `[OK]` 即可衔接使用。*(提示：双机切换时随手合上另一台机器的窗口，避免同一分钟两边并发请求。)*
