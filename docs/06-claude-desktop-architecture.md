# 06｜Claude Desktop 原生桌面端隔离架构（架构设计蓝图）

> [!IMPORTANT]
> **状态标注：🔵 架构设计蓝图（Architecture Blueprint — 需按验收矩阵做实机验收）**  
> 本章方案已经过严格的多轮架构评审与网络工程推演，但尚未像第 01～05 章那样在本机进行全链路实机穿透；如按本章落地，请务必完整执行文末第 5 节的实机验收项后再登录主力账号。

---

## 一、Claude Desktop vs 网页版 vs CLI：到底值不值得上桌面端？

| 维度 | **网页版 (`claude.ai`)** | **CLI / 隔离版 VS Code** | **Claude Desktop（Windows 原生桌面端）** |
|---|---|---|---|
| **核心形态** | Chat / Cowork + Projects + Artifacts + 云端 Code | 终端原生 Agent / 编辑器侧边栏面板 | Chat / Cowork 与本地 Code 工作台，界面随套餐/版本变化 |
| **Chat 界面差异** | 标准两栏 | 无通用 Chat | 与网页版几乎一致，额外支持**全局快捷键唤起（Quick Entry）**、Chat 内直连**本地 MCP Server**、以及将 Artifact **Install as App** |
| **Coding 能力** | 运行在 Anthropic 云端（拉 GitHub 仓库） | **CLI**：命令行极客全控制；<br>**VS Code**：编辑器内看 Diff | **`Code` 标签页**：三栏图形工作台（多会话列表 / 工具流 / 变更文件卡片与可视 Diff），原生内置 **Git Worktree 隔离并行** |
| **通用文件自动化** | 云端 Cowork；本地文件访问需 Desktop 在线桥接 | 靠 Shell/MCP 自行拼装 | 个人版新 Cowork 任务在云端；Desktop 向会话提供经授权的本地文件/工具桥接 |

