# 06｜Claude Desktop 原生桌面端隔离架构（架构设计蓝图）

> [!IMPORTANT]
> **状态标注：🔵 架构设计蓝图（Architecture Blueprint — 需按验收矩阵做实机验收）**  
> 本章方案已经过严格的多轮架构评审与网络工程推演，但尚未像第 01～05 章那样在本机进行全链路实机穿透；如按本章落地，请务必完整执行文末第 5 节的实机验收项后再登录主力账号。

---

## 一、Claude Desktop vs 网页版 vs CLI：到底值不值得上桌面端？

| 维度 | **网页版 (`claude.ai`)** | **CLI / 隔离版 VS Code** | **Claude Desktop（Windows 原生桌面端）** |
|---|---|---|---|
| **核心形态** | Chat + Projects + Artifacts + 云端 Code | 终端原生 Agent / 编辑器侧边栏面板 | 三合一原生工作台：**Chat + Cowork + Code** |
| **Chat 界面差异** | 标准两栏 | 无通用 Chat | 与网页版几乎一致，额外支持**全局快捷键唤起（Quick Entry）**、Chat 内直连**本地 MCP Server**、以及将 Artifact **Install as App** |
| **Coding 能力** | 运行在 Anthropic 云端（拉 GitHub 仓库） | **CLI**：命令行极客全控制；<br>**VS Code**：编辑器内看 Diff | **`Code` 标签页**：三栏图形工作台（多会话列表 / 工具流 / 变更文件卡片与可视 Diff），原生内置 **Git Worktree 隔离并行** |
| **通用文件自动化** | 仅支持手动上传 | 靠 Shell/MCP 自行拼装 | **`Cowork` 标签页（桌面端独占）**：由 `CoworkVMService` 拉起隔离 Linux VM 挂载本地文件夹处理文档/表格/PPT |

**选型直觉**：
- 如果你追求**稳健零折腾**：**AdsPower（`F11` 沉浸模式）+ 隔离版 VS Code + 本地加固 CLI** 已经能覆盖绝大部分深度对话与本地开发需求，风险极低；
- 如果你明确需要 Desktop 的 **三栏 `Code` 图形工作台、`Cowork` 或 Chat 本地 MCP**，切勿直接装在同时开着主代理的日常宿主机上，请阅读下面原因并采用**方案 A（Hyper-V 专属虚拟机）**。

---

## 二、为什么不能在日常双通道宿主机上直接裸装 Claude Desktop？

Windows 版 Claude Desktop 存在 **6 个极具杀伤力的底层技术风险**：

1. **MSIX 容器 + Electron 强吃系统代理**：Electron 默认读取 Windows 注册表系统代理与主路由表（即主代理 TUN），极难像 AdsPower 那样仅靠快捷方式参数锁住所有后台子进程、更新器与系统通知唤醒。
2. **`CoworkVMService` 的 Hyper-V NAT 完全无视应用层代理**：安装 Desktop 会注册 `LocalSystem` 权限的系统服务 `CoworkVMService`（默认开机自启）。它内部拉起的 Linux 沙箱走 Hyper-V NAT 虚拟网卡，**完全无视 `HTTP_PROXY` 环境变量和本地端口代理**，流量直接按宿主机路由表撞进主代理 TUN 或物理宽带！
3. **MSIX 自动静默更新导致防火墙路径规则失效**：每次客户端自动小版本升级，安装目录版本号都会变化（`WindowsApps\Claude_<NewVer>\...`），第 05 章基于固定路径的防火墙规则会在更新后失效。
4. **宿主机环境特征暴露与目录冲突**：Desktop 默认读写 `%USERPROFILE%\.claude`，极易与宿主机其他开发工具冲突，同时直接暴露宿主机的本地语言、系统环境、虚拟网卡等指纹。
5. **开机托盘抢跑窗口**：Desktop 默认开机自启刷新 Session，只要早于本地隧道就绪就会裸连。
6. **子进程边界**：Desktop 派生的 MCP Server、Bash/Git/SSH 工具自行建连时不受单个 `.exe` 规则自动继承保护。

---

## 三、首选落地架构（方案 A）：Hyper-V 专属虚拟机 + 双网卡无直连网关

适用前提：**Windows 11 专业版 / 企业版（内置 Hyper-V），宿主机内存建议 `32GB+`（`64GB` 最从容，分给工作 VM `4~6 核 / 8~12GB` 内存）**。

