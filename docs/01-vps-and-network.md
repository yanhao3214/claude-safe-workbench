# 01｜VPS 选型、IP 纯净度验证与服务端部署

> **对应阶段**：底层出口基建（🟢 **实机已验证**）  
> **核心目标**：获得一颗**独享、干净、支持目标地区、不与日常主代理冲突**的出口 IP，并使用抗特征识别能力强的 `VLESS + XTLS-Vision + Reality` 协议部署服务端。

---

## 一、为什么不能直接用普通机场 / 公共节点？

普通机场（共享订阅）在日常浏览和抗大流量场景非常实用，但在高敏感度的 SaaS / AI 账号环境中有两个天然短板：

1. **多人共享出口（邻里连坐）**：同一个出口 IP 背后可能同时有几百名陌生用户在使用自动化脚本、并发抓包或违规请求，IP 整体信誉分极易被拉低。
2. **机房广播段易被标灰**：大量廉价节点使用高密度机房 ASN，容易频繁触发 Cloudflare 盾、人机验证或新账号风控审核。

### 四类主流出口方案客观对比

| 方案类型 | 典型原理 | 优点 | 短板与适用判断 |
|---|---|---|---|
| **1. 普通共享机场** | 多人共用机房节点 | 零运维、速度快、成本极低 | **风险最高**：无法控制同 IP 他人行为，极易触发连坐或地区跳变 |
| **2. 独享静态住宅代理 (ISP Proxy)** | 向海外 ISP 租用固定民宅 IP（`IP:Port:User:Pass`） | IP 原生度高、无需自己管 Linux 服务器 | 国内直连通常极慢且易被阻断，往往需要借道中转链；仅适合单账号浏览器/代理 |
| **3. 原生家宽 / 双ISP 属性 VPS** | 独立 Linux VPS，IP 归属真实本地宽带/商业住宅 ASN | **性价比与纯净度最佳平衡**：一人一机一 IP、可配本地 DNS、还能顺带当个人开发服务器 | 通常为国际普通线路（晚高峰带宽和延迟一般，够写代码/聊天，不适合当全机追剧大水管） |
| **4. 优质线路机房 VPS (CN2 GIA / Tier-1 BGP)** | 面向大陆优化的知名机房 VPS | 延迟极低、稳定性极佳、晚高峰不丢包 | IP 明确属于 Hosting/Datacenter 属性，且部分高性价比廉价机房段信誉已被玩坏 |

> [!TIP]
> **选型实战建议**：
> - 如果你**只有极小众/廉价机房 VPS**，务必先在无登录状态检测其在 Cloudflare 及第三方纯净度数据库中的风险分，谨慎用于高价值主力账号（实测不少超低价年付机房段已大面积被盾）。
> - 如果你能买到**目标国家/地区的原生家宽属性 VPS**（或优质住宅 ASN 的小配置 VPS，如 2核 / 512MB~1GB 内存就足够跑 `sing-box`），配合本仓库的**“双通道隔离架构”**——日常网页、视频与大流量继续走你的既有主代理，**只让 Claude 走这颗独享纯净 VPS**——既能把流量省下来，又能把 IP 保护到最干净的状态。
> - **避坑提醒**：选定后切勿把节点分享给朋友或挂进公共中转池；购买平台通常建议不要同时开着与账单地区不一致的代理去下单，避免被 VPS 商家自身的防欺诈系统砍单。

---

## 二、协议选择红线：为什么选 `VLESS + XTLS-Vision + Reality`？

- **禁止裸用无中转 Shadowsocks（SS）**：在许多专线/家宽 VPS 商家的使用条款与实测经验中，直连跑 Shadowsocks 特征极明显，极易触发运营商阻断或服务器 IP 被封。
- **推荐协议**：**`VLESS + XTLS-Vision + Reality`（TCP `8443` 或 `443`）**。
  - **无域名、无自签证书烦恼**：直接借用大型合规站点（如 `www.apple.com` 等支持 TLS 1.3 + H2/X25519 的站点）的真实 TLS 握手证书做伪装；
  - **抗主动探测**：未携带正确 `short_id` 和公钥的探测请求会被透明转发给伪装目标网站，外观上就像一台普通转发服务器；
  - **预留标准 Web 端口**：本文默认把代理监听放在 TCP `8443`，把 `80` 和 `443` 空出来；即使以后你想在这台 VPS 上顺带部署一个极轻量的个人静态展示页，也不会打架（若未来真要建站，建议套 CDN 隐藏源站 IP 且不要开无关高危端口）。

---

