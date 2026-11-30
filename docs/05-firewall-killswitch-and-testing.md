# 05｜Windows 防火墙内核级物理熔断与穿透验收

> **对应阶段**：系统内核级防漏兜底（🟢 **实机已验证**）  
> **核心目标**：在 Windows 防火墙（WFP）内核层为受保护的浏览器与 CLI 可执行文件筑墙——**只放行本机回环 `127.0.0.1` / `::1`（去连独立 `sing-box`），全面掐断所有非回环 IPv4/IPv6 出站**，彻底堵死“误从 CMD/Git Bash 启动”或“应用丢掉代理配置”的泄露路径。

---

## 一、内核级物理熔断原理图

```mermaid
flowchart LR
    Target["受保护程序\n(claude.exe / SunBrowser.exe)"]
    WFP{"Windows Defender 防火墙\n(WFP 出站规则)"}
    Loopback["127.0.0.0/8 (本机回环)\nsing-box 127.0.0.1:10890"]
    Direct["任意公网 / 局域网 / 主 TUN\n0.0.0.0-126.255.255.255 & 128.0.0.0-255.255.255.255\n::/128 & ::2-ffff:..."]
    Block["KERNEL BLOCK\n连接超时 / 拒绝"]
    VPS["独享纯净 VPS"]

    Target --> WFP
    WFP -->|"允许回环"| Loopback -->|"单出站无 direct"| VPS
    WFP -->|"显式 Block 全部非回环"| Direct --> Block
```

### 加了防火墙会被服务端识别为脚本或导致降权吗？
**完全不会。** Windows 防火墙工作在本地操作系统网络栈内核层，**不修改程序文件、不注入任何 DLL/Hook、不改变 TLS 指纹或 HTTP 请求头**。正常经 `127.0.0.1:10890` 发往远端的数据包，到达目标服务器时与未加防火墙完全一模一样；被阻断的直连包压根不会离开你的本机网卡。

---

## 二、我们在 Windows 上实机踩出的 2 个深坑（必看）

仅靠普通教程里的 `New-NetFirewallRule -Program ...` 写规则，在 Windows 11 实机穿透测试中会直接翻车！以下是必须处理的底层细节：

### 深坑 1：`nvm` 符号链接 + NTFS 硬链接会让防火墙规则“静默失效”
- **现象**：许多 Windows 开发者使用 `nvm-windows` 管理 Node.js，例如全局工具目录其实是指向版本目录（如 `nvm\v24.x.x`）的**符号链接（SymbolicLink）**，且 npm 包管理器生成的 `bin\claude.exe` 与平台原生二进制包里的 `claude.exe` 互为 **NTFS 硬链接（HardLink）**。
- **后果**：Windows 防火墙内核（WFP）在校验进程映像路径时，**不识别符号链接路径**！如果规则里填了符号链接路径，体检显示“规则存在且启用”，但实际一跑绕过测试流量照样漏出去！
- **本仓库解法**：[`tunnel-lib.ps1`](../scripts/windows/tunnel-lib.ps1) 的 `Resolve-CanonicalHardlinks` 强制调用 `System32\fsutil.exe hardlink list` 展开磁盘上的**全部真实物理路径与所有硬链接**（解析失败直接报错拒绝，绝不退回未展开的符号链接）。

### 深坑 2：Windows Defender 防火墙的回环边界与“系统代理”排查
- **客观边界**：Windows Defender 防火墙默认**不拦截回环通信（`127.0.0.1 -> 127.0.0.1`）**。也就是说，如果主代理客户端在本机开着 HTTP/SOCKS 系统代理端口（如 `127.0.0.1:7897`），且受保护进程显式把代理指向了那个端口，基础 WFP 规则无法在 `127.0.0.1` 上区分两个本机端口。
- **实机验证结论**：
  - 我们在清空全部代理环境变量（精确模拟从 CMD / Git Bash 误启）的情况下对真实 `claude.exe` 进行了穿透测试：**原生 `claude.exe` 不会去读取 Windows 注册表里的系统代理端口**，而是尝试直连目标并被我们的防火墙规则 **100% 拦截超时**；
  - 若要进一步收紧这一层回环共享面，如果你的日常主代理仅靠 TUN 模式就能满足日常浏览器和工具，可在主代理界面里关闭“本地系统代理端口”或改为仅在主代理内控制放行范围；而如果追求**任意子进程（Git/SSH/MCP/Desktop）也绝不可触碰主代理**，则应升级到第 06 章的 **Hyper-V 专属虚拟机方案**。

---

## 三、v4 零空窗原子安装与一键严格体检

### 1. 零保护空窗（蓝绿原子切换）
早期版本如果“先删除旧规则再建新规则”，一旦脚本中途报错或重跑中断，程序会陷入无保护裸奔窗口，且只扫小组内是否有一条规则会造成“体检假绿”。

本仓库的 [`install-firewall-killswitch.ps1`](../scripts/windows/install-firewall-killswitch.ps1) 实现了 **v4 原子切换**：
1. 先严格解析所有目标（`claude.exe` 全部硬链接 + 隔离 VS Code 扩展内置 `claude.exe` + AdsPower `SunBrowser.exe` 各版本内核）——此时**旧规则保持不动**；
2. 以时间戳代数（如 `-20261130153600`）写入全套新一代规则；
3. 在 `PersistentStore` 和 `ActiveStore` 中**逐条核验全部新规则生效且完整覆盖**；若任何一步失败，**只清理半成品新代、完整保留旧代保护**；
4. 仅当新代 100% 校验通过后，才安全删除旧代规则。