```mermaid
flowchart LR
    subgraph Host["Windows 11 宿主机（日常工作流零改动）"]
        Daily["日常浏览器 / 其他 IDE / 日常工具"]
        MainVPN["既有主代理客户端 (保持不动)"]
        ExtSW["Hyper-V External Switch (接物理网卡)"]
        IntSW["Hyper-V Internal Switch (无宿主机路由/无ICS!)"]
    end

    subgraph GW["轻量 Linux 透明网关 VM (双网卡, 512MB RAM)"]
        EthWAN["WAN NIC (接 External)"]
        EthLAN["LAN NIC (接 Internal, 10.77.0.1/24)"]
        Nft["nftables 持久转发丢弃规则\n(禁止 LAN 直接转出 WAN!)"]
        SBGW["sing-box TUN (仅单出站 VPS:8443)"]
    end

    subgraph WorkVM["专属 Win11 工作站 VM (8-12GB RAM)"]
        WorkNIC["唯一网卡 (接 Internal, 10.77.0.10\n唯一默认网关 & DNS 指向 10.77.0.1)"]
        Desktop["Claude Desktop (Chat + Code + MCP)"]
        LocalRepo["本地 NTFS VHDX 代码盘 (Git 同步)"]
    end

    Daily --> MainVPN --> DailyNet["日常多地区出口 / 国内直连"]
    Desktop --> WorkNIC --> IntSW --> EthLAN
    EthLAN --> Nft
    Nft -->|"仅允许进入 tun0"| SBGW -->|"VLESS-Reality"| EthWAN --> ExtSW --> VPS["独享纯净 VPS"]
    Nft -.->|"sing-box 停止/断线时\nLAN->WAN 持久 DROP"| Dropped["100% 物理断网"]
```

### 方案 A 的 5 个关键工程约束（每条都不能省）

1. **Work VM 只挂 1 张 Internal（或仅主机）网卡，严禁挂 Default Switch 或 External Switch**
   - 宿主机上**不要开启**对这个 Internal 交换机的 ICS（Internet Connection Sharing）或 WinNAT；因此 Work VM 在物理拓扑上**完全没有直连宿主机宽带或主代理的路径**。
   - **唯一默认网关与 DNS** 均指向 Linux 网关 VM 的内侧地址（如 `10.77.0.1`）。
2. **Linux 网关 VM 必须用 `nftables` 建立独立于 `sing-box` 生命周期的关断规则**
   - 参考本仓库提供的蓝图配置 [`config/nftables-gateway.example.conf`](../config/nftables-gateway.example.conf)：
     - `forward` 链默认策略为 **`drop`**；
     - 先丢弃 IPv6 转发和 `LAN_IF -> WAN_IF` 报文，再检查连接状态。IPv4 新连接只能由客机子网转入 `TUN_IF`，已建立或相关连接也限于 `LAN_IF` 与 `TUN_IF` 之间；
     - `output` 链限定网关自身 WAN 口只准连你的 `VPS_IP:8443`（以及必要的 DHCP）。
   - **为什么必须写 `nftables` 而不是只靠 `sing-box TUN`？** 一旦 `sing-box` 崩溃退出导致 `tun0` 消失，没有持久 `nftables` 兜底的 Linux 路由器会退回到常规内核路由把数据包直接从 `eth0` 转出去；有了这套 `nftables`，`sing-box` 停掉的瞬间 Work VM 直接物理断网！
3. **External Switch 的宿主机网卡影响提示**
   - 如果宿主机只有一张物理网卡，首次为其创建 Hyper-V External Switch 时会短暂重置网络连接（几十秒），且建议在宿主机主代理环境下安排一个短维护窗口操作；若有第二张独立物理网卡专供 External Switch，则可与宿主机主网络完全物理隔离。
4. **Work VM 内部环境打造为干净本土开发机**
   - 系统地区、语言与时区对齐你的纯净 VPS 所在地区（如需中文输入，仅添加微软拼音输入法即可）；关闭系统定位服务；不装任何代理客户端。
   - **日常体验**：开启 Hyper-V 增强会话支持双向文字/代码剪贴板、高分屏 DPI 缩放与多显示器；日常用完直接**保存/挂起 VM 状态（Save）**，不要每次点 `Log out`。
5. **代码协作最佳实践：本地 NTFS VHDX + Git 同步，避免直接 SMB 挂活动 Git 仓库**
   - **为什么不建议直接把宿主机正在开发的 Git 仓库通过 SMB 挂载到 VM 里跑 `Code`？**  
     ① 大型项目海量小文件元数据走 SMB 往返极慢；② 宿主机与 VM 同时读写容易争用 `.git/index.lock`；③ Git 内置 `fsmonitor` 默认拒绝远程网络卷，热更新监听容易失效。
   - **推荐做法**：在 Work VM 自己的本地虚拟硬盘（NTFS VHDX）里 `git clone` 仓库（100% 原生 SSD 速度），通过 Git 分支或 Bare 仓库与宿主机同步；仅在需要快速互传大文档或构建产物时，在内部地址（`10.77.0.x`）按需开启仅限该 VM 访问的精细化 SMB 共享（TCP 445）。

