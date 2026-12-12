# Claude Safe Workbench

**📖 [先读这篇《终结 Claude 防封玄学：一个工程师的双通道物理隔离与内核级防漏实战》](./00-先读这篇-终结Claude防封玄学.md)**

我第一次给 `claude.exe` 写出站规则，防火墙列表里明明显示「阻止」。清掉代理再试，它居然还能联网。顺着 nvm 的符号链接和 NTFS 硬链接一路找下去，才发现我拦错了程序路径。

我平时还要用别的 AI 工具，不想每开一次 Claude 就给整台电脑切代理。现在日常软件照旧上网，Claude 的网页、CLI 和隔离版 VS Code 走专用出口。隧道一停，日常浏览器里那张网页还能刷新，Claude Code 的新请求就该断。这是我搭完一定会试的一步。

[直接开始配置](#快速开始) · [看断线怎么验](#怎样验证断线保护) · [按平台找文档](#能力与验证状态) · [日常使用 Claude](#日常使用-claude-的注意事项)

[![Claude Safe Workbench 项目封面，点击阅读实战手记](./assets/banner.png)](./00-先读这篇-终结Claude防封玄学.md)

[![Windows 11 与 Linux VPS](https://img.shields.io/badge/OS-Windows%2011%20%7C%20Linux%20VPS-0078D4?style=flat-square)](./docs/02-windows-dual-channel.md)
[![macOS Community Beta](https://img.shields.io/badge/macOS-Community%20Beta-yellow?style=flat-square)](./docs/08-macos-dual-channel-and-isolation.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](./LICENSE)

<details>
<summary>English summary</summary>

Keep your everyday proxy while routing Claude through a dedicated local tunnel. The Windows 11 scripts isolate the CLI and VS Code profiles and block direct outbound traffic from covered executables. The guide walks through checking a blocked connection in the Windows Security log. The Desktop VM design is a blueprint. The macOS module is a Community Beta awaiting end-to-end testing on a Mac.

</details>

## 怎样验证断线保护

在测试机上就能做这三个实验，全程用自己控制的测试端点，不用登录 Claude。

| 做什么 | 看什么结果 |
|---|---|
| **隧道开着，切换日常主代理** | 分别从隔离浏览器和终端发请求。服务端两次看到的都应是预期的专用出口。 |
| **暂停守护进程并停掉专用隧道** | 日常浏览器仍能上网。经专用端口发出的新请求应该失败，测试端点也收不到它。恢复隧道后再发一次，请求应能到达。 |
| **清掉代理，让同一个 `claude.exe` 尝试直连** | 先在测试机上用这个程序直连，确认服务端收到请求。装好规则再试，服务端应收不到请求，Windows 安全日志里还要找到匹配该程序、目标地址和本项目规则的 **5157** 阻断事件。 |

双击「一键环境体检」，绿勾能告诉你规则已经装好。要知道刚才那个连接究竟被谁拦住，第 05 章带你查到那一条日志。[断线测试与日志核对步骤](./docs/05-firewall-killswitch-and-testing.md)

## 能力与验证状态

| 想做什么 | 验证进度 | 从哪里开始 |
|---|---|---|
| 从注册使用读到断线实测 | 实战手记，附 4 张图解 | [先读这篇 · 终结 Claude 防封玄学](./00-先读这篇-终结Claude防封玄学.md) |
| 搭建 Linux VPS 单出口 | 🟢 作者已实机验证 | [01 · 选线路、部署服务端、保住 SSH](./docs/01-vps-and-network.md) |
| Windows 11 上让两条线路共存 | 🟢 作者已实机验证 | [02 · 绑物理网卡、配置守护进程](./docs/02-windows-dual-channel.md) |
| 给网页端指定出口 | 🟢 Windows 实测 | [03 · AdsPower 配置与启动方式](./docs/03-web-adspower-guide.md) |
| 隔离 CLI 配置和 VS Code 扩展 | 门禁与双模式已有离线回归，换机需实测 | [04 · 独立配置目录与启动器](./docs/04-cli-vscode-isolation.md) |
| 拦住目标程序的直连 | 🟢 Windows 实测，换机后需重新验收 | [05 · 刷新防火墙规则与查阻断日志](./docs/05-firewall-killswitch-and-testing.md) |
| 给原生 Claude Desktop 单独一台工作站 | 🔵 修正版 Hyper-V 架构蓝图，待 VM 实测 | [06 · 双网卡网关与 WAN 抓包验收](./docs/06-claude-desktop-architecture.md) |
| 查询注册、绑卡、用量或申诉 | 账号使用指南 | [07 · 账号与账单](./docs/07-account-billing-and-safety.md) |
| 在 Mac 上搭建双通道 | 🟡 Community Beta，待 Mac 实机端到端验收 | [08 · LaunchAgent、zsh 和六项验收](./docs/08-macos-dual-channel-and-isolation.md) |

---

## 快速开始

```powershell
git clone https://github.com/yanhao3214/claude-safe-workbench.git
cd claude-safe-workbench
```

**Mac 用户从[第 08 章](./docs/08-macos-dual-channel-and-isolation.md)开始。** 这一版提供 [macOS 启动脚本](./scripts/macos/) 和验收清单，尚待在 Mac 真机上跑通全部流程。

### 让本地 AI 助手帮你配

克隆仓库后，把下面这段话发给能操作本机的编程助手。

> 请读 [AGENT-GUIDE.md](./AGENT-GUIDE.md)，先只读检查我的环境。告诉我日常代理走哪条路、Claude 准备走哪条路、哪些文件和规则需要改。等我确认，先备份，再配置，最后用自有测试端点做一次无账号断线验收。

### 自己配 Windows 11

1. **先把服务端跑起来。** 按[第 01 章](./docs/01-vps-and-network.md)运行 [Linux 部署脚本](./scripts/linux/setup-singbox-reality.sh)。脚本默认复用已有配置。检测不到 SSH 管理端口时会在启用 UFW 前停下，请用 `SSH_PORT` 传入实际端口。
2. **准备本机隧道。** 将对应架构的 [sing-box](https://github.com/SagerNet/sing-box/releases) 放进 `bin/sing-box.exe`。把[环境模板](./config/env.example.json)和[客户端模板](./config/sing-box.client.example.json)分别复制为 `config/env.local.json`、`config/sing-box.client.local.json`，填好出口、凭据与接口。[Windows 配置说明](./docs/02-windows-dual-channel.md)
3. **准备你平时要用的入口。** 学习和笔记推荐纯 CLI 配普通编辑器，从 `notes` 模式开始；需要执行代码时切换 `code`，命令执行仍需按权限确认。 网页端从管理器启动。CLI 与 VS Code 按[第 04 章](./docs/04-cli-vscode-isolation.md)设置独立目录。如果想在终端直接输入 `claude`，先把 [PowerShell 片段](./scripts/windows/profile-snippet.ps1)里的 `REPO_ROOT_PATH` 换成仓库实际路径，再加入自己的 Profile。
4. **装守护和防火墙规则。** [注册守护任务](./scripts/windows/register-tunnel-task.ps1)后，它随当前用户登录启动。隧道异常退出通常等 3 秒再试，连续 5 次快速失败后等 15 秒。装好 CLI 和扩展后，再运行[启用或刷新规则](./scripts/windows/启用-防火墙物理熔断.bat)。需要撤销时，用[撤销脚本](./scripts/windows/撤销-防火墙物理熔断.bat)移除对应规则组。
5. **验证再开工。** 运行[一键环境体检](./scripts/windows/一键环境体检.bat)，再按[第 05 章](./docs/05-firewall-killswitch-and-testing.md)验证断线和直连阻断。换了 Node 版本、升级浏览器内核或新装了扩展，都值得回来重新查一遍。

---

<a id="十大高危雷区与工程暗坑速查"></a>

## 常见的出口泄漏场景

想存张图随手查，可以下载[四组出口体检与十个常见坑的速查卡](./assets/guide/03-checklist.png)。如果已经碰到下面的情况，可以直接跳到对应章节。

| 你遇到的现象 | 从哪里查起 |
|---|---|
| 浏览器出口对了，终端却走了另一条线 | 分别在两个客户端核对出口。父终端的 `NO_PROXY=*` 能让测试请求跳过代理，预检要显式指定回环例外。[终端与 IDE](./docs/04-cli-vscode-isolation.md) |
| 规则还在，升级 Node 或 Claude 扩展后却又能直连 | 看升级后实际运行的 `claude.exe` 在哪里。全局 CLI 和扩展自带的副本都要纳入规则。[防火墙与程序路径](./docs/05-firewall-killswitch-and-testing.md) |
| CLI 可以改笔记，却不能运行终端命令 | 默认 `notes` 模式主动禁用命令与网页工具；需要编码时用切换脚本选择 `code`。两者都不把测试运行器放入全局免确认白名单。[双模式与 Hook 边界](./docs/04-cli-vscode-isolation.md) |
| CMD / Git Bash / `-NoProfile` 没加载函数 | 安装受控 shim，再检查实际命令解析路径；升级后重验。按路径的 WFP 规则仍需独立验收。[统一启动门禁](./docs/04-cli-vscode-isolation.md) |
| 网关隧道停掉，旧连接仍尝试从 WAN 出去 | `output` 的 WAN 丢弃必须早于连接跟踪放行；同步修复 DHCP、MSS 与 HTTP/3 回退。[修正版网关蓝图](./docs/06-claude-desktop-architecture.md) |
| 开日常的 VS Code，也加载了 Claude 扩展 | 检查隔离启动器是否同时指定 `--user-data-dir` 和 `--extensions-dir`。[VS Code 双目录隔离](./docs/04-cli-vscode-isolation.md) |
| 管理器里出口正常，桌面 PWA 图标打开却变了 | 从管理器启动同一浏览器配置，再对照两次出口。桌面快捷方式可能带不全启动参数。[网页端启动方式](./docs/03-web-adspower-guide.md) |

## 核心隔离架构图

```mermaid
flowchart LR
    subgraph Host["Windows 11 宿主机（双通道物理隔离）"]
        Daily["日常浏览器 / 其他 IDE / 国内应用"]
        MainVPN["既有主代理客户端 (TUN + 系统代理)"]

        Web["隔离指纹浏览器 (AdsPower)"]
        CLI["Claude Code CLI (PowerShell 锁 + 金库)"]
        VSC["隔离版 VS Code (--user-data-dir + --extensions-dir)"]
        WFP["Windows 防火墙 WFP 阻断受保护程序的非回环 IPv4/IPv6 出站"]
        SB["独立 sing-box.exe (127.0.0.1:10890 + Watchdog)"]
    end

    subgraph Cloud["远端出口（互不串线）"]
        DailyExit["日常多地区节点 / 国内直连"]
        VPS["专用 VPS (VLESS + Vision + Reality)"]
    end

    Daily --> MainVPN --> DailyExit
    Web -->|"SOCKS5 127.0.0.1:10890"| SB
    CLI -->|"HTTP/S 127.0.0.1:10890"| SB
    VSC -->|"Proxy + Env 127.0.0.1:10890"| SB
    Web -.->|"非回环直连"| WFP
    CLI -.->|"非回环直连"| WFP
    VSC -.->|"扩展内置的 claude.exe 尝试直连"| WFP
    WFP -->|"内核级直接掐断"| Blocked["BLOCKED (Fail-Closed)"]
    SB -->|"bind_interface 绕开主 TUN"| VPS --> Claude["Claude / Claude Code"]
```

图中防火墙拦的是纳入规则的程序路径。`All` 模式还覆盖浏览器内核 `SunBrowser.exe`。两个本机代理都可以监听回环地址，所以启动器也得选对端口。专用隧道默认监听 `127.0.0.1:10890`。[防火墙的回环边界](./docs/05-firewall-killswitch-and-testing.md)

---

## VPS 选型与 IP 纯净度速查

买之前值得问一句，过几天重测，还能认出这是同一个出口吗？共享节点可能轮换，固定 IP 更方便复查。住宅或机房是检测站给线路贴的标签，单看标签推不出 Claude 会怎样处理账号。注册和使用前，先确认实际所在地受支持。[支持地区政策](https://www.anthropic.com/legal/supported-regions)

我会先选月付，用自己的设备测一次晚高峰，再决定是否续费。线路选择、服务端配置和 SSH 防锁死步骤都在[第 01 章](./docs/01-vps-and-network.md)。

| 在哪儿看 | 主要看什么 |
|---|---|
| [IPPure](https://ippure.com/) | 记录出口 IP、ASN 和该站给出的住宅或机房标签。 |
| [BrowserScan](https://www.browserscan.net/) | 查 DNS 和 WebRTC，留意有没有预期之外的本地网络地址。 |
| [Net.Coffee](https://ip.net.coffee/claude/) / [CleanIP](https://cleanip.io/en-US/claude) | 看检测站如何评价当次出口，以及哪些关联域名能连通。 |
| [claude.ai 回显](https://claude.ai/cdn-cgi/trace) / [claude.com 回显](https://claude.com/cdn-cgi/trace) | 分别把 `ip=` 与预期出口核对，再看 `loc=` 地区标记。两次请求的 `ts=` 可以不同。 |

```powershell
# 终端一键复核双域名出口（Windows PowerShell）
curl.exe -q -fsS --max-time 10 --noproxy "localhost,127.0.0.1,::1" -x http://127.0.0.1:10890 https://claude.ai/cdn-cgi/trace
curl.exe -q -fsS --max-time 10 --noproxy "localhost,127.0.0.1,::1" -x http://127.0.0.1:10890 https://claude.com/cdn-cgi/trace
```

---

## 日常使用 Claude 的注意事项

从注册到升级 Pro，我这个账号没遇到过 KYC。这是我自己的经历。光看一张 IP 检测报告，猜不出平台为什么会要求另一个人验证身份。

以下按个人版 Claude 的公开条款整理，核对日期为 2026-11-30。提问前先确认任务目的、操作对象和授权范围；贴日志或样本时，移除密钥和可识别个人的信息。使用 API 或组织账号时，另查适用的商业条款。[个人服务条款](https://www.anthropic.com/legal/consumer-terms) · [商业条款](https://www.anthropic.com/legal/commercial-terms)

| 场景 | 日常怎么做 |
|---|---|
| **账号与凭据** | 在受支持地区使用本人账号，如实填写注册和账单信息。不要拼车、租号、转售订阅，或把密码、会话令牌、API 密钥交给代充或共享服务。[账号条款](https://www.anthropic.com/legal/consumer-terms) · [支持地区](https://www.anthropic.com/legal/supported-regions) |
| **Claude Code 与自动化** | 可以用官方 Claude Code 编写代码、跑测试、做评审。程序化集成走官方 API 或 Anthropic 明确许可的方式；遵守额度和速率限制，不用脚本抓取个人网页版回答或轮换账号绕过限额。[服务使用条款](https://www.anthropic.com/legal/consumer-terms) |
| **生物与生命科学** | 阅读公开论文、解释细胞生物学概念属于正常学习。不要索取制造生物武器、增强病原体危害或传播能力的可执行方案。具体边界取决于请求会帮助完成什么。[使用政策](https://www.anthropic.com/legal/aup) |
| **逆向与安全研究** | 调试自己的程序、分析崩溃和修复漏洞时，明确软件归属与测试范围。不要入侵未获授权的系统、窃取凭据或制作恶意软件。个人条款另行限制对 **Anthropic 服务本身**的逆向、反编译和反汇编，并保留适用法律例外。[使用政策](https://www.anthropic.com/legal/aup) · [个人条款 §3](https://www.anthropic.com/legal/consumer-terms) |
| **模型蒸馏与训练数据** | 可以学习知识蒸馏原理、讨论公开论文。不要未经授权采集 Claude 的回答或推理来复制模型能力，也不要用该服务开发或训练与其竞争的模型。官方已公开说明这类能力提取的边界。[个人条款 §3](https://www.anthropic.com/legal/consumer-terms) · [蒸馏说明](https://www.anthropic.com/news/distillation-defenses) |

**遇到拒答、限额或停用时，看具体提示。** Anthropic 明确说明，单次输出被安全机制拦截，本身不足以认定账号违规。感觉回答变短也不足以判断账号被“降权”。看到用量上限，先查 `Settings → Usage` 和重置时间；收到正式警告，停止相关用法并核对对应政策；账号被停用且认为有误，登录受限账号提交官方申诉。[使用政策](https://www.anthropic.com/legal/aup) · [用量说明](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work) · [申诉入口与流程](https://support.claude.com/en/articles/8241253-safeguards-warnings-and-appeals)

---

## 目录导航

[根目录的实战手记](./00-先读这篇-终结Claude防封玄学.md)适合从头读。只查某一步，可以直接翻下面的目录。

<details>
<summary>点击展开完整仓库目录树（含全部配置模板、文档与跨平台脚本）</summary>

```text
claude-safe-workbench/
├── 00-先读这篇-终结Claude防封玄学.md                   # 完整实战手记与四张图解
├── AGENT-GUIDE.md                                      # 给 AI Agent 看的标准化落地与验收指南
├── LICENSE                                             # MIT 开源协议
├── README.md                                           # 项目首页与速查手册
├── assets/
│   ├── banner.png                                      # 项目 Banner
│   └── guide/                                          # 实战手记的四张公开图解
├── config/
│   ├── env.example.json                                # 单一配置中心模板（复制为 env.local.json）
│   ├── sing-box.client.example.json                    # 客户端单出站无直连配置模板
│   ├── sing-box.server.example.json                    # Linux 服务端 VLESS-Reality 模板
│   ├── claude-vault.settings.example.json              # 基础金库环境模板
│   ├── claude-vault.notes.settings.example.json        # 默认笔记模式：acceptEdits，禁命令/网页工具
│   ├── claude-vault.code.settings.example.json         # 受控编码模式：无全局代码执行 allow
│   ├── vscode-isolated.settings.example.json           # 隔离版 VS Code 设置模板
│   ├── nftables-gateway.example.conf                   # [蓝图] Hyper-V 旁路网关 nftables 防漏规则
│   ├── com.claude-safe-workbench.sing-box.plist.example # [macOS] 用户级 LaunchAgent 模板
│   └── pf-macos-anchor.example.conf                    # [macOS] PF anchor 只读参考规则
├── docs/
│   ├── 01-vps-and-network.md                           # VPS 选型、买机避坑、四站纯净度体检与服务端脚本
│   ├── 02-windows-dual-channel.md                      # Windows 双通道共存、Watchdog 守护与本机清理
│   ├── 03-web-adspower-guide.md                        # AdsPower 去假噪音配置与防 PWA 丢参
│   ├── 04-cli-vscode-isolation.md                      # CLI 隔离金库、VS Code 双目录隔离与迁移清单
│   ├── 05-firewall-killswitch-and-testing.md           # Windows 防火墙 WFP v4 原子熔断与绕过穿透验收
│   ├── 06-claude-desktop-architecture.md               # [蓝图] Desktop Hyper-V 隔离网关与 Cowork 验证矩阵
│   ├── 07-account-billing-and-safety.md                # 账号、支付、用量提示与申诉
│   └── 08-macos-dual-channel-and-isolation.md          # [Beta] macOS 双通道、LaunchAgent 与六项验收
└── scripts/
    ├── audit-secrets.ps1                               # Git 提交前工作区 + 暂存区敏感信息审计脚本
    ├── linux/setup-singbox-reality.sh                  # Linux 服务端一键部署与复用/轮换脚本
    ├── macos/                                          # macOS 启动器、体检、zsh 片段与模板渲染
    └── windows/                                        # Windows 启动器、Watchdog、原子防火墙与 .bat 入口
```

</details>

---

## 参与共建 & 反馈

如果这份手记帮你找到了一个漏掉的进程，欢迎点颗 Star。要是你复测出了不一样的结果，我更想知道你是在哪一步发现的。

- **Mac 用户**可以按[六项验收清单](./docs/08-macos-dual-channel-and-isolation.md)记录哪些场景跑通、哪些还没测。
- **测试 Desktop 蓝图**时，最有用的反馈是长连接传输中停掉隧道后，网关 WAN 口有没有看到客机直出的报文。第 06 章的网关模板只管理自己的表；仍应先在专用测试网关 VM 中验收，不能视为已验证的部署脚本。[网关验收矩阵](./docs/06-claude-desktop-architecture.md)
- **Windows 升级后出现回归**，请写下升级了哪个组件、哪一步开始异常，以及预期和实际结果。把真实 IP、用户名路径、设备标识和凭据从日志、截图中去掉，再[提 Issue](https://github.com/yanhao3214/claude-safe-workbench/issues)。

提交 PR 前，先 `git add` 本次要公开的文件，再运行[脱敏审计](./scripts/audit-secrets.ps1)。脚本会检查工作区文本和完整 Git 索引，包括审计脚本自身；可用仓库外的 `-PrivateTermsFile` JSON 字符串数组补充私人域名、端口、城市、机构及软件标识。不要将这份词表提交。截图里的可见文字还要自己看一遍。

Windows 离线回归入口见 [`tests/run-offline.ps1`](./tests/run-offline.ps1)；分别在 PowerShell 5.1 和 7 下执行。语法与模拟通过不等于真实防火墙、隧道或 VM 已验收；第 05、06 章分别保留实机检查清单。
