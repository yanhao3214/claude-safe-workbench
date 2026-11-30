<div align="center">

![Claude Safe Workbench](assets/banner.png)

# Claude Safe Workbench

[![OS](https://img.shields.io/badge/OS-Windows%2011%20%7C%20Linux%20VPS-0078D4?style=flat-square)](./docs/02-windows-dual-channel.md)
[![macOS Community Beta](https://img.shields.io/badge/macOS-Community%20Beta-yellow?style=flat-square)](./docs/08-macos-dual-channel-and-isolation.md)
[![Tunnel](https://img.shields.io/badge/Tunnel-sing--box%20VLESS--Reality-D97757?style=flat-square)](./docs/01-vps-and-network.md)
[![Kill Switch](https://img.shields.io/badge/Kill%20Switch-Windows%20Firewall%20WFP%20v4-2EA043?style=flat-square)](./docs/05-firewall-killswitch-and-testing.md)
[![Agent Ready](https://img.shields.io/badge/AI%20Agent-Auto--Setup%20Ready-8957E5?style=flat-square)](./AGENT-GUIDE.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](./LICENSE)

**面向多 AI 并行工作流的 Windows 11 双通道网络隔离、Fail-Closed 内核级断线熔断、多客户端（Web / CLI / VS Code / Desktop 蓝图）与账号合规实战工程模板**

*Dual-Channel Network Isolation · Single-Outbound Fail-Closed Tunnel · Atomic WFP Kill Switch · Agent-Executable Playbook*

</div>

---

> **English Summary**  
> Claude Safe Workbench is a Windows 11 networking template for running Claude alongside an existing system proxy. It includes a dedicated sing-box tunnel, a watchdog, separate CLI and VS Code settings, and per-application Windows Firewall rules. The Hyper-V gateway is a design blueprint. Windows scripts read machine-specific settings from `config/env.local.json`. See the [setup guide](./AGENT-GUIDE.md).
>
> v1.1 adds a macOS Community Beta for Apple silicon and Intel, with a per-user LaunchAgent and isolated CLI and VS Code launchers. End-to-end Mac testing is pending. [macOS guide](./docs/08-macos-dual-channel-and-isolation.md)

---

## 为什么需要这个项目？

很多开发者在 Windows 上同时使用多套 AI 工具（例如日常用主代理客户端跑其他海外工具、国内网站直连，同时又希望在纯净的专属线路下稳定使用 Claude Web / Claude Code CLI / VS Code 扩展）。传统“全机切全局代理”的做法有两个痛点：

1. **破坏原有工作流**：每次用 Claude 都要切全局代理，导致其他 AI 工具断流、国内软件变慢或触发异地风控；
2. **隐形泄露与跨区串线**：仅靠桌面应用设置或 PowerShell 环境变量远远不够——主代理重启、TUN 抢占路由、`nvm` 符号链接路径失效、命令行从 CMD/Git Bash 误启动、第三方工具向默认 `~/.claude` 注入钩子，任何一环疏漏都可能造成非预期直连或跨区切换。

**本项目的核心设计原则：**
- **双通道并行共存**：主代理（TUN / 系统代理）保持原样不动；目标工作负载只走独立的本地回环端口（默认 `127.0.0.1:10890`），外层隧道显式绕开主虚拟网卡直连物理网卡。
- **故障时阻断直连**：`sing-box` 客户端仅配置隧道出站。Windows 防火墙按可执行文件路径阻断非回环 IPv4/IPv6 连接。升级或移动程序后需复核实际受保护的路径。
- **本机配置与公开模板**：Windows 脚本从 `config/env.local.json` 读取本机设置。仓库提供示例配置、Git 忽略规则和推送前隐私扫描脚本。
- **实测与蓝图严格区分**：已在 Windows 11 实机穿透验证的方案直接交付可运行脚本；尚未全链路实机验收的高级桌面端方案明确标为**架构蓝图**并给出完整验收标准。

---

## 核心隔离架构图

```mermaid
flowchart LR
    subgraph Host["Windows 11 宿主机（双通道物理隔离）"]
        Daily["日常浏览器 / 其他 IDE / 国内应用"]
        MainVPN["既有主代理客户端 (TUN + 系统代理)"]

        Web["隔离指纹浏览器 (AdsPower)"]
        CLI["Claude Code CLI (PowerShell 锁 + 金库)"]
        VSC["隔离版 VS Code (--user-data-dir + --extensions-dir)"]
        WFP["Windows 防火墙 WFP 内核阻断 (仅放行 127.0.0.1)"]
        SB["独立 sing-box.exe (127.0.0.1:10890 + Watchdog)"]
    end

    subgraph Cloud["远端出口（互不串线）"]
        DailyExit["日常多地区节点 / 国内直连"]
        VPS["独享纯净 VPS (VLESS + Vision + Reality, TCP 8443)"]
    end

    Daily --> MainVPN --> DailyExit
    Web -->|"SOCKS5 127.0.0.1:10890"| SB
    CLI -->|"HTTP/S 127.0.0.1:10890"| SB
    VSC -->|"Proxy + Env 127.0.0.1:10890"| SB
    Web -.->|"非回环直连"| WFP
    CLI -.->|"非回环直连"| WFP
    WFP -->|"内核级直接掐断"| Blocked["BLOCKED (Fail-Closed)"]
    SB -->|"bind_interface 绕开主 TUN"| VPS --> Claude["Claude / Claude Code"]
```

---

## 能力与验证状态

| 模块 | 目标端 | 状态 | 核心保障机制 | 详情文档 |
|---|---|---|---|---|
| **服务端与链路基建** | Linux VPS (`sing-box v1.14.5`) | 🟢 **实机已验证** | `VLESS + XTLS-Vision + Reality`、Swap、BBR、IPv4 优先、`ufw` 最小端口暴露 | [`01-vps-and-network.md`](./docs/01-vps-and-network.md) |
| **双通道与守护进程** | Windows 本机独立隧道 | 🟢 **实机已验证** | 单出站无 `direct`、`bind_interface` + `auto_detect_interface`、Watchdog 3 秒自愈 | [`02-windows-dual-channel.md`](./docs/02-windows-dual-channel.md) |
| **网页端隔离** | AdsPower (`SunBrowser`) | 🟢 **实机已验证** | 固定代理、WebRTC 禁用、真实硬件参数（去假噪音）、防误触桌面 PWA 指南 | [`03-web-adspower-guide.md`](./docs/03-web-adspower-guide.md) |
| **终端与 IDE 隔离** | `claude` CLI + 隔离版 VS Code | 🟢 **实机已验证** | `CLAUDE_CONFIG_DIR` 隔离金库（内置代理兜底）、`try/finally` 环境还原、双目录隔离 | [`04-cli-vscode-isolation.md`](./docs/04-cli-vscode-isolation.md) |
| **内核级物理熔断** | Windows Defender Firewall (WFP) | 🟢 **实机已验证** | `fsutil` 展开符号链接/硬链接、v4 零空窗原子切换、10 项防假绿严格体检 | [`05-firewall-killswitch-and-testing.md`](./docs/05-firewall-killswitch-and-testing.md) |
| **原生桌面端隔离** | Claude Desktop (`Chat`/`Cowork`/`Code`) | 🔵 **架构设计蓝图** | Hyper-V 专属 Win11 VM + 双网卡 Linux `sing-box TUN` & `nftables` 持久关断网关 | [`06-claude-desktop-architecture.md`](./docs/06-claude-desktop-architecture.md) |
| **账号、账单与合规** | 全平台日常使用纪律 | 🟢 **实操汇总** | 邮箱/收信防泄露、温和过渡、合法地区账单对齐、Monthly/Yearly 避坑、申诉指引 | [`07-account-billing-and-safety.md`](./docs/07-account-billing-and-safety.md) |
| **macOS 双通道与客户端隔离（v1.1）** | Apple 芯片 / Intel Mac | 🟡 **Community Beta** | 用户登录后启动隧道，CLI / VS Code 启动前校验出口；出站阻断须按所选方案在 Mac 实机验收 | [macOS 部署与验收](./docs/08-macos-dual-channel-and-isolation.md) |

---

## 快速开始

```powershell
git clone https://github.com/yanhao3214/claude-safe-workbench.git
cd claude-safe-workbench
```

> [!IMPORTANT]
> Linux 安装脚本会重启 sing-box，并配置 UFW。重复运行默认沿用现有配置和凭据；显式设置 `ROTATE_CREDENTIALS=true` 会轮换凭据，需同步更新客户端。运行前核对 SSH 端口，可用 `SSH_PORT` 补充多个端口（逗号分隔）。
>
> 每个工作区应使用独立的 `firewallRuleGroup`。撤销会删除指定组内的全部规则。Hyper-V 网关模板会清空虚拟机现有的 nftables 规则集，请仅在专用测试虚拟机内验证。

**macOS 用户**从[第 08 章](./docs/08-macos-dual-channel-and-isolation.md)开始。复制配置模板后，按该章设置 LaunchAgent、验证出口，并检查应用的出站规则。启动器和体检脚本位于 [scripts/macos/](./scripts/macos/)。

### Windows 方式一：由本地 AI Agent 协助配置

把这个仓库克隆到本地后，在支持终端/代码库读取的 AI 编程助手（如 Antigravity、Codex、Claude Code 等）中直接发送下面这段话：

> 请阅读这个项目的 `AGENT-GUIDE.md`，先根据我的情况确认路线并只读检查我当前的 Windows 环境与原有主代理客户端。不要跳过备份和确认步骤，等我同意后再替我生成 `config/env.local.json`、`config/sing-box.client.local.json` 并按步骤完成配置与体检验收。

### 方式二：手动 5 步部署（Windows 11）

1. **准备纯净 VPS 并部署服务端**：参考 [`docs/01-vps-and-network.md`](./docs/01-vps-and-network.md)，在你的 Linux VPS 上运行 [`scripts/linux/setup-singbox-reality.sh`](./scripts/linux/setup-singbox-reality.sh) 记录输出的 `uuid`、`public_key`、`short_id`。
2. **下载 `sing-box` 客户端内核**：从 [sing-box Releases](https://github.com/SagerNet/sing-box/releases) 下载 Windows `amd64` 版（推荐 `v1.14.5+`），将 `sing-box.exe` 放入仓库根目录的 `bin\` 文件夹（`bin/sing-box.exe`，已被 `.gitignore` 忽略）。
3. **复制并填写配置模板**：
   - 将 [`config/env.example.json`](./config/env.example.json) 复制为 `config/env.local.json`，填入你的 `expectedExitIp`、目标时区、物理网卡与本机路径；
   - 将 [`config/sing-box.client.example.json`](./config/sing-box.client.example.json) 复制为 `config/sing-box.client.local.json`，填入 VPS IP、端口、UUID、Public Key、Short ID 与物理网卡名 `bind_interface`。
4. **注册开机守护与防火墙物理熔断**：
   - 普通 PowerShell 运行 [`scripts/windows/register-tunnel-task.ps1`](./scripts/windows/register-tunnel-task.ps1) 启动后台守护；
   - 双击 [`scripts/windows/启用-防火墙物理熔断.bat`](./scripts/windows/启用-防火墙物理熔断.bat)（弹出 UAC 点允许）写入内核级阻断规则；
   - 按 [`docs/04-cli-vscode-isolation.md`](./docs/04-cli-vscode-isolation.md) 把 [`scripts/windows/profile-snippet.ps1`](./scripts/windows/profile-snippet.ps1) 加入你的 PowerShell Profile。
5. **核对配置并验证断线行为**：双击 [`scripts/windows/一键环境体检.bat`](./scripts/windows/一键环境体检.bat) 检查出口和活动规则。随后按[防火墙验收说明](./docs/05-firewall-killswitch-and-testing.md)验证目标程序的实际阻断行为。

---

## 目录导航

```text
claude-safe-workbench/
├── AGENT-GUIDE.md                          # 给 AI Agent 看的标准化落地与验收指南
├── config/
│   ├── env.example.json                    # 单一配置中心模板（复制为 env.local.json）
│   ├── sing-box.client.example.json        # 客户端单出站无直连配置模板
│   ├── sing-box.server.example.json        # Linux 服务端 VLESS-Reality 模板
│   ├── claude-vault.settings.example.json  # CLI 隔离金库配置模板
│   ├── vscode-isolated.settings.example.json # 隔离版 VS Code 设置模板
│   ├── nftables-gateway.example.conf       # [蓝图] Hyper-V 旁路网关 nftables 防漏规则
│   ├── com.claude-safe-workbench.sing-box.plist.example  # macOS 用户级 LaunchAgent
│   └── pf-macos-anchor.example.conf        # macOS PF anchor 手动参考模板
├── docs/
│   ├── …                                   # 01 ~ 07 模块化实战手册
│   └── 08-macos-dual-channel-and-isolation.md  # macOS Community Beta 与实机验收清单
└── scripts/
    ├── audit-secrets.ps1                   # Git 推送前敏感信息扫描脚本
    ├── linux/setup-singbox-reality.sh      # 服务端一键初始化脚本
    ├── macos/                              # Beta 启动器、体检、shell 函数与模板渲染
    └── windows/                            # 启动器、守护脚本、原子防火墙、体检与 .bat 入口
```

---

## 安全提醒与免责声明

- **请遵守服务条款**：本项目旨在探讨 Windows 网络栈隔离、企业/个人开发环境的 Fail-Closed 出站保护、以及正当使用多地区 SaaS 工具时的工程稳定性实践。请务必基于真实合法的个人身份、合规支付方式及受支持地区服务条款使用相关 AI 产品。
- **提交前审计**：执行 `git add` 后运行 [`scripts/audit-secrets.ps1`](./scripts/audit-secrets.ps1)。脚本同时检查工作区和暂存区，敏感文件被强制暂存也会报错。修正后重新暂存，再运行审计。