### 关于在 VM 内运行 `Cowork` 的特别说明
- 如果只用 Desktop 的 `Chat` + `Code` + `MCP`，建议直接停用 VM 内的 `CoworkVMService`，省内存且稳定；
- 如果确需在 VM 内运行 **`Cowork`**：需在 Work VM 关机状态下在宿主机 PowerShell 开启嵌套虚拟化：
  ```powershell
  Set-VMProcessor -VMName "<你的工作VM名称>" -ExposeVirtualizationExtensions $true
  ```
  并在 Work VM 内部启用 `Virtual Machine Platform` 后重启，然后**务必跑一次真实的 `Cowork` 任务联网与断网关验收**（确认内层套娃虚拟机的流量也走网关且断网关时同样被 `nftables` 阻断）。

---

## 四、备选方案 B（放弃主代理，整机单出口全局 TUN）的真实取舍

如果你认为“可以彻底放弃日常主代理，也不再在宿主机并行使用其他地区 AI 工具”，把整台物理 Windows 电脑直接跑成**24 小时唯一出口的 `sing-box` 全局 TUN**：

| 维度 | 方案 A（Hyper-V 专属 VM） | 方案 B（整机唯一全局 TUN） |
|---|---|---|
| **日常国内网站 / 办公软件** | 🟢 宿主机照旧走直连/分流，零卡顿 | 🔴 所有国内网盘、网银、视频全绕远端 VPS，易触发国内异地风控或吃光 VPS 流量 |
| **多地区 AI 工具并行** | 🟢 宿主机其他工具 + VM Claude 无缝双开 | 🔴 无法同时保留其他地区的日常节点 |
| **IP 纯净度维持** | 🟢 仅纯净工作流量进 VPS | 🔴 宿主机各类国产软件后台更新、上报全灌入专属 IP |
| **临时切网防呆风险** | 🟢 永不需切网 | 🔴 一旦为续费/国内网站临时关 TUN，极易忘记后台常驻的 `CoworkVMService` 导致当场串线 |

结论：**只要硬件允许，优先方案 A；只有确定这台电脑专机专用、24 小时绝不切回直连且清理掉宿主机全部冲突工具时，才考虑方案 B。**

---

## 五、方案 A 实机上线验收矩阵（必须全部实测通过）

在登录真实账号之前，先在 Work VM 内使用浏览器的免登录测试页和隔离 `curl` 做完以下 5 项实测：

1. **基线连通性**：Work VM 内 `claude.ai/cdn-cgi/trace` 与 `claude.com/cdn-cgi/trace` 均返回预期 VPS IP，无 IPv6 泄露，DNS 解析器符合预期（无宿主机本地宽带 DNS）。
2. **宿主机主代理扰动**：宿主机主代理切换国家节点、开关 TUN、或退出主代理，Work VM 内连续请求出口 IP 纹丝不动。
3. **传输中停服，验证新旧连接**。在网关 WAN 网卡开始抓包。从 Work VM 向自有测试端点发起持续的大文件传输，确认已有数据往返，再在网关 VM 执行 `systemctl stop sing-box`。保持抓包，让原连接继续发送或重传，并从 Work VM 再发起新连接。测试端点应与隧道 VPS 使用不同的 IP，以便在 WAN 抓包中按测试端点的地址识别直连流量，即使地址经过 NAT 也能识别。通过条件为原传输中断、新连接失败、从停服前到重传结束的 WAN 抓包中**直达测试端点的客机报文为 0**。同时核对 LAN 侧确实发出了探测报文，并确认 WAN 抓包正常且无丢包。
4. **冷重启竞态**：同时重启宿主机与两台 VM，在网关 `sing-box` 就绪前 Work VM 发起的探测请求必须失败（被 `nftables` 阻断），就绪后自动恢复预期出口。
5. **内层 `Cowork` 验收（如启用）**：执行一个真实带联网的 `Cowork` 演示任务，验证出口符合预期，停掉网关 `sing-box` 后内层任务同样立刻断连不泄密。

---

### 附：macOS / Linux 用户的极简思路提示
> *注：本仓库核心脚本面向 Windows 11；以下仅为概念性思路提示，未提供对应脚本，使用 macOS / Linux 时请根据实际版本查阅官方文档并自行实测：*
- **macOS**：不要混淆入站图形界面“系统防火墙”与出站阻断；按应用/整机 Fail-Closed 通常需配合 `pfctl` 出站规则或原生 Network Extension 工具实测，且需排查系统位置服务、DHCP/热点例外的边界。
- **Linux**：建议直接基于 `network namespace`（`ip netns`）或独立的容器/VM + `nftables` 默认 `drop` 策略隔离目标工作负载，工程上甚至比 Windows 更轻量干净。
