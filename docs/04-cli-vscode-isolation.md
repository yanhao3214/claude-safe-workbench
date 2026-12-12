# 04｜Claude Code CLI 与隔离版 VS Code 工程配置

> **对应阶段**：本地终端与 IDE 协同。既有部署经验与本次通用脚本的离线测试分开记录；换机、升级后仍须完成第 05 章实机验收。
> **核心目标**：让 CLI 与隔离版 VS Code 使用独立代理和凭证目录，启动时拒绝不完整配置，退出后还原父终端环境。独立目录不是操作系统沙箱，子进程的网络与文件权限需要另行约束。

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
- 首次启动前运行下文的模式切换脚本生成 `settings.json`。启动器核验现有配置，缺项或被改写时拒绝启动，不静默降级。`env` 字段固定当前实例的：
  - `HTTP_PROXY` / `HTTPS_PROXY` / `ALL_PROXY` → `http://127.0.0.1:10890`
  - `NO_PROXY` → `localhost,127.0.0.1,::1`
  - `TZ` → 你的目标时区（如 `America/Los_Angeles`）
  - 禁用遥测：`DISABLE_TELEMETRY=1`、`DISABLE_ERROR_REPORTING=1`、`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`、`DO_NOT_TRACK=1`
- 金库配置补充应用层代理保护，但绕过包装器时不能假定它一定被读取。默认 `%USERPROFILE%\.claude` 与 `.claude.json` 不存放本实例凭证；不要把金库加入 Git、同步盘或共享项目。

### 2. 抗污染出口预检（解决 `NO_PROXY=*` 屏蔽 `-x` 的坑）
每次经包装器启动前，统一入口 `Invoke-IsolatedClaudeCli` 都执行门禁：核对当前 `claude.exe` 的全部硬链接在 `ActiveStore` 中受保护，核对监听端口所属 PID/可执行文件及 `sing-box` 到配置 VPS 的物理网卡连接，再用系统 `System32\curl.exe` 检验出口 IP。金库关键字段、高危工作目录和项目 `.claude` 覆写也在启动前检查。配置存在、进程存在或代理请求成功，单独一项都不足以放行。
- **关键细节**：`curl.exe` 强制把 `-q` 放在第一个参数（跳过用户个人 `.curlrc`），并在 `try/finally` 内临时清空进程 `NO_PROXY`/`no_proxy` 同时传 `--noproxy "localhost,127.0.0.1,::1"`——实测即使父终端带有恶意的 `NO_PROXY=*`，探针依然严格走 `127.0.0.1:10890`，绝不绕道误报。

### 3. PowerShell Profile 防漏函数 + `try/finally` 自动还原
将 [`scripts/windows/profile-snippet.ps1`](../scripts/windows/profile-snippet.ps1)（替换 `REPO_ROOT_PATH` 为你本机实际路径）追加到你的两个 PowerShell Profile 中：
- PowerShell 7：`$HOME\Documents\PowerShell\Microsoft.PowerShell_profile.ps1`
- Windows PowerShell 5.1：`$HOME\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1`

以后在加载该 Profile 的 PowerShell 敲 `claude`，会经过同一个门禁再注入隔离环境，**退出时由 `try/finally` 还原父终端被修改的环境变量**。CLI 派生的子进程会继承其环境；父终端在 CLI 退出后的命令不受这次注入影响。

> [!TIP]
> Profile 只覆盖加载了它的 PowerShell。可将仓库 [`scripts/windows/shims`](../scripts/windows/shims/) 放到用户 `PATH` 最前：`claude.cmd`、`claude.ps1` 与无扩展 `claude` 分别接管 CMD、PowerShell（含 `-NoProfile`）和 Git Bash 的普通命令查找，统一调用启动器。先用各 Shell 的 `where` / `Get-Command` / `type -a` 核对实际入口，升级后重查；必要时在 `env.local.json` 的 `claudeExePath` 指定原生二进制以避免 shim 递归。直接运行绝对路径 `claude.exe` 仍可绕过 shim，最终由第 05 章 WFP 限制该二进制的直连。shim 不是权限边界，也不会自动保护其他解释器。