## 三、Linux VPS 一键安全初始化与部署

本项目提供了全参数化、已在 Ubuntu / Debian + `sing-box v1.14.5` 实机验证过的自动化部署脚本：[`scripts/linux/setup-singbox-reality.sh`](../scripts/linux/setup-singbox-reality.sh)。

### 脚本会为你自动完成哪些加固？
1. **自动创建 1GB Swap**：防止 512MB 小内存 VPS 在系统更新或高并发连接时 OOM 崩溃；
2. **开启 TCP BBR + `fq` 队列**：显著改善跨洋长连接的吞吐与抗抖动能力；
3. **配置 `/etc/gai.conf` IPv4 优先**：避免 VPS 出站优先走未优化的 IPv6 导致访问异常或地区库误判；
4. **对齐服务端系统时区**：按你指定的 `TIMEZONE`（如 `America/Los_Angeles`）校准本地时间；
5. **自动下载 `sing-box` 并生成高强度凭据**：自动生成随机 `UUID`、`Reality` 公私钥对与 8 字节 `short_id`，并运行 `sing-box check` 校验；
6. **配置 `systemd` 守护与 `ufw` 防火墙**：先探测当前真实 `SSH_PORT` 防止把你自己关在门外，随后默认拒绝所有入站，**仅放行 SSH 端口与代理监听端口（如 `8443/tcp`）**。

### 操作步骤

> [!WARNING]
> 在开启防火墙前，请务必确认你当前登录 VPS 使用的 SSH 端口号（部分服务商默认不是 `22`，而是随机高端口）。

通过 SSH 登录你的 Linux VPS 后执行（按需替换环境变量）：

```bash
# 下载或上传本仓库中的 setup-singbox-reality.sh 后执行
# 示例：指定你的 SSH 端口（若不填脚本会尝试从 sshd 自动探测）、监听端口 8443、目标时区
sudo SSH_PORT=22 \
     LISTEN_PORT=8443 \
     SNI_DOMAIN=www.apple.com \
     TIMEZONE=America/Los_Angeles \
     bash setup-singbox-reality.sh
```

脚本执行完毕后，终端末尾会打印出一组客户端连接信息（`server`、`server_port`、`uuid`、`flow`、`server_name`、`public_key`、`short_id`），请妥善复制到你本地的 `config/sing-box.client.local.json` 中（参考 [`config/sing-box.client.example.json`](../config/sing-box.client.example.json)）。

> [!NOTE]
> **关于 SSH 密钥登录的小提示**：部分 VPS 面板的 `重装/重置密码` 功能会由 `cloud-init` 覆盖 `/etc/ssh/sshd_config` 并关掉公钥或改回密码登录；如果你在面板改过密码，请确认一下 SSH 还能正常连接且密钥是否保留。

---

## 四、IP 纯净度与双域名一致性的无账号验收

在真正登录任何重要账号之前，务必通过**免登录公开检测页**做一轮全链路验收（不会向目标服务发起任何登录请求，零副作用）：

1. **IP 纯净度与住宅属性核查**：
   - 使用固定代理连接你的 VPS 后，打开 `https://ippure.com/`、`https://www.browserscan.net/`、`https://cleanip.io/` 或 `https://ip.net.coffee/`，核对：
     - **IP 类型 / ASN**：是否为预期的住宅/家宽或目标地区干净运营商；
     - **Fraud Score / 风险系数**：越低越好（优质家宽通常在较低风险区间）；
     - **DNS 与 WebRTC**：不能出现本地真实宽带运营商或非目标国家的 DNS 解析器。
2. **Claude 双域名出口核对（浏览器与终端各自检查）**：
   - 在本机通过隔离代理 `127.0.0.1:10890` 分别请求以下两个官方边缘追踪接口（只读 CDN 回显，无需账号）：

```powershell
curl.exe -q -fsS --max-time 10 -x http://127.0.0.1:10890 https://claude.ai/cdn-cgi/trace
curl.exe -q -fsS --max-time 10 -x http://127.0.0.1:10890 https://claude.com/cdn-cgi/trace
```

   - **验收通过标准**：两个域名返回的 `ip=` 必须严格等于你的 VPS 公网 IP，`loc=` 必须等于预期国家代码，且本地时间戳与返回的 `ts=` 误差不超过数秒。

---

**下一步**：底层服务端与出口 IP 已就绪，请继续阅读 [`02-windows-dual-channel.md`](./02-windows-dual-channel.md)，在 Windows 11 本机搭起与既有主代理和平共处的双通道隔离隧道。