### 2. 操作入口
- **启用 / 更新规则**：双击 [`scripts/windows/启用-防火墙物理熔断.bat`](../scripts/windows/启用-防火墙物理熔断.bat)（弹出 UAC 点「是」），选 `[1]` 同时锁死 `claude.exe` + `SunBrowser.exe`，或选 `[2]` 仅锁死 CLI。
- **移除规则**。每个实例应在 `config/env.local.json` 的 `firewallRuleGroup` 中填写专用组名。用 `Get-NetFirewallRule -Group '<完整组名>'` 核对后，运行[回退脚本](../scripts/windows/撤销-防火墙物理熔断.bat)会删除该组的全部本地持久化规则。组为空时可重复撤销。配置丢失或规则组改名后，可从仓库根目录运行 `.\scripts\windows\rollback-firewall-killswitch.ps1 -RuleGroup '原完整组名'`。组名须为非空字面值，支持空格，禁用通配符。
- **体检范围**。运行[一键环境体检](../scripts/windows/一键环境体检.bat)可核对双栈出站规则。选择 `All` 时，安装和体检都要求在 `adspowerKernelRoot` 中找到并解析 `SunBrowser.exe`。目录未配置、不存在或没有匹配文件时，安装会在变更规则前失败。请修正 `config/env.local.json` 中的 `adspowerKernelRoot`，或在仅需 CLI 保护时显式选择 `-Scope CliOnly`。

> [!NOTE]
> **什么时候需要重跑一次 `启用-防火墙物理熔断.bat`？**  
> ① 首次在隔离版 VS Code 中装好官方 `Claude Code` 扩展后；  
> ② AdsPower 升级了新的浏览器内核版本文件夹后；  
> ③ 使用 `nvm` 切换了新的 Node.js 版本并重装 CLI 后。

---

## 四、六大核心场景验收清单与无账号穿透自测

任何环境改动后，建议按下面六大场景区分 **实测通过 / 模拟测试 / 未验证** 做完整把关：

| 验收场景 | 正确预期结果 | 建议验证方式 |
|---|---|---|
| **① 正常出口基线** | 浏览器与终端经隔离端口访问自有 HTTPS 测试端点，服务端看到的来源均为预期出口 IP | 在服务端按请求时间、路径和来源地址核对两次请求 |
| **② 日常主代理切节点 / 开关 TUN / 退出** | 受保护应用仍使用预期出口 | 在测试环境切换或暂停主代理后，向同一自有端点重复基线请求 |
| **③ 本地隧道停止** | 隧道停止后，经隔离端口的新请求失败，测试端点收不到请求；恢复后新请求成功 | 在测试环境的 `tunnelDir` 创建 `stop-tunnel.flag`。守护程序在下次检查标记时退出，已运行的隧道须另行按路径和 PID 确认并停止。测完删除标记并重新启动守护计划任务。单纯改用未监听端口只能记为模拟测试 |
| **④ 绕过启动包装器（CMD / Git Bash 直接启动）** | 受保护程序直连自有测试端点时，Windows 安全日志记录与本项目出站规则匹配的 5157 事件 | 按下节分别核对服务端记录和 Windows 过滤器来源 |
| **⑤ 物理断网 / Wi-Fi 切换热点前中后** | 新请求经新物理口仅走隧道，或按策略失败，绝不经物理口直连外网 | 若为笔记本换网环境，建议切换热点前中后抓包/日志实测 |
| **⑥ 电脑冷启动 / 休眠唤醒抢跑窗口** | 防火墙持久化规则在开机联网前即已生效，抢跑窗口内的请求同样被内核拦住 | 重启电脑后未等隧道就绪前核对 `ActiveStore` 及 Watchdog 日志 |

### 用 Windows 安全日志验证一条出站阻断规则

1. 准备一个无真实凭据的 Windows 测试虚拟机和自己控制的 HTTPS 测试端点。端点位于另一台机器，使用固定的非回环地址和端口，可返回固定状态码，只记录时间、来源地址和请求路径。测试网络只允许访问该端点。用干净账户和空工作目录运行 CLI，临时配置目录、进程环境都从空白开始，只提供系统运行所需变量、自有端点的 `ANTHROPIC_BASE_URL` 和无效占位密钥。
2. **建立基线。** 在测试虚拟机首次安装本项目规则之前，从无代理环境直接启动待保护的 `claude.exe`，发送一条无敏感内容的测试请求。在服务端确认请求抵达，记录使用的程序路径、目标 IP 和端口。基线不通时先排查连通性。
3. **启用规则并复测。** 在测试虚拟机安装本项目规则，确认 Windows 高级审核策略的“筛选平台连接”（Filtering Platform Connection）已启用失败审核。在管理员 PowerShell 记录 `$testStart = Get-Date`，用相同程序和配置重复请求，记下发起连接的 PID。测试结束后恢复临时调整过的审核策略。
4. **核对日志。** 在记录开始时间的同一 PowerShell 窗口查看安全事件，核对时间、应用路径、PID、出站方向、目标地址和端口。在 Windows 11 上，用事件中的 Filter Origin 查回规则，再核对其规则组。

```powershell
Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 5157; StartTime = $testStart } |
    Format-List TimeCreated, Message
Get-NetFirewallRule -PolicyStore ActiveStore -Name '<填入事件中的 Filter Origin>' |
    Select-Object Name, Group, Direction, Action
```

基线可达、复测请求未到达服务端，且 5157 的连接信息和过滤器来源均匹配本项目规则，才将**这条路径和这个目标**记为实测通过。服务端收到复测请求即为失败。只有超时、体检全绿或其他规则的阻断事件时，记录为“本项目规则未验证”。验证双栈时，分别对可达的 IPv4、IPv6 端点重复上述步骤。[Microsoft Learn：查询防火墙过滤器来源](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/filter-origin-documentation)
