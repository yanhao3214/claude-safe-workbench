# 给本机 AI Agent 的执行指南（AGENT-GUIDE）

> **用途**：当用户把本仓库发给你（无论是哪一种本地编程 Agent）并要求“帮我按这个项目搭建/检查环境”时，请严格按本指南的流程、参数契约与安全边界执行。

---

## 一、收到请求后的第一轮动作：确认路线与权限

先确认目标操作系统。Windows 11 使用本指南后续的 PowerShell、任务计划和 WFP 流程。macOS 使用 [v1.1 Community Beta 部署与验收指南](./docs/08-macos-dual-channel-and-isolation.md)，从以下入口开始。

- 在 Mac 上确认芯片架构、物理接口、现有 VPN 和隧道进程的实际出口。参数读取 `config/env.local.json` 中的共用代理字段和 `macos` 对象；机器路径与凭据保存在本机。
- 用户登录后可通过 LaunchAgent 守护隧道。CLI 与 VS Code 的出口预检只验证本次代理请求。出站阻断按第 08 章单独验证，使用 PF 时只处理用户选定的专用 anchor；Agent 不得擅自修改或重载 `/etc/pf.conf`。
- 对每个场景分别记录静态检查、模拟测试或实机结果。macOS 模块尚未完成实机端到端验收。提交反馈前移除用户名、真实路径、IP、UUID、密钥和原始日志。

如果用户在首轮对话中没有说明自身状态，先不要修改任何系统配置，先向用户确认以下 **3 选 1 路线**：

1. **曾遭遇账号限制或异常记录，需要清理本机残留并重建干净环境**；
2. **首次从零搭建**（尚未购买/配置 VPS 或刚开始配置本地隔离环境）；
3. **已有本地环境或梯子，需要接入本仓库模板、加防火墙熔断与做全面验收**。

同时向用户确认两项基本前提：
- **你能操作的是用户本机 Windows 电脑，还是仅能聊天指导？**（若只能聊天，一次只给一个明确操作，不假装替用户在本机执行验证。）
- **用户是否已有不能破坏的“日常主代理客户端”（如 TUN 模式 VPN）？**（本架构默认**保留并兼容既有主代理**，严禁私自卸载或修改用户主代理的核心分流规则。）

---

## 二、执行铁律（红线原则）

1. **先盘点，后备份，经用户确认再修改**：
   - 任何修改前，先只读排查现状：当前操作系统版本、默认网卡名称、既有主代理监听端口/TUN 接口、时区与自动时区设置、Node/npm/`claude.cmd` 路径、是否存在旧 `~/.claude` 或 `~/.claude.json` 残留、是否有第三方 IDE/工具自动往 `~/.claude` 写入 hooks。
   - 写入任何配置或修改 PowerShell Profile 前，必须先建立独立备份目录并留存原文件 SHA-256 摘要。
2. **禁止在报告与日志中泄露用户敏感信息**：
   - 真实公网 IP、UUID、Reality Private/Public Key、Short ID、SSH 端口、邮箱、真实账单信息**只写入本机被 `.gitignore` 忽略的 `*.local.json` 文件**，不要原样贴进公开文档或提交记录。
3. **严格区分结论可信度**：
   - 每项检查必须明确标注：`实测通过 (Verified)`、`模拟测试 (Simulated)`、`仅规则/配置覆盖 (Config-Only)` 或 `未验证 (Untested)`。
   - 防火墙体检绿灯只记录为 `Config-Only`。验证出站阻断时，要求自有测试端点的可达基线、服务端记录和本机 WFP 5157 事件相互印证，并从事件查回本项目的规则。单纯超时记录为 `Untested`。
4. **严格区分“Windows 11 实机脚本”与“Claude Desktop 蓝图”**：
   - 仓库内 [`scripts/windows/`](./scripts/windows/) 下的脚本已针对 Windows 11 + PowerShell 5.1/7 做过兼容适配（含 UTF-8 BOM、无参数丢失、`fsutil` 硬链接展开）；
   - [`docs/06-claude-desktop-architecture.md`](./docs/06-claude-desktop-architecture.md) 中的 Hyper-V 方案属于**架构设计蓝图**，替用户落地时必须按其验收矩阵做完真实 VM 断网与 `Cowork` 测试。

---

## 三、单一配置中心参数映射表（Agent 替换指南）

帮用户落地时，**不要硬编码修改 `.ps1` 或 `.vbs` 源码中的路径**！只需复制两份示例文件并引导用户填入下表参数：

### 1. 复制 [`config/env.example.json`](./config/env.example.json) → `config/env.local.json`

