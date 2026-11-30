# 02｜Windows 双通道物理隔离、Watchdog 守护与本机清理

> **对应阶段**：Windows 本地隧道基建（🟢 **实机已验证**）  
> **核心目标**：在不破坏日常主代理客户端（如系统级 TUN VPN）的前提下，在本地建立一条**单出口、零 `direct` 回退、崩溃 3 秒自愈**的专属隔离隧道（`127.0.0.1:10890`）。

---

## 一、排坑揭秘：为什么独立 `sing-box` 必须绕开主 TUN 网卡？

如果你电脑上平时已经开着一个日常主代理客户端（通常开启了虚拟网卡 TUN 模式，且路由表里 `0.0.0.0/0` 的默认跃点数 `RouteMetric` 为 `0`），当你直接在本地运行第二个 `sing-box.exe` 去连自己的 VPS 时，会发生一个极经典的**套娃劫持故障**：

1. 本地 `sing-box.exe` 向你的 `VPS_IP:8443` 发起 TCP/TLS Reality 握手；
2. 主代理的 TUN 虚拟网卡比物理网卡优先级更高，直接把这股外层流量截胡；
3. 主代理自带的域名/协议嗅探器看到包里装着伪装 SNI（如 `www.apple.com`），便试图将其按“苹果网站分流规则”重新路由到日常节点或拦截，导致 **5 秒内连接超时 / `EOF` 彻底断连**！

### 本项目的双保险绕开机制

查看 [`config/sing-box.client.example.json`](../config/sing-box.client.example.json)，我们同时用了两层锁来确保外层连接**永远直接走物理网卡出去**，绝对不碰主代理的 TUN：

1. **`"route": { "auto_detect_interface": true }`**：让 `sing-box` 自动探测真正的物理默认出口网卡；
2. **`"bind_interface": "你的物理网卡名称"`**（台式机有线网强烈推荐）：例如在 Windows 中文系统常见为 `"以太网"`，英文系统为 `"Ethernet"`。显式绑定物理网卡后，即便系统休眠唤醒、主 TUN 路由短暂抖动，外层隧道流量在系统层也绝不会误入主 TUN。

> [!NOTE]
> 查看本机当前正在使用的物理网卡名称，只需在 PowerShell 运行：
> ```powershell
> Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } | Select-Object Name, InterfaceDescription, LinkSpeed
> ```
> 如果你是经常在有线网与 Wi-Fi 之间切换的笔记本电脑，建议删掉 `"bind_interface"` 一行，只保留 `"auto_detect_interface": true`。

---

## 二、为什么这个客户端配置天生就是 Fail-Closed？

打开 [`config/sing-box.client.example.json`](../config/sing-box.client.example.json) 可以看到它的结构极其克制：

- **`inbounds`**：仅在回环地址 `127.0.0.1:10890` 监听 `mixed`（同时支持 HTTP 与 SOCKS5，且远程解析 DNS）；
- **`outbounds`**：**有且仅有 1 个 `vless` 出站**——没有任何 `direct` 出站、没有任何备用节点、没有任何 `urltest` 自动切换组、没有任何分流规则。

这意味着，**任何已经交给 `127.0.0.1:10890` 的流量，在 `sing-box` 内部只有两条路**：要么经你的独享纯净 VPS 出去，要么在 VPS 失联/故障时直接报错断开——结构上不存在“悄悄回退成直连”的逻辑路径。

---

## 三、部署本地隧道与真·崩溃自愈守护（Watchdog）

### 1. 为什么不能只写 `shell.Run(..., 0, False)`？
很多网上的 Windows 后台启动 VBS 脚本只有两行：`WshShell.Run "...sing-box.exe...", 0, False`。看似开机能启动，但隐藏着一个**假守护 Bug**：`False` 表示异步启动后 `wscript.exe` 立刻以退出码 `0` 结束，Windows 任务计划程序会认为任务已经“成功运行完毕”，**当 `sing-box.exe` 以后在后台意外崩溃时，任务计划程序根本不会触发重试！**

### 2. 本仓库的真守护方案：[`scripts/windows/start-tunnel-silent.vbs`](../scripts/windows/start-tunnel-silent.vbs)
- **单实例防重入**：通过 WMI 检查是否已有同名守护脚本在运行，防止重复拉起；
- **无损接管**：如果检测到对应路径的 `sing-box.exe` 已经在运行，进入 5 秒轮询监控而不打断现有长连接；
- **阻塞监护 + 退避重启**：若未运行则以 `shell.Run cmd, 0, True` 阻塞监护拉起；一旦 `sing-box.exe` 意外退出，**3 秒内自动静默重启**（15 秒内连续异常退出 ≥ 5 次自动退避为 15 秒防死循环），并将全部动作记录到 `watchdog.log`；
- **维护时暂停自动重启**：在隧道目录创建空文件 `stop-tunnel.flag`。如需停止正在运行的隧道，先核对本实例的 `sing-box.exe` 路径和 PID，再停止该进程。守护程序检测到标记后退出；恢复时删除标记并重新启动计划任务。

### 3. 注册开机静默自启计划任务

1. 下载对应版本的 Windows `sing-box.exe`（建议与服务端同版本如 `v1.14.5`）放到本仓库 `bin\sing-box.exe`；
2. 将 [`config/env.example.json`](../config/env.example.json) 复制为 `config/env.local.json`，将 [`config/sing-box.client.example.json`](../config/sing-box.client.example.json) 复制为 `config/sing-box.client.local.json` 并填好你的 VPS 凭据；
3. 先校验一次配置文件语法：
   ```powershell
   .\bin\sing-box.exe check -c .\config\sing-box.client.local.json
   ```
4. 运行注册脚本（当前用户登录触发，无需管理员权限）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows\register-tunnel-task.ps1
   ```

---

## 四、Windows 宿主机环境防污染清理清单

在开始配置前端浏览器与 CLI 之前，建议按下面 4 步给宿主机做一个干净的基础整理：

1. **校准系统时钟并锁定非敏感基准时区**：
   - 如果此前系统开着“自动设置时区”，后台位置服务可能会把时区在重启后拉回本地或产生跳变；建议在 Windows `设置 → 时间和语言 → 日期和时间` 中同步准确时间，关闭「自动设置时区」，并选一个与你使用习惯匹配的固定基准时区（确保 UTC 时间误差在 1 秒以内）。
2. **关闭 Windows 系统定位权限**：
   - 在 Windows `设置 → 隐私和安全性 → 位置` 中关闭位置服务，防止桌面应用或浏览器直接读取基于周围 Wi-Fi BSSID / 系统位置接口的地理定位。
3. **清理历史独立客户端与默认配置目录**：
   - 如果过去在宿主机裸装过独立版桌面客户端或使用过旧版第三方 API 网关（如残留的 `ANTHROPIC_BASE_URL`、旧 `.credentials.json` 或 `.claude.json`），先备份有用聊天记录，然后卸载宿主上的独立桌面端及其后台 VM 服务，确保默认 `%USERPROFILE%\.claude` 与 `%USERPROFILE%\.claude.json` 干净无残留。
4. **不要往系统级环境变量写入全局代理**：
   - 保持 Windows 用户/系统环境变量里的 `HTTP_PROXY` / `HTTPS_PROXY` 为空，避免把本机的普通开发工具（`git`、`npm`、`pip` 等）全都误灌进隧道里，只通过后续的**隔离启动器**按需精准注入。

---

**下一步**：隧道已经默默在后台护航了，请继续阅读 [`03-web-adspower-guide.md`](./03-web-adspower-guide.md) 配置零假噪音的网页端隔离环境。
