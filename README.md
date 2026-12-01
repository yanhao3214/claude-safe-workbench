<div align="center">

![Claude Safe Workbench](assets/banner.png)

# Claude Safe Workbench

[![OS](https://img.shields.io/badge/OS-Windows%2011%20%7C%20Linux%20VPS-0078D4?style=flat-square)](./docs/02-windows-dual-channel.md)
[![macOS Community Beta](https://img.shields.io/badge/macOS-Community%20Beta-yellow?style=flat-square)](./docs/08-macos-dual-channel-and-isolation.md)
[![Tunnel](https://img.shields.io/badge/Tunnel-sing--box%20VLESS--Reality-D97757?style=flat-square)](./docs/01-vps-and-network.md)
[![Kill Switch](https://img.shields.io/badge/Kill%20Switch-Windows%20Firewall%20WFP%20v4-2EA043?style=flat-square)](./docs/05-firewall-killswitch-and-testing.md)
[![Agent Ready](https://img.shields.io/badge/AI%20Agent-Auto--Setup%20Ready-8957E5?style=flat-square)](./AGENT-GUIDE.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg?style=flat-square)](./LICENSE)

**面向多 AI 并行工作流的双通道网络隔离、Fail-Closed 内核级断线熔断、多端隔离（Web / CLI / VS Code / Desktop 蓝图）与账号合规实战工程模板**

*Dual-Channel Network Isolation · Single-Outbound Fail-Closed Tunnel · Atomic WFP Kill Switch · Agent-Executable Playbook*

[痛点对照](#常见的出口泄漏场景) · [双通道架构](#核心隔离架构图) · [VPS 选型与纯净度体检](#vps-选型与-ip-纯净度速查) · [十大踩坑雷区](#十大高危雷区与工程暗坑速查) · [日常使用 Claude](#日常使用-claude-的注意事项) · [能力矩阵](#能力与验证状态) · [快速开始](#快速开始)

</div>

---

> **English Summary**  
> **Claude Safe Workbench** is a production-hardened Windows 11 networking template and field manual for developers running Claude alongside an existing system/TUN proxy without cross-contamination. It pairs a single-outbound `sing-box` tunnel (`VLESS + XTLS-Vision + Reality`, zero `direct` fallback) with a silent crash-recovery watchdog, isolated CLI & VS Code vaults (`--user-data-dir` + `--extensions-dir`), zero-gap atomic Windows Firewall (WFP) non-loopback kill-switch rules (resolving symlinks and NTFS hardlinks), a Hyper-V + `nftables` blueprint for Windows Desktop, and a macOS Community Beta (`v1.1`) powered by `LaunchAgent`. Machine-specific settings stay strictly in `.gitignore`d `config/env.local.json`, audited by `scripts/audit-secrets.ps1`. See [`AGENT-GUIDE.md`](./AGENT-GUIDE.md).

---

> 📖 **第一次来，建议先读这篇实战长文**：[《终结 Claude 防封玄学：一个工程师的双通道物理隔离与内核级防漏实战》](./docs/00-field-guide-article.md)。从注册、使用到断开隧道验证，配有 4 张高清图解和避坑速查。

## 常见的出口泄漏场景

在 Windows 上保留日常代理，同时给 Claude Web、CLI 和 IDE 指定单独出口时，需要分别核对浏览器、终端及其子进程实际走哪条线路。

| 常见配置 | 可能出现的问题 | 本项目的工程解法 |
|---|---|---|
| **用共享节点分流，或手动切换全局代理** | 切换后，后台进程和仍打开的标签页可能从另一个出口发起新请求 | **双通道并行**：目标工具使用本地 `127.0.0.1:10890`，外层用 `bind_interface` 选择物理接口 |
| **只在终端脚本设 `HTTP_PROXY` 环境变量** | 从 CMD、Git Bash、`pwsh -NoProfile` 或子进程误启直接裸连；或父终端带有 `NO_PROXY=*` 让预检探针失效 | **内核级物理熔断 + 抗污染预检**：Windows 防火墙直接封死程序所有非回环 IPv4/IPv6 出站；预检使用 `System32\curl.exe -q --noproxy` |
| **用 `New-NetFirewallRule` 写死 `nvm` 路径** | `nvm` 的符号链接与 npm 的 NTFS 硬链接会导致 WFP 规则**静默匹配失败**，体检看似正常、实测照样直连 | **严格硬链接展开**：强制用 `fsutil hardlink list` 解析全部真实物理映像路径，v4 蓝绿原子切换杜绝更新空窗 |
| **启动隔离 VS Code 只传 `--user-data-dir`** | VS Code 的扩展默认仍装进共享 `~/.vscode/extensions`，日常普通 VS Code 会顺带加载扩展并漏扫内置二进制 | **双目录物理隔绝**：强制同时传入 `--user-data-dir` 与 `--extensions-dir`，并将扩展内置 `claude.exe` 纳入防火墙 |
| **每次启动都随机化浏览器参数** | 同一测试前后的浏览器环境不同，难以复现问题 | 保留真实设备参数，在同一配置中验证代理和 WebRTC 行为 |
| **在双通道宿主机直接装原生 Claude Desktop** | Electron 强吃系统代理，`CoworkVMService` 的 Hyper-V NAT 完全无视环境变量，MSIX 更新还会换路径 | **诚实分离 + Hyper-V 蓝图**：明确标出风险边界，提供独立工作站 VM + `nftables` 持久丢弃网关完整蓝图 |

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

## VPS 选型与 IP 纯净度速查

> 完整买机避坑、四站指标详情及 Linux 一键部署脚本见 👉 [`docs/01-vps-and-network.md`](./docs/01-vps-and-network.md)

### 1. 四类出口路线一眼决策

| 路线 | IP 归属与共享度 | 推荐度 | 核心结论 |
|---|---|---|---|
| **普通共享机场** | 多用户共用机房节点 | ❌ **不建议** | 出口可能轮换，难以复现需要固定出口的测试 |
| **独享静态住宅代理 (ISP)** | 真实民宅宽带 IP | 🟡 **备选** | 纯净度高，但国内直连常较慢且需额外配置中转 |
| **原生家宽 / 双 ISP 属性 VPS** | 当地宽带 ASN、独享固定 IP | ⭐ **最推荐** | 性价比与纯净度最佳平衡，配合本架构双通道只走 Claude，省流量又干净 |
| **优化线路机房 VPS** | Hosting / BGP 机房段 | 🟡 **备选** | 可优先测试跨网延迟、晚高峰稳定性和出口是否固定 |

**买 VPS 三条铁律**：① **第一单永远选月付**，先验净 IP 再决定长留；② 配置 **2 核 / 512MB~1GB + Swap** 足以稳跑单人隧道，把预算花在 **IP 与 ASN 质量**上；③ 严守**一人一机一 IP**，绝不借人共用，设好到期续费提醒防逾期清机丢 IP。

### 2. 用四组检测核对网络出口

这些站点能看到发起请求的出口 IP，第三方自评的信誉分也只反映该站的判断。使用 Claude 的地区资格以实际所在地及 Anthropic 的政策为准。[支持地区政策](https://www.anthropic.com/legal/supported-regions)

| 检测站点 / 命令 | 重点看什么 | 如何解读 |
|---|---|---|
| **[IPPure](https://ippure.com/) & [网络环境页](https://ippure.com/claude)** | IP、ASN、住宅或机房标签 | 核对出口与运营商是否符合配置预期 |
| **[BrowserScan](https://www.browserscan.net/)** | DNS、WebRTC | 检查浏览器是否暴露了测试预期之外的网络地址 |
| **[cleanip.io](https://cleanip.io/) & [ip.net.coffee](https://ip.net.coffee/)** | 多关联域名标签与信任分 | 关联域名绿灯通过，无大面积标黑或死循环挑战盾 |
| **官方双域名 `/cdn-cgi/trace`** | `claude.ai` 与 `claude.com` 的 `ip=` / `loc=` / `ts=` | 两者 `ip=` 严格等于你的 VPS IP，`loc=` 对齐国家码，时钟误差 `< 2s` |

```powershell
# 终端一键复核双域名出口（Windows PowerShell）
curl.exe -q -fsS --max-time 10 --noproxy "localhost,127.0.0.1,::1" -x http://127.0.0.1:10890 https://claude.ai/cdn-cgi/trace
curl.exe -q -fsS --max-time 10 --noproxy "localhost,127.0.0.1,::1" -x http://127.0.0.1:10890 https://claude.com/cdn-cgi/trace
```

---

## 十大高危雷区与工程暗坑速查

> [!WARNING]
> **5 个本地工程隐形暗坑**（详见 [`第 03～06 章`](./docs/05-firewall-killswitch-and-testing.md)）：
> 1. **`nvm` 符号链接 + 硬链接导致防火墙“假保护”**：直接填符号链接路径进 Windows 防火墙不会拦截真实 `claude.exe`，必须经 `fsutil hardlink list` 展开。
> 2. **隔离 VS Code 漏加 `--extensions-dir`**：扩展会串回日常共享目录；且装完官方 `Claude Code` 扩展后必须重刷一次防火墙纳入其自带的第二个 `claude.exe`。
> 3. **直接从桌面双击 AdsPower 生成的 PWA 图标**：脱离管理器打开会丢失 `--extended-parameters` 注入的代理与指纹，推荐管理器开启后拖独立窗 + `F11` 全屏沉浸。
> 4. **复测前随机更换浏览器参数**：保留同一配置，每次只改一项，再对比代理、DNS 和 WebRTC 的结果。
> 5. **在日常双通道宿主机裸装原生 Claude Desktop**：`CoworkVMService` 走的 Hyper-V NAT 完全无视系统/环境变量代理，请使用第 06 章 Hyper-V 隔离方案。

### 日常使用 Claude 的注意事项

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

## 能力与验证状态

| 模块 | 目标端 | 状态 | 核心保障机制 | 详情文档 |
|---|---|---|---|---|
| **实战导读** | Web、CLI、VS Code 与 Desktop | **入门长文** | 从出口体检读到断线验收，串起 Windows 实机经验、Desktop 蓝图与 macOS Beta | [第 00 章 · 通俗实战长文](./docs/00-field-guide-article.md) |
| **服务端与链路基建** | Linux VPS (`sing-box v1.14.5`) | 🟢 **实机已验证** | `VLESS + XTLS-Vision + Reality`、Swap、BBR、IPv4 优先、默认复用凭据、`ufw` 防锁死 | [`01-vps-and-network.md`](./docs/01-vps-and-network.md) |
| **双通道与守护进程** | Windows 本机独立隧道 | 🟢 **实机已验证** | 单出站无 `direct`、`bind_interface` + `auto_detect_interface`、Watchdog 3 秒自愈 | [`02-windows-dual-channel.md`](./docs/02-windows-dual-channel.md) |
| **网页端隔离** | AdsPower (`SunBrowser`) | 🟢 **实机已验证** | 固定代理、WebRTC 禁用、真实硬件参数（去假噪音）、防误触桌面 PWA 指南 | [`03-web-adspower-guide.md`](./docs/03-web-adspower-guide.md) |
| **终端与 IDE 隔离** | `claude` CLI + 隔离版 VS Code | 🟢 **实机已验证** | `CLAUDE_CONFIG_DIR` 隔离金库（内置代理兜底）、`try/finally` 环境还原、双目录隔离 | [`04-cli-vscode-isolation.md`](./docs/04-cli-vscode-isolation.md) |
| **内核级物理熔断** | Windows Defender Firewall (WFP) | 🟢 **实机已验证** | `fsutil` 展开符号链接/硬链接、v4 零空窗原子切换、10 项防假绿严格体检 | [`05-firewall-killswitch-and-testing.md`](./docs/05-firewall-killswitch-and-testing.md) |
| **原生桌面端隔离** | Claude Desktop (`Chat`/`Cowork`/`Code`) | 🔵 **架构设计蓝图** | Hyper-V 专属 Win11 VM + 双网卡 Linux `sing-box TUN` & `nftables` 持久关断网关 | [`06-claude-desktop-architecture.md`](./docs/06-claude-desktop-architecture.md) |
| **账号、账单与合规** | 个人账号 | **使用指南** | 登录凭据、订阅与支付、用量提示、账号警告与申诉 | [`07-account-billing-and-safety.md`](./docs/07-account-billing-and-safety.md) |
| **macOS 双通道与客户端隔离（v1.1）** | Apple 芯片 / Intel Mac | 🟡 **Community Beta** | 用户级 LaunchAgent 守护、`zsh` 子壳零污染隔离、LuLu/PF/VM 三路出站保护方案 | [`08-macos-dual-channel-and-isolation.md`](./docs/08-macos-dual-channel-and-isolation.md) |

---

## 快速开始

```powershell
git clone https://github.com/yanhao3214/claude-safe-workbench.git
cd claude-safe-workbench
```

> [!IMPORTANT]
> - Linux 安装脚本重复运行默认**复用已有配置和凭据**；仅在显式设置 `ROTATE_CREDENTIALS=true` 时才轮换凭据。运行前确认 SSH 端口（可用逗号分隔传入多个端口 `SSH_PORT=22,2222`），脚本无法确认管理端口时会自动停在启用 UFW 之前。
> - Windows 防火墙撤销脚本严格限定只删除当前 `config/env.local.json` 中 `firewallRuleGroup` 所属规则（绝不跨工作区误删）。Hyper-V 网关模板会重置测试网关虚拟机上的 `nftables` 规则集，请仅在专用测试网关 VM 中使用。

**macOS 用户**请直接从 [`第 08 章`](./docs/08-macos-dual-channel-and-isolation.md) 开始（配置 `LaunchAgent`、导出隔离 CLI/VS Code 脚本位于 [`scripts/macos/`](./scripts/macos/)）。

### Windows 方式一：直接丢给本地 AI Agent 自动帮你落地（推荐）

把本仓库克隆到本地后，直接在你的 AI 编程助手（Antigravity、Codex、Claude Code 等）里发送以下提示词：

> 请阅读这个项目的 `AGENT-GUIDE.md`，先根据我的情况确认路线并只读检查我当前的 Windows 环境与原有主代理客户端。不要跳过备份和确认步骤，等我同意后再替我生成 `config/env.local.json`、`config/sing-box.client.local.json` 并按步骤完成配置与体检验收。

### Windows 方式二：手动 5 步快速部署

1. **部署纯净 VPS 服务端**：按 [`01-vps-and-network.md`](./docs/01-vps-and-network.md) 在 Linux VPS 运行 [`scripts/linux/setup-singbox-reality.sh`](./scripts/linux/setup-singbox-reality.sh)，记下输出的连接凭据。
2. **放入 `sing-box` 客户端内核**：从 [sing-box Releases](https://github.com/SagerNet/sing-box/releases) 下载 Windows `amd64` 版（推荐 `v1.14.5+`），将 `sing-box.exe` 放进仓库 `bin\sing-box.exe`（已被 `.gitignore` 忽略）。
3. **初始化本机配置中心**：
   - 复制 [`config/env.example.json`](./config/env.example.json) → `config/env.local.json`，填写你的出口 IP、目标时区与本机路径；
   - 复制 [`config/sing-box.client.example.json`](./config/sing-box.client.example.json) → `config/sing-box.client.local.json`，填入服务端 IP、端口、UUID、Public Key、Short ID 与物理网卡名 `bind_interface`。
4. **注册守护任务与防火墙物理熔断**：
   - 运行 [`scripts/windows/register-tunnel-task.ps1`](./scripts/windows/register-tunnel-task.ps1) 启动后台开机自启与崩溃守护；
   - 双击 [`scripts/windows/启用-防火墙物理熔断.bat`](./scripts/windows/启用-防火墙物理熔断.bat)（通过 UAC 授权）写入原子防火墙规则；
   - 将 [`scripts/windows/profile-snippet.ps1`](./scripts/windows/profile-snippet.ps1) 加入 PowerShell Profile。
5. **一键体检与绕过穿透验收**：双击 [`scripts/windows/一键环境体检.bat`](./scripts/windows/一键环境体检.bat) 核对全绿 `[OK]`，再按 [`第 05 章`](./docs/05-firewall-killswitch-and-testing.md) 执行无账号防火墙穿透自测。

---

## 目录导航

[第 00 章 · 通俗实战长文](./docs/00-field-guide-article.md) 从头讲一遍整套做法。按平台或具体问题查阅时，可展开下方目录找对应章节。

<details>
<summary>点击展开完整仓库目录树（含全部配置模板、文档与跨平台脚本）</summary>

```text
claude-safe-workbench/
├── AGENT-GUIDE.md                                      # 给 AI Agent 看的标准化落地与验收指南
├── LICENSE                                             # MIT 开源协议
├── README.md                                           # 项目首页与速查手册
├── assets/
│   ├── banner.png                                      # 项目 Banner
│   └── guide/                                          # 第 00 章的四张公开图解
├── config/
│   ├── env.example.json                                # 单一配置中心模板（复制为 env.local.json）
│   ├── sing-box.client.example.json                    # 客户端单出站无直连配置模板
│   ├── sing-box.server.example.json                    # Linux 服务端 VLESS-Reality 模板
│   ├── claude-vault.settings.example.json              # CLI 隔离金库配置模板
│   ├── vscode-isolated.settings.example.json           # 隔离版 VS Code 设置模板
│   ├── nftables-gateway.example.conf                   # [蓝图] Hyper-V 旁路网关 nftables 防漏规则
│   ├── com.claude-safe-workbench.sing-box.plist.example# [macOS] 用户级 LaunchAgent 模板
│   └── pf-macos-anchor.example.conf                    # [macOS] PF anchor 只读参考规则
├── docs/
│   ├── 00-field-guide-article.md                       # 通俗实战长文与避坑速查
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

如果这份实战工程方案帮你省去了反复排坑、重装系统或误触风控的麻烦，欢迎点亮右上角 **Star** 收藏备用 ⭐

非常欢迎以下形式的 Issue 与 PR 共建：
- **macOS 实机验收回执**：按 [`第 08 章`](./docs/08-macos-dual-channel-and-isolation.md) 跑完 LuLu / Little Snitch / PF / UTM 实机 6 项验收的脱敏测试记录；
- **Hyper-V 方案 A 实机优化**：不同网卡拓扑下的 `nftables` / `Cowork` 嵌套虚拟化实测经验；
- **新增客户端隔离边界发现**：如 Electron / IDE 更新导致的新子进程或路径变化提醒。

---

## 安全提醒与免责声明

- **请遵守服务条款**：本项目旨在探讨操作系统的双通道网络隔离、Fail-Closed 出站保护、以及跨区域研发环境工程稳定性实践。请务必基于真实合法的个人身份、合规支付方式及受支持地区服务条款使用相关 AI 产品。
- **提交前隐私审计**：每次执行 `git add` 后请先运行 [`scripts/audit-secrets.ps1`](./scripts/audit-secrets.ps1)。脚本同时扫描工作区与 Git 暂存区，若误暂存 `*.local.json`、私钥或真实 IP 会直接阻断报错。