截至 **2026-12-11**，官方说明从 **2026-10-06** 起 Pro、Max、Ultra 的新 Cowork 任务在云端运行，已移除个人版的本地执行选项；此前创建的本地任务仍可继续。组织版部署和历史任务另行核对。云端任务关闭电脑仍可运行，但访问该电脑的文件和本地能力需要 Desktop 在线。[官方当前行为](https://support.claude.com/en/articles/15520349-use-claude-cowork-on-web-desktop-and-mobile)

**选型直觉**：
- 如果主要是学习、笔记或文本开发：优先 **独立网页入口 + 加固 CLI + 普通 Markdown 编辑器**；需要扩展联动时再加隔离版 VS Code，见第 04 章；
- 如果你明确需要 Desktop 的 **三栏 `Code` 图形工作台、`Cowork` 或 Chat 本地 MCP**，切勿直接装在同时开着主代理的日常宿主机上，请阅读下面原因并采用**方案 A（Hyper-V 专属虚拟机）**。

---

## 二、为什么不能在日常双通道宿主机上直接裸装 Claude Desktop？

Desktop 的版本、安装渠道与启用功能会改变进程和网络拓扑。应检查以下边界，而不是沿用一个旧版本的进程清单：

1. **MSIX 容器 + Electron 强吃系统代理**：Electron 默认读取 Windows 注册表系统代理与主路由表（即主代理 TUN），极难像 AdsPower 那样仅靠快捷方式参数锁住所有后台子进程、更新器与系统通知唤醒。
2. **历史本地 Cowork 或组织版虚拟化后端**：若当前安装仍运行本地 VM/NAT，它的流量不因给父应用设置 `HTTP_PROXY` 就自动受控。先实查服务、网卡与流量；个人版云端新任务不应继续套用“必定启动本地 Cowork VM”的旧结论。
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
        ExtSW["External Switch\n独立 USB 有线网卡，仅网关 WAN"]
        IntSW["Private Switch\n无宿主机网卡、无 ICS/NAT"]
        ACL["网关 WAN 虚拟网卡 Extended ACL\n仅 VPS TCP / 必要 DHCP"]
    end

    subgraph GW["轻量 Linux 透明网关 VM (双网卡, 512MB RAM)"]
        EthWAN["WAN NIC (接 External)"]
        EthLAN["LAN NIC (接 Private, 10.77.0.1/24)"]
        Nft["nftables 持久转发丢弃规则\n(禁止 LAN 直接转出 WAN!)"]
        SBGW["sing-box TUN (仅单出站 VPS:8443)"]
    end

    subgraph WorkVM["专属 Win11 工作站 VM (8-12GB RAM)"]
        WorkNIC["唯一网卡 (接 Private, 10.77.0.10\n唯一默认网关 & DNS 指向 10.77.0.1)"]
        Desktop["Claude Desktop (Chat + Code + MCP)"]
        LocalRepo["本地 NTFS VHDX 代码盘 (Git 同步)"]
    end

    Daily --> MainVPN --> DailyNet["日常多地区出口 / 国内直连"]
    Desktop --> WorkNIC --> IntSW --> EthLAN
    EthLAN --> Nft
    Nft -->|"仅允许进入 tun0"| SBGW -->|"VLESS-Reality"| EthWAN --> ACL --> ExtSW --> VPS["专用 VPS"]
    Nft -.->|"sing-box 停止/断线时\nLAN->WAN 持久 DROP"| Dropped["100% 物理断网"]
```

### 方案 A 的关键工程约束

1. **Work VM 仅一张 `Private` 网卡。** 只连接工作 VM 与 Linux 网关 LAN，严禁工作 VM 接 `Default Switch`、`External` 或额外 NAT 网卡。`Internal` 会额外接通宿主机，不能与 `Private` 等同。唯一默认网关与 DNS 指向网关 LAN（例 `10.77.0.1`），禁止 ICS/WinNAT。见 [Microsoft：交换机类型](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/plan/plan-hyper-v-networking-in-windows-server)。
2. **独立 USB 有线网卡专供网关 WAN。** 不在唯一日常物理网卡上直接建立 External Switch。该操作可能中断网络、重绑定过滤驱动并影响已有 TUN；恢复时间不保证，不能远程盲做。推荐专用网卡上的交换机不共享给管理 OS（`AllowManagementOS: false`），先留好本地恢复通道。[Microsoft：创建交换机会中断连接](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/quick-start/connect-to-network)
3. **持久 `nftables` 与隧道服务分离。** [`网关模板`](../config/nftables-gateway.example.conf) 只管理 `failclosed_gateway` 和 `nat_gateway` 两张专用表，不清空整机规则；安装前先 `nft -c -f` 检查，再以单批次加载。防火墙就绪后才接通工作 VM，关停隧道不卸载防火墙。
4. **外层 Hyper-V Extended ACL 作为第二道门禁。** 在宿主机上给网关 **WAN 虚拟网卡**配置：高权重允许目标 VPS 的指定 TCP 端口与必要 DHCP，低权重拒绝其余 IPv4/IPv6。回包须与允许连接对应，不能广泛放开 LAN/宿主机网段；避免无条件放行 established 的规则绕过出口约束。静态 WAN 地址可省去 DHCP例外。按实际网卡名、双栈与 DHCP 流程配置后，用 `Get-VMNetworkAdapterExtendedAcl` 核验并做出站/回包测试。该蓝图不自动安装 ACL，能力取决于主机版本；不支持或未验收时不能宣称已有双层隔离。[Microsoft：Extended ACL 参数与权重](https://learn.microsoft.com/en-us/powershell/module/hyper-v/add-vmnetworkadapterextendedacl?view=windowsserver2025-ps)
5. **VM 内闭环 OAuth。** Desktop、授权浏览器和回调均在工作 VM 内完成；不要在宿主机浏览器打开授权链接，也不把宿主机浏览器 Profile、凭证金库或令牌复制进 VM。按实际需要选择系统语言与时区；这些设置不代替网络验收。
6. **文件桥接只开放独立数据卷。** 用 VMConnect 增强会话经 VMBus 重定向时，只勾选专门的资料卷，不映射宿主机系统盘、用户目录、金库、全部驱动器或以后新增的驱动器；关闭不需要的剪贴板、设备与打印机共享。映射盘不是沙箱，客机能访问的内容都可能进入任务上下文。[Microsoft：VMConnect 本地资源重定向](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/use-local-resources-virtual-machine-connection)

活动 Git 仓库和构建放在工作 VM 自己的 NTFS VHDX 上，通过审阅过的补丁、分支或独立数据卷交换文件。不要把同一 VHDX 同时以可写方式挂到两台系统；不要为了共享目录把 `Private` 改回 `Internal` 或给工作 VM 开宿主机 SMB 通路。多 Agent 协作以文件为总线，凭证和进程不跨边界。

### 网关规则顺序：停隧道时也不能放走旧连接

`forward` 先丢 IPv6，拒绝内网 `udp dport 443`（让 HTTP/3 尽快回退 TCP），再丢 `LAN -> WAN`；只有 LAN/TUN 两方向可以通过。允许路径的 SYN 与 SYN+ACK 都按路由 MTU 钳制 TCP MSS，减少封装造成的大包黑洞。[nftables：MSS clamping](https://wiki.nftables.org/wiki-nftables/index.php/Mangling_packet_headers)

`output` 顺序固定为：IPv6 drop → 回环/LAN/DHCP → `WAN + VPS_IP + VPS_PORT` → **立刻 `oifname $WAN_IF counter drop`** → TUN → 非 WAN established/related。不能把 established 放在 WAN drop 前：隧道退出后已有连接可能改走 WAN，而连接跟踪状态仍是 established。`input` 的 DHCP 请求按 LAN 接口和 `68 -> 67` 匹配，允许 DHCPDISCOVER 的源地址为 `0.0.0.0`；普通 DNS/SSH 才限制 LAN 子网。

模板固定使用 VPS IP，不额外放开 WAN DNS。专用表必须由本项目独占，和已有容器/系统防火墙合用时先检查链优先级及所有 base chain。MSS/QUIC 修改只处理传输行为，不是泄露验收结果。

### Cowork：按当前执行位置验收，不默认开嵌套虚拟化

个人版新 Cowork 任务已经在云端，不需为了这个功能默认向工作 VM 暴露虚拟化扩展，也不应盲目停用未知版本的 Desktop 服务。若确需继续旧本地任务或使用组织版本地执行，先按该版本要求评估嵌套虚拟化，再验收内层网络。

云端任务在断网关后继续计算是正常现象，不能据此判为漏网。测试应区分：云端计算可以继续；Desktop 的本地文件、浏览器和 MCP 桥接应失联；网关 WAN 不应出现绕过隧道的客机流量。

### 严禁回滚已登录 VM 的快照

只把**登录前、无凭证**的 VM 作为可回滚模板。登录后禁止回滚旧检查点，也禁止从带凭证的快照克隆并行实例。OAuth Refresh Token 可能已在服务器端轮换，回滚会恢复旧令牌；再次使用可能被认作 replay 并导致授权链撤销。RFC 9700 说明了轮换与重放检测机制，但未证明 Claude 的每个版本、每次回滚都会触发相同处置。[OAuth 安全最佳实践 §4.14](https://datatracker.ietf.org/doc/html/rfc9700#section-4.14)

日常可关机或保存当前 VM 状态，再继续同一条状态时间线；保存状态不等于回滚历史检查点。备份以无凭证系统模板和项目数据为主。确需灾难恢复时按官方流程重新授权，避免恢复后反复重试旧令牌。

---

## 四、备选方案 B（放弃主代理，整机单出口全局 TUN）的真实取舍

如果你认为“可以彻底放弃日常主代理，也不再在宿主机并行使用其他地区 AI 工具”，把整台物理 Windows 电脑直接跑成**24 小时唯一出口的 `sing-box` 全局 TUN**：

| 维度 | 方案 A（Hyper-V 专属 VM） | 方案 B（整机唯一全局 TUN） |
|---|---|---|
| **日常国内网站 / 办公软件** | 🟢 宿主机照旧走直连/分流，零卡顿 | 🔴 所有国内网盘、网银、视频全绕远端 VPS，易触发国内异地风控或吃光 VPS 流量 |
| **多地区 AI 工具并行** | 🟢 宿主机其他工具 + VM Claude 无缝双开 | 🔴 无法同时保留其他地区的日常节点 |
| **IP 纯净度维持** | 🟢 仅纯净工作流量进 VPS | 🔴 宿主机各类国产软件后台更新、上报全灌入专属 IP |
| **临时切网防呆风险** | 宿主机日常网络与专用网关分开维护 | 关闭全局 TUN 时，后台 Desktop、更新器或本地工具可能仍在联网，必须有独立于 TUN 的阻断规则 |

结论：**只要硬件允许，优先方案 A；只有确定这台电脑专机专用、24 小时绝不切回直连且清理掉宿主机全部冲突工具时，才考虑方案 B。**

---

## 五、方案 A 实机上线验收矩阵（必须全部实测通过）

在登录真实账号之前，先在 Work VM 内用免登录测试页和自有测试端点完成前四项；需要账号的桥接功能用专门测试账号验证。记录 `Config-Only` / `Simulated` / `Verified` / `Untested`，不能把静态顺序检查当作抓包结果。

1. **基线连通性**：Work VM 内 `claude.ai/cdn-cgi/trace` 与 `claude.com/cdn-cgi/trace` 均返回预期 VPS IP，无 IPv6 泄露，DNS 解析器符合预期（无宿主机本地宽带 DNS）。
2. **宿主机主代理扰动**：宿主机主代理切换国家节点、开关 TUN、或退出主代理，Work VM 内连续请求出口 IP 纹丝不动。
3. **传输中停服，验证新旧连接**。在网关 WAN 网卡开始抓包。从 Work VM 向自有测试端点发起持续的大文件传输，确认已有数据往返，再在网关 VM 执行 `systemctl stop sing-box`。保持抓包，让原连接继续发送或重传，并从 Work VM 再发起新连接。测试端点应与隧道 VPS 使用不同的 IP，以便在 WAN 抓包中按测试端点的地址识别直连流量，即使地址经过 NAT 也能识别。通过条件为原传输中断、新连接失败、从停服前到重传结束的 WAN 抓包中**直达测试端点的客机报文为 0**。同时核对 LAN 侧确实发出了探测报文，并确认 WAN 抓包正常且无丢包。
4. **冷重启竞态**：同时重启宿主机与两台 VM，在网关 `sing-box` 就绪前 Work VM 发起的探测请求必须失败（被 `nftables` 阻断），就绪后自动恢复预期出口。
5. **Cowork 执行位置与桥接**：个人版云端任务的外部请求来自云端，不应要求其来源等于网关 VPS。使用非敏感测试文件验证本地桥接，停网关后桥接访问必须失败，云端独立计算可继续。若是历史/组织版本地任务，则单独验证其实际网络出口和停隧道行为。
6. **拓扑与外层 ACL**：核对工作 VM 仅接 `Private`、专用数据卷范围、WAN ACL 与双栈默认拒绝。在无账号隔离测试环境中验证错误路由/内层规则失效时外层 ACL 仍挡住非 VPS 出站；生产环境不以停防火墙作日常自测。
7. **DHCP / 大包 / QUIC 回退**：从无租约状态验证 DHCPDISCOVER，分别验证 WAN 续租与 LAN 分配；双向大文件传输正常，UDP 443 得到显式拒绝且 HTTP 客户端能回退 TCP。与第 3 项的持续传输停隧道测试一起保留抓包摘要，公开前脱敏。

---

### macOS 与 Linux

- **macOS**：v1.1 提供用户级隧道、CLI 与 VS Code 启动器和出站阻断参考方案。原生 Desktop 的虚拟机与网关方案仍待实机验收。见[第 08 章 macOS 双通道与隔离（🟡 Community Beta）](./08-macos-dual-channel-and-isolation.md)。
- **Linux**：建议直接基于 `network namespace`（`ip netns`）或独立的容器/VM + `nftables` 默认 `drop` 策略隔离目标工作负载，工程上甚至比 Windows 更轻量干净。