### 4. 隔离版 VS Code（双目录彻底隔离）
永远通过 [`scripts/windows/启动-VSCode-Claude安全版.bat`](../scripts/windows/启动-VSCode-Claude安全版.bat)（调用 [`start-vscode-claude.ps1`](../scripts/windows/start-vscode-claude.ps1)）打开需要用 Claude Code 扩展的工作区：
- 同时传入 `--user-data-dir` 与 `--extensions-dir`（放在独立目录如 `%USERPROFILE%\.vscode-claude-isolated\extensions`）以及 `--proxy-server="http://127.0.0.1:10890"`；
- 自动初始化独立的 `User\settings.json`（参考 [`config/vscode-isolated.settings.example.json`](../config/vscode-isolated.settings.example.json)），写入 `http.proxy`、`telemetry.telemetryLevel: "off"` 和 `claudeCode.environmentVariables`。
- 模板设置 `http.proxySupport: "override"`、关闭 `update.mode`、Windows 后台更新、扩展自动更新/检查和 `git.autofetch`。这减少后台变化；仍应安排人工更新窗口，更新后刷新规则并重新验收，不能长期停止安全维护。

> [!IMPORTANT]
> **首次安装扩展与规则的顺序**：
> 启动门禁要求隔离目录中已有经过审阅的扩展二进制。因此先从官方渠道取得并核验 VSIX，在没有真实凭据、未注入 `CLAUDE_CONFIG_DIR` 的初始化环境，用 `code.cmd --user-data-dir <独立数据目录> --extensions-dir <独立扩展目录> --install-extension <已审核VSIX路径>` 离线安装，再刷新防火墙规则，最后使用本项目启动器。不要为安装扩展先登录一个未受保护的窗口。扩展内置的另一份 `claude.exe` 也必须覆盖；升级后重复该流程。[VS Code CLI 的 VSIX 安装参数](https://code.visualstudio.com/docs/configure/command-line)

启动 VS Code 前先 `cd` 到审阅过的项目目录，脚本只额外接受 `--new-window`、`--wait`、`--reuse-window`；不要通过任意命令行参数覆盖工作区或用户配置。

### 5. 可选：第三方宿主进程防冲突拦截
如果你本机装有会自动探测默认 `~/.claude` 或向子终端注入自定义变量的第三方工具/IDE，可以在 `config/env.local.json` 中填写 `blockedParentProcessRegex`（如某宿主进程名正则）和 `blockedParentEnvPrefix`（环境变量前缀）。`tunnel-lib.ps1` 会在最多 8 层父进程树中检测并直接拒绝在受污染环境中启动 Claude。

---

## 三、登录授权姿势与换机迁移清单

### 激活授权时的安全姿势
1. 双击 [`启动-Claude-Code终端.bat`](../scripts/windows/启动-Claude-Code终端.bat) 后输入独立项目目录；或先在 PowerShell 进入该目录再敲 `claude`。VS Code 的双击入口也会询问项目目录，不能在金库或隧道脚本目录里开工；
2. 当终端提示在浏览器打开 OAuth 登录授权页时，**严禁在普通日常浏览器里点开**——请复制该授权链接，**粘贴回到第 03 章配置好的 AdsPower 隔离浏览器窗口中打开并点击 `Authorize`**；
3. 切勿在系统级或用户级环境变量里长期保留无关的 `ANTHROPIC_API_KEY`（否则 CLI 会优先按 API 计费而不是走你的 Pro/Max 订阅额度）；
4. 切勿运行 `claude --resume` 去恢复旧电脑或旧封禁环境残留的无效会话 ID。

### 10 分钟无损迁移到新电脑 / 公司电脑
1. 把整个 `claude-safe-workbench` 文件夹（或连同你的专属 `env.local.json`、`sing-box.client.local.json` 和 `bin\sing-box.exe`）拷到新电脑（若改用 Wi-Fi 笔记本，记得调整或移除 `bind_interface`）；
2. 新电脑检查不存在旧 `%USERPROFILE%\.claude` / `.claude.json` 残留，调整好系统时区（关自动时区）与定位权限；
3. 安装 Node.js、`@anthropic-ai/claude-code`、AdsPower（登录同一管理账号同步浏览环境）与 VS Code；
4. 运行 `register-tunnel-task.ps1`（它不启用全局 TUN，**通常也不会与公司办公内网 VPN 冲突**），配置 PowerShell Profile，并以管理员运行一次 `启用-防火墙物理熔断.bat`；
5. 先生成模式配置、刷新规则，再运行 `一键环境体检.bat`。绿灯仅表示配置检查通过；按第 05 章完成受控端点阻断验收后再使用真实凭证。

---

## 四、先选工作方式，再选权限模式

### 默认推荐：纯 CLI + 普通编辑器看 Markdown

| 工作方式 | 暴露面与适用场景 |
|---|---|
| **CLI + 普通 VS Code / Markdown 编辑器** | 学习、笔记和方案评审优先。编辑器只负责本地查看与编辑，不装 Claude 扩展，不替 CLI 登录或联网；少一套 Electron/扩展宿主/自动更新链路需要保护。已有 Obsidian 的用户也可只读标准 Markdown，不需要专用插件或语法。 |
| **CLI + 隔离版 VS Code 扩展** | 需要侧边栏、可视 Diff 和编辑器联动时使用。除 CLI 之外还要维护独立 VS Code、扩展、扩展内置二进制与相应规则，升级后必须复验。 |
| **专属 VM + 网关** | 必须约束任意测试、构建、MCP 和解释器的网络出口时使用；见第 06 章。 |

### `notes` 与 `code` 都使用 `acceptEdits`

从仓库根目录运行；示例网络参数来自 `config/env.example.json`，上线前只在本机配置填写实际值：

```powershell
# 默认推荐：学习、笔记；省略 Mode 也选择 notes
.\scripts\windows\switch-claude-mode.ps1 -Mode notes

# 结束当前会话后，切换到受控编码，再开新会话
.\scripts\windows\switch-claude-mode.ps1 -Mode code
```

| 模式 | 配置与使用边界 |
|---|---|
| [`notes`](../config/claude-vault.notes.settings.example.json) | `acceptEdits` 自动接受编辑；直接 deny `Bash`、`PowerShell`、`WebFetch`、`WebSearch`，禁止自动启用项目 MCP。适合读写工作区笔记；不承担运行测试或上网查资料。 |
| [`code`](../config/claude-vault.code.settings.example.json) | 同样使用 `acceptEdits`；没有全局执行器 allow，Shell 工具受 Hook 与逐次确认约束。远端 Git、SSH、WSL、Docker、curl/iwr 及网络信息枚举命令在模板/Hook 中受限。需要联网安装依赖时由用户在独立普通终端明确操作，或在专属 VM 内执行。 |

切换脚本把 Hook 安装到金库，保留/核验本机网络字段并备份旧配置。可用 `-VaultDir`、`-ProxyUrl`、`-Timezone` 指定实例。模板中的 `~/...` 是用户目录路径，`//...` 是权限规则的绝对路径语法；不是把 Windows 路径逐字塞进 JSON。脚本还会对输入路径做规范化检查。不要随意删除 `permissions.deny`、`enableAllProjectMcpServers: false` 或 `PreToolUse` Hook。

`acceptEdits` 只减少编辑确认，不等于允许任意命令；`--dangerously-skip-permissions` 会绕过权限确认，不能提供网络隔离或保护宿主机凭据。本仓库受控入口拒绝绕过模式及配置/MCP/插件覆盖参数，CLI 固定 `--setting-sources user`；不自动启用项目权限配置。模式/路径规则语义以锁定版本为准，见 [Claude Code 权限说明](https://code.claude.com/docs/en/permissions)。

### 为什么不能全局 allow `npm test` / `pytest` / `npx`

这些命令执行的是项目可修改的代码、测试插件或下载的程序。即使命令行看起来只有 `npm test`，脚本内部仍可打开套接字、读取环境变量、启动别的解释器。`PreToolUse` 的正则只能检查本次工具输入，不能看穿所有动态执行，更不能拦截系统调用。因此模板不给这些执行器免确认权限；批准一次测试也意味着信任相应代码，必须先审查代码或把它放进具备真实网络/文件边界的 VM。

[`guard-command.ps1`](../scripts/windows/hooks/guard-command.ps1) 按 Command Hook 的 stdin JSON 读取工具事件，拒绝输入异常、敏感路径和高危命令；异常以 `exit 2` 关闭操作。模板使用 `onFailure: "block"`，最低要求 `v2.1.295`，当前启动门禁限定在 `2.1.x` 系列；不能把整个 `v2.1.x` 系列或后续大版本都当作已经支持。升级或降级后重跑离线测试并核对 [Hook 官方协议](https://code.claude.com/docs/en/hooks)。Hook 是防误用护栏；若工具根本未被匹配、配置被绕过或其他进程执行同类动作，不能据此宣称被阻断。

### 三类威胁不要混为一谈

| 行为 | 实际需要验证的边界 |
|---|---|
| 子进程访问 GitHub / npm 等开发源 | 目标服务会看到该请求的来源地址及提交给它的数据；不等于 Claude API 自动收到同一网络请求。子进程也不会继承 `claude.exe` 的 WFP 程序规则。 |
| 子进程直接请求 Anthropic API 或改用另一代理 | 是独立的出站路径，继承代理变量不是强制隔离。必须限制该子进程本身，或用 VM 网关约束全体流量。 |
| `ipconfig` / `netsh` / 环境变量等输出宿主机信息 | 即使命令完全离线，输出仍可能进入模型上下文并随下一次正常 API 请求发出。网络防火墙不会过滤对话内容，故还需限制工具、路径和上传内容。 |

---

## 五、多地区 Agent 协作与双账号实例

**共享项目目录，文件即总线。** 不同 Agent 通过审阅过的 Markdown、补丁和代码交换结果，各自从已核验入口启动；禁止一个 Agent 用子进程直接调用另一个地区的 CLI。不要共享金库、代理环境、日志或登录令牌。同一文件安排单个写入者，并行开发使用独立 Git worktree，合并前检查 diff。

同机双 Claude 账号需要分别拥有金库、监听端口、预期出口、计划任务和防火墙规则组；网页 Profile 也分别登录。仅换 `CLAUDE_CONFIG_DIR` 不会产生新的网络实例。推荐两个独立部署目录，各用自己的 `env.local.json`、`sing-box` 配置与任务，先分别通过门禁，再建立对应 Profile 函数。参数化示意如下（`$profileA` / `$profileB` 来自各自本机配置，不提交 Git）：

```powershell
Invoke-IsolatedClaudeCli -VaultDir $profileA.VaultDir -ProxyUrl $profileA.ProxyUrl -ExpectedIp $profileA.ExpectedIp -ClaudeArgs @('--version')
Invoke-IsolatedClaudeCli -VaultDir $profileB.VaultDir -ProxyUrl $profileB.ProxyUrl -ExpectedIp $profileB.ExpectedIp -ClaudeArgs @('--version')
```

使用 Profile 函数或启动脚本时，把完整的 `-VaultDir` / `-ProxyUrl` / `-ExpectedIp` 参数放在原生 CLI 参数之前；包装器不接受参数名缩写，`-p` / `-v` / `-c` / `-d` / `-r` 原样交给 Claude。禁止的 `-w` / `--worktree` 等选项仍会被门禁拒绝。

这些参数必须与当前加载实例的隧道配置一致；指定任意新端口不会自动创建监听器或修改规则。单份 `sing-box` 配置允许不同本地入站，但门禁要求唯一 VLESS 出站，因此仅覆盖 `ExpectedIp` 不能产生不同地区的通道。完整独立实例还要分别设置 `tunnelDir` 与配置文件路径。不要把两个账号的授权文件互相复制。启动前核对正在加载的 `tunnel-lib.ps1` 属于哪个实例；多账号是状态隔离手段，不能用于规避服务条款或账号限制。