| 字段名 | 含义与填写要求 | 获取/确认方式 |
|---|---|---|
| `expectedExitIp` | 你的专属纯净出口公网 IPv4（如 VPS 公网 IP） | 由用户提供或从 VPS 部署输出读取 |
| `expectedCity` / `expectedCountry` / `expectedOrg` | 预期出口城市、两位国家码、ASN/运营商名 | 用于体检脚本展示核对，可从 IPPure/ipinfo 查询 |
| `targetTimezone` | 注入给 CLI / 隔离 VS Code 的 IANA 时区（如 `America/Los_Angeles`） | 与你的目标出口所在时区一致 |
| `localProxyHost` / `localProxyPort` | 本地隔离 `sing-box` 监听地址与端口（默认 `127.0.0.1` / `10890`） | 确认端口未与用户主代理或其他隔离实例冲突 |
| `tunnelDir` | 放置 `sing-box.exe` 与日志/备份的目录；留空 `""` 则默认使用仓库根目录 | 建议留空或指定一个独立固定目录 |
| `singBoxExePath` / `singBoxConfigPath` | 留空 `""` 时自动解析 `<tunnelDir>\bin\sing-box.exe` 与 `config\sing-box.client.local.json` | 仅当用户把二进制放在自定义目录时填写 |
| `claudeVaultDir` | CLI 专属隔离配置金库目录（如 `%USERPROFILE%\.claude-isolated`） | **严禁**填成默认的 `%USERPROFILE%\.claude` |
| `claudeExePath` | 可选的原生 `claude.exe` 路径，留空则自动发现；不能指向 shim | 需要稳定定位或多安装并存时在本机配置中填写 |
| `vscodeDataDir` | 隔离版 VS Code 独立数据目录（扩展会自动放在其下 `extensions\`） | 与日常 VS Code 的 `%APPDATA%\Code` 物理隔开 |
| `vscodeExePath` | 本机 `code.cmd` 路径 | 运行 `(Get-Command code.cmd).Source` 自动探测 |
| `adspowerKernelRoot` | AdsPower 内核根目录（默认 `%APPDATA%\adspower_global\cwd_global`） | 全量模式要求在此目录下找到 `SunBrowser.exe`。仅保护 CLI 时可留空，安装规则时选 `-Scope CliOnly` |
| `scheduledTaskName` / `firewallRuleGroup` | 计划任务名与防火墙规则组名 | 多工作区部署时分别命名。每个工作区独占自己的防火墙规则组，撤销的范围是整个组 |
| `blockedParentProcessRegex` / `blockedParentEnvPrefix` | 可选：需禁止在内部运行 `claude` 的第三方宿主进程名正则或环境变量前缀 | 若用户电脑装有会污染默认 `~/.claude` 的第三方工具再按需填写 |

### 2. 复制 [`config/sing-box.client.example.json`](./config/sing-box.client.example.json) → `config/sing-box.client.local.json`

向用户确认或填入以下字段（**注意：禁止添加任何 `direct` 类型出站**）：
- `outbounds[0].server`：VPS 公网 IPv4；
- `outbounds[0].server_port`：Reality 监听端口（如 `8443`）；
- `outbounds[0].uuid`、`tls.server_name`、`tls.reality.public_key`、`tls.reality.short_id`：与服务端部署脚本输出一致；
- `outbounds[0].bind_interface`：台式机固定有线网时，运行 `Get-NetAdapter | Where-Object Status -eq Up` 读取物理网卡别名（如 `以太网` 或 `Ethernet`）填入；**频繁切换 Wi-Fi/有线时可以省略 `bind_interface`，但门禁仍要求外层连接的源地址属于当前 Up 的物理网卡，不能落在虚拟接口上**；继续保留 `"route": { "auto_detect_interface": true }`。

---

## 四、标准落地执行顺序

1. **检查或清理旧残留**：核对 `%USERPROFILE%\.claude` 与 `%USERPROFILE%\.claude.json`，如有未知旧凭证/旧网关覆盖（如第三方中转 `ANTHROPIC_BASE_URL` / `apiKeyHelper`），列出“保留 / 清理 / 备份路径”清单让用户确认后再处理。
2. **服务端部署**。先核对 SSH 管理端口。部署脚本合并 `sshd -T`、`SSH_CONNECTION` 的服务端端口和显式 `SSH_PORT` 列表（逗号分隔）。探测结果为空时应填写实际端口再运行。默认复用已有服务端配置；轮换凭据时显式设定 `ROTATE_CREDENTIALS=true`，待新配置校验、备份替换和服务重启成功后，再分发新的客户端参数。[服务端部署说明](./docs/01-vps-and-network.md)
3. **本机配置初始化**：
   - 下载对应版本的 `sing-box.exe` 到 `bin/sing-box.exe`；
   - 生成 `config/env.local.json` 和 `config/sing-box.client.local.json`；
   - 运行 `sing-box.exe check -c config/sing-box.client.local.json` 校验配置合法性。
4. **注册守护任务与终端拦截**：
   - 运行 [`scripts/windows/register-tunnel-task.ps1`](./scripts/windows/register-tunnel-task.ps1) 注册登录自启与崩溃守护；
   - 将 [`scripts/windows/profile-snippet.ps1`](./scripts/windows/profile-snippet.ps1) 替换好 `REPO_ROOT_PATH` 后写入 PowerShell 7 与 Windows PowerShell 5.1 的 `$PROFILE`。
5. **配置 Windows 防火墙内核级熔断（需管理员 UAC）**：
   - 提醒用户以管理员权限运行 [`scripts/windows/启用-防火墙物理熔断.bat`](./scripts/windows/启用-防火墙物理熔断.bat)（或从管理员终端执行 `install-firewall-killswitch.ps1 -Scope All`）；
   - 新装扩展、升级浏览器内核或切换 Node 版本后，重新核对目标路径并刷新规则。全量模式找不到 `SunBrowser.exe` 会在变更规则前退出；需要网页端时修正 `adspowerKernelRoot` 后重试。有意将保护范围缩为 CLI 时选择 `-Scope CliOnly`。
   - 撤销时，脚本读取 `config/env.local.json` 的 `firewallRuleGroup`，也可用 `-RuleGroup` 显式指定完整组名。配置缺失且未指定组名时会报错；已确认的组为空时，重复撤销可正常结束。
6. **无账号安全验收**：
   - 运行 [`scripts/windows/check-env.ps1`](./scripts/windows/check-env.ps1)（确认在 Windows PowerShell 5.1 与 PowerShell 7 下均返回退出码 `0`）；
   - 在无真实凭据的测试虚拟机中，先验证同一 `claude.exe` 无代理访问自有端点可达，再安装规则复测，并核对本机 5157 事件的程序路径、目标和过滤器来源。只有静态体检或缺少受控端点时，按实际证据报告验证范围。参见[第 05 章的阻断验收步骤](./docs/05-firewall-killswitch-and-testing.md)。
   - 验收 Hyper-V 网关时，在持续传输期间停止网关隧道，并在 WAN 口抓包。既有连接的重传和新连接都应被拦截；记录抓包结果。[网关验收矩阵](./docs/06-claude-desktop-architecture.md)
7. **选择 CLI 模式并校验门禁**：默认使用 `switch-claude-mode.ps1 -Mode notes`，需要执行代码时再显式切为 `code`。先运行切换脚本初始化金库并渲染 Hook 绝对路径，启动器不会自动写入较弱的默认配置；不能直接复制模板后宣称生效。金库统一使用 `acceptEdits`，禁止将 `npm test` / `pytest` / `npx` 放入全局 allow。Hook 自身异常返回 2；启动失败/超时闭锁还依赖支持 `onFailure: "block"` 的 Claude Code v2.1.295 或更新版本。[模式与版本要求](./docs/04-cli-vscode-isolation.md)
   - PowerShell Profile、CLI 启动器及受控 shim 必须进入 `Invoke-IsolatedClaudeCli`。检查 `ActiveStore` 中当前二进制所有硬链接的全 Profile、全协议、全端口及全接口覆盖，核验 `sing-box` 监听 PID、外层物理接口连接、金库及项目配置。不要只测出口 IP 就宣布门禁通过。
   - 多账号分别指定 `-VaultDir`、`-ProxyUrl`、`-ExpectedIp`，每个代理端口须有独立已验证的隧道配置；共享项目只交换任务文件，禁止子进程互调其他 Agent。
   - `All` 模式浏览器目标不能为空。蓝绿更新只能用 `$newNames` 单独证明新代完整生效，不能借旧代凑覆盖；UAC 子进程使用 `-Wait -PassThru` 并返回真实 `ExitCode`。
8. **交付操作回执**。交代日常使用的[环境体检](./scripts/windows/一键环境体检.bat)、[CLI 启动](./scripts/windows/启动-Claude-Code终端.bat)、[VS Code 启动](./scripts/windows/启动-VSCode-Claude安全版.bat)和[规则撤销](./scripts/windows/撤销-防火墙物理熔断.bat)入口。提交文件时，在 `git add` 后运行[隐私审计](./scripts/audit-secrets.ps1)。如果暂存内容命中，修正并重新暂存，或撤下该文件，再执行审计。

## 五、网页与 Desktop 的交付边界

网页端先按[第 03 章速查表](./docs/03-web-adspower-guide.md)核对：不启用 Claude in Chrome，不跨区绑定外部个人连接器或 Duet OAuth，不加 DOM 注入扩展；护眼 CSS 仅本地 USER 级规则，不加载脚本或远端资源。升档一次只改变必要变量，账号资料保持真实。

Desktop 仍是蓝图。先确认当前 Cowork 任务是否在云端，不为个人版新任务默认开启嵌套虚拟化。建议专用 USB 有线网卡连接网关 WAN，工作 VM 只接 Private 网卡；VMBus 仅挂独立数据卷，外层 Hyper-V Extended ACL 必须独立验收。OAuth 在 VM 内闭环完成，登录后禁止快照回滚或复制带会话的 VM。[修正版网关与完整验收矩阵](./docs/06-claude-desktop-architecture.md)

提交前解析全部 PowerShell 脚本并运行 `tests/` 离线回归，随后暂存改动，再运行 `powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\audit-secrets.ps1`。使用仓库外私人词表补充域名、端口和身份信息检查；只报告类别、位置和计数。审计 0 告警后展示状态、差异统计和验证范围，等待用户确认提交与推送。
