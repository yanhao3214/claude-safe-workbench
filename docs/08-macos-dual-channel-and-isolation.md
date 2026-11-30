# 08｜macOS 双通道、进程隔离与断线验收

> [!IMPORTANT]
> 🟡 Community Beta（已完成静态语法与逻辑审查，尚未在 macOS 实机端到端验收；欢迎 macOS 开发者实测并提 PR）

日常应用继续使用原有网络。受保护的客户端连接工作台的回环代理，独立的 `sing-box` 进程连接专用服务端。代理配置决定正常请求的路径，出站防火墙或隔离网关决定应用丢失代理配置时还能连到哪里。

| 环节 | Windows 工作台 | macOS 工作台 |
|---|---|---|
| 专用隧道 | 回环 mixed 入站，独立出站 | 同一客户端模板，依实际网络接口配置 |
| 登录后守护 | 计划任务与 VBS 守护 | 当前用户 GUI 会话的 LaunchAgent |
| CLI 与编辑器 | PowerShell 包装器、独立配置目录 | Bash 启动器、zsh 入口、独立配置及扩展目录 |
| 出站保护 | 按可执行文件配置 Windows 防火墙 | macOS 系统设置中的 Application Firewall 只管**入站连接**，无法提供出站断线保护。日常桌面优先评估方案 A，需要约束整个用户或客体时看 B、C。[Apple 防火墙说明](https://support.apple.com/en-ae/guide/security/seca0e83763f/web) |

## 1. 配置隧道与物理接口

从仓库根目录操作。准备 Bash、Python 3 和 curl。从上游 Releases 下载与服务端兼容的 `sing-box`，Apple Silicon 选择 `darwin-arm64`，Intel 选择 `darwin-amd64`。解包后将可执行文件放入 `bin/sing-box`，确认 `test -x bin/sing-box` 成功。首次配置可运行以下命令，`cp -n` 会保留已有本地文件。[sing-box 官方 Releases](https://github.com/SagerNet/sing-box/releases)

```bash
(
  umask 077
  cp -n config/env.example.json config/env.local.json &&
    cp -n config/sing-box.client.example.json config/sing-box.client.local.json
)
```

在 `env.local.json` 填写顶层 `expectedExitIp`、`targetTimezone`、`localProxyHost`（本版限定 `127.0.0.1`）及 `localProxyPort`（默认 `10890`）。macOS 在 `macos` 对象内读取 `singBoxExePath`、`singBoxConfigPath`、`claudeVaultDir`、`vscodeDataDir`、`vscodeExePath`、`launchAgentLabel`。默认二进制和客户端配置位于仓库的 `bin/sing-box`、`config/sing-box.client.local.json`。自定义二进制可填写绝对路径。仅方案 B 还需要设置 `macos.pfUser`。[共享配置模板](../config/env.example.json)

在客户端本地配置中填写自己的服务端 IP、端口和认证参数。保留一个监听 `127.0.0.1` 的 `mixed` 入站和唯一的专用隧道出站，`listen_port` 应与工作台一致，保持无 `direct` 出站。模板的 `route` 中包含 `"auto_detect_interface": true`；若物理接口确认为 `en0`，则在出站对象中填 `"bind_interface": "en0"`。先查询，再在日常代理启用、停用和换网后各验一次。

```bash
networksetup -listallhardwareports
route -n get '<服务端 IPv4>'
./bin/sing-box check -c config/sing-box.client.local.json
```

第一条命令把 Wi-Fi、以太网等硬件端口映射到 `enX`；`en0` 在不同 Mac 上可能指向不同设备。第二条显示系统路由选择，不能单独证明某个已绑定套接字的实际路径。用新请求建立隧道时，在选定的 `enX` 与活动的 `utunX` 上分别观察发往自有服务端 IP 和端口的包头，结合出口日志核对。若移除绑定而使用 `auto_detect_interface`，主 VPN 的 `utun` 可能成为系统默认接口；每次网络拓扑改变都需重测。单出站只约束已交给该隧道的流量。[sing-box 拨号字段](https://sing-box.sagernet.org/configuration/shared/dial/) · [路由选项](https://sing-box.sagernet.org/configuration/route/)

## 2. 安装当前用户的 LaunchAgent

在目标用户登录的 macOS 图形会话中执行。渲染器从本地配置取 Label，将仓库中 `tunnel-lib.sh` 的绝对路径写入 plist，并把本次 Python 3 解释器所在目录加入任务的 `PATH`。将仓库放在登录后可读的固定位置，用长期保留的解释器渲染，避免选用临时虚拟环境。仓库或解释器移动后重新渲染。[LaunchAgent 模板](../config/com.claude-safe-workbench.sing-box.plist.example) · [隧道入口](../scripts/macos/tunnel-lib.sh)

```bash
(
  set -e
  draft=$(mktemp)
  trap 'rm -f "$draft"' EXIT
  python3 scripts/macos/render-template.py launchagent > "$draft"
  plutil -lint "$draft"
  label=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$draft")
  agent_dir="$HOME/Library/LaunchAgents"
  plist="$agent_dir/$label.plist"
  mkdir -p "$agent_dir"
  if [ -e "$plist" ]; then
    echo "同名 LaunchAgent 已存在，请先核对其归属和路径。"
    exit 1
  fi
  install -m 600 "$draft" "$plist"
  launchctl bootstrap "gui/$(id -u)" "$plist"
  launchctl print "gui/$(id -u)/$label"
)
```

默认 Label 为 `com.claude-safe-workbench.sing-box`。模板使用 `KeepAlive`，`ThrottleInterval=3` 是重启节流参数。进程退出后的重新调度、重连和上游恢复都需要时间。这个服务在用户登录后运行，登出后结束；测断线时可用 `launchctl bootout "gui/$(id -u)/<实际 Label>"` 卸载本次任务，随后用上述 `bootstrap` 命令和已安装的 plist 恢复。要取消下次登录自启，先卸载，再移走这一份 plist。[Apple LaunchAgent 生命周期](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html) · [launchd.plist 参数](https://github.com/apple-oss-distributions/launchd/blob/main/man/launchd.plist.5)

## 3. Web、CLI 与 VS Code

**AdsPower 网页端。** 在 macOS 桌面版新建独立的本机浏览器配置，OS 选择与实际设备一致的 macOS，关闭额外噪音与随机化以便复测，并禁用 WebRTC。选择自定义 SOCKS5 或 HTTP 代理，主机填 `127.0.0.1`，端口与 mixed 入站相同，模板无需代理用户名或密码。从 AdsPower 管理器打开该配置；桌面 PWA 可能由普通浏览器启动。访问自有出口回显页，核对服务端看到的来源。关闭隧道后，重新打开一个带唯一请求路径的页面，检查服务端是否收到请求。浏览器助手、扩展、DNS 和 WebRTC 的实际行为需要单独验证。[AdsPower 配置文件](https://help.adspower.com/docs/creating_browser_profiles) · [支持的代理类型](https://help.adspower.com/docs/proxy_types)

**CLI 与编辑器。** 从根目录运行。CLI 参数会转交给真实的 `claude`。VS Code 使用独立的用户数据和扩展目录；在新窗口中安装需要的扩展。首次使用前确认 `claude` 和 `code` 可执行，或为后者设置 `macos.vscodeExePath`。

```bash
bash scripts/macos/start-claude-cli.sh --version
bash scripts/macos/start-vscode-claude.sh .
bash scripts/macos/check-env.sh
```

包装器在独立进程内设置 `HTTP_PROXY`、`HTTPS_PROXY`、`ALL_PROXY`、`TZ`、`CLAUDE_CONFIG_DIR` 等变量。CLI 的作用域等价于预检成功后执行 `(export CLAUDE_CONFIG_DIR="$vault_dir"; exec "$claude_exe" "$@")`。脚本通过 `type -P claude` 定位真实程序，避免递归调用同名 shell 函数，并保留参数边界和父终端环境。默认 vault 在 `~/.claude-isolated`。VS Code 启动器传入 `--user-data-dir "$vscode_data_dir"`、`--extensions-dir "$vscode_data_dir/extensions"`、`--proxy-server="$proxy_url"`，默认用户数据目录在 `~/.vscode-claude-isolated`。

将以下两行按所用 shell 放入目标用户的 `~/.zshrc` 或 `~/.bashrc`，改为实际路径后新开终端。若用 Bash 登录 shell，确认其个人登录配置会读取 `~/.bashrc`。该入口调用仓库启动器并保留出口预检。Dock 启动及能自行联网的工具子进程另行验收。[shell 入口](../scripts/macos/zshrc-snippet.sh) · [VS Code 命令行选项](https://code.visualstudio.com/docs/configure/command-line)

```zsh
CLAUDE_WORKBENCH_ROOT='/替换为实际绝对路径/claude-safe-workbench'
source "$CLAUDE_WORKBENCH_ROOT/scripts/macos/zshrc-snippet.sh"
```

手工验证时，给下面的 `probe_url` 填入**自己控制且无需登录**的 HTTPS 端点，端口改为本地配置值。`-q` 紧跟 `curl`，跳过个人 curl 配置。`--noproxy ''` 清空例外名单，防止继承的 `NO_PROXY=*` 绕过显式代理。服务端应看到预期出口。这个命令验证的是 curl，经 Web、CLI 或扩展的保障要用相应进程重测。[curl 参数说明](https://curl.se/docs/manpage.html#--noproxy)

```bash
probe_url='https://<自有测试域名>/probe/<本次唯一标记>'
curl -q --noproxy '' --proxy 'http://127.0.0.1:10890' --max-time 10 "$probe_url"
```

环境体检检查 LaunchAgent、运行进程、唯一回环 mixed 入站与匹配端口、唯一非 `direct` 出站、实际代理出口、专属 vault，以及默认 `~/.claude`、`~/.claude.json` 有无残留。CLI 与 VS Code 启动器同样会通过指定代理请求 `https://api64.ipify.org`；该第三方能看到代理出口 IP。脚本将回显与 `expectedExitIp` 精确比较，结果只报通过或失败，回显服务不可用时启动器会退出。体检全绿只覆盖这些项目。若测试网络只允许自有端点，单独记录这一依赖，用下文的自有端点实测过滤规则。[环境体检脚本](../scripts/macos/check-env.sh)

## 4. 选择出站保护范围

### A. LuLu 或 Little Snitch，按应用保护日常桌面

普通桌面用户优先选这条路径。LuLu 免费且开源，Little Snitch 提供商业版本。选用前确认当前系统与产品版本支持按应用、目标地址和端口分别放行及阻断，并用下表验证实际效果。

按厂商安装流程授权系统扩展和网络过滤器，确认过滤已启用，再启动受保护程序。为每个实际建连进程预置“允许出站 TCP 到 `127.0.0.1:<代理端口>`”以及“拒绝其他出站”的规则。另给隧道进程放行自有服务端。检查 AdsPower 浏览器内核、VS Code Helper、扩展宿主、Claude CLI，以及工作流启动的 Git、SSH、MCP 等。用连接记录确认进程身份；若共享同一个可执行文件，该规则也可能影响日常工作区。

- **LuLu** 支持按应用、远端地址及端口建规则。检查已安装软件自动放行、允许本机流量、DNS 例外、全局允许列表、被动模式和进程树规则。宽泛的预授权可能先于预期拒绝策略生效。官方也说明部分流量不会经过 Network Extension。用第二个由自己控制的回环端口做负向测试，确认当前版本能区分两个端口，再将这项能力记为已验证。[LuLu 使用说明](https://objective-see.org/products/lulu.html) · [版本与 localhost 设置说明](https://github.com/objective-see/LuLu/releases)
- **Little Snitch** 的规则可指定进程、地址、方向、端口和协议。规则优先级高者优先，同级按远端条件、端口范围等进一步比较；检查已有高优先级放行规则。用 Network Monitor 核对允许、拒绝两次连接和实际命中的规则。[规则匹配顺序](https://help.obdev.at/littlesnitch7/concepts-rules)

首次询问是对未知连接的交互处理；过滤器尚未加载、静默模式允许未知连接或程序升级后身份改变，都可能产生未覆盖时段。先用无凭据测试账户验收冷启动、后台助手和其他回环端口。如果过滤器看不到目标流量，或无法证实规则命中，转到 B 或 C。

### B. 独立标准用户与 PF anchor

用一个专用的**非管理员**账户运行受保护客户端，另一个账户运行隧道。专用账户需要自己的 vault、启动配置和工作区，隧道服务账户保管隧道凭据。LaunchAgent 属于创建它的 GUI 会话；跨账户验收时，在服务账户检查任务，在受限账户测试连接。PF 模板按套接字所属用户匹配：仅允许该用户向 `127.0.0.1:<代理端口>` 发起 TCP 连接，阻止其余出站 TCP/UDP，包括 IPv6。由其他 UID 的系统服务代发的 DNS、ICMP 和转发流量不在这一范围内。[PF 参考模板](../config/pf-macos-anchor.example.conf) · [Apple 关于使用 PF 的说明](https://developer.apple.com/documentation/technotes/tn3165-packet-filter-is-not-api)

1. 在本地配置填入 `macos.pfUser`，用 `id '<专用用户名>'` 核对 UID。退出目标用户的联网程序，避免既有连接状态影响验收。
2. 管理员检查 `sudo pfctl -s info` 和 `sudo pfctl -sr`。PF 必须已启用，生效的父规则集须在适当位置调用 `anchor "com.claude-safe-workbench"`，并有机会评估回环流量。检查跳过 `lo0`、提前匹配的 `quick` 及其他规则的影响。若条件不满足，由负责主机网络策略的人通过原有变更流程接入父规则；下方命令只操作指定子 anchor，无法使缺失的父规则生效。
3. 在测试机由管理员手动渲染、校验、查看并载入。若该名称已有其他规则，先核对归属，选择保留并停止。载入会替换该子 anchor 内的规则。不要加载整份 `/etc/pf.conf` 来尝试修复子 anchor，也不要改动 `com.apple/*`。

```bash
rules=$(mktemp)
python3 scripts/macos/render-template.py pf-anchor > "$rules" &&
  test -s "$rules" &&
  sudo pfctl -a com.claude-safe-workbench -nf "$rules" &&
  cat "$rules" &&
  sudo pfctl -a com.claude-safe-workbench -sr
```

校验成功并确认该 anchor 专属于本次测试后，在同一终端执行。

```bash
test -s "$rules" &&
  sudo pfctl -a com.claude-safe-workbench -nf "$rules" &&
  sudo pfctl -a com.claude-safe-workbench -f "$rules" &&
  sudo pfctl -a com.claude-safe-workbench -vvsr
rm -f "$rules"
```

记录受控请求前后的规则计数差。模板示例为手动加载，系统重启或其他网络服务重配 PF 后应重新核对。撤销本次专用 anchor 用 `sudo pfctl -a com.claude-safe-workbench -F all`，保留完整 `-a` 参数，再用 `sudo pfctl -a com.claude-safe-workbench -sr` 确认。退出测试客户端，使其下一次连接重新匹配规则；避免操作整机状态表或停用 PF。

### C. 虚拟机与独立网关

需要隔离 Claude Desktop、CLI 工具链的全部子进程或其他系统服务时，可以让工作虚拟机只接一张隔离内网卡，将默认网关和 DNS 指向双网卡网关虚拟机。网关仅允许经隧道转发，阻止工作网直出外网。检查 IPv6、宿主机共享网络和备用网卡；验证停掉网关后工作机的全新连接确实失败。使用 Desktop 的 Cowork 等内部沙箱时也要从沙箱内复测。[第 06 章桌面端架构与网关验收](./06-claude-desktop-architecture.md)

| 工具 | 适用范围与配置要点 |
|---|---|
| UTM | 可运行 Linux、Windows 等客体，支持条件下也可在 Apple Silicon 上虚拟化 macOS。按所用后端配置共享隔离网络，确认工作机与网关内侧互通；默认共享 NAT 或桥接均可能提供额外出口。[UTM 网络模式](https://docs.getutm.app/settings-qemu/devices/network/network/) · [macOS 客体支持](https://docs.getutm.app/guest-support/macos/) |
| Parallels Desktop | 可运行受支持的桌面客体。选择 Host-Only 或受控自定义网络，并核对产品版本、机型和授权。macOS 客体在 Apple Silicon 上对 Host-Only 的支持有主机及软件版本要求。[Parallels 网络模式与限制](https://kb.parallels.com/en/4948) |
| OrbStack | 提供 Linux 机器及容器，适合 Linux CLI 工作负载。macOS、Windows 图形桌面客体应选择支持它们的虚拟化产品。默认与宿主机联网的 Linux 机器仍要单独验证出口和网关失联行为。[OrbStack Linux machines](https://docs.orbstack.dev/machines) |

## 5. 六项实机验收

在测试账户或测试虚拟机中执行。目标使用自有、非回环的测试服务，可分别提供 IPv4 与 IPv6。先证明同一程序能抵达目标，再施加待测条件。CLI 从空白进程环境、空白用户配置和临时工作目录启动，把 `ANTHROPIC_BASE_URL` 指向自有端点，只用无效占位凭据；浏览器使用未登录的全新配置。服务端只记录时间、请求标记和来源地址。分别记录实际应用、进程、版本、接口、规则命中或抓包结果；不要向公开报告粘贴真实 IP、凭据、请求头或完整的 `launchctl print` 输出。

| 场景 | 操作 | 通过所需证据 |
|---|---|---|
| ① 正常基线 | 分别用实际浏览器、CLI、编辑器访问自有端点，观察隧道外层连接；有双栈时分别测试。 | 服务端看到预期出口；外层流量经指定接口。若需声明 DNS/WebRTC 隔离，另附受控 DNS 或 WebRTC 测试证据。 |
| ② 主代理扰动 | 在测试机切换、暂停、恢复日常代理或 TUN，每次发起全新连接。 | 来源仍为专用出口，或连接明确失败；物理接口和 `utun` 观测符合预期。 |
| ③ 隧道或网关停止 | 在测试会话卸载本 LaunchAgent（C 则停网关），访问自有端点后恢复。另在服务保持注册时测试一次异常退出与重启。 | 停止期间新请求未到达，客户端及过滤日志可对应。恢复后重新验证出口。记录实际恢复耗时。 |
| ④ 绕过启动器直连 | 让实际受保护可执行文件在无代理环境尝试直连。A、B 还需尝试自有第二个回环监听端口。 | 外部测试端点无请求，正常代理端口仍可用。A 核对目标进程的拒绝记录，B 核对目标 UID 的规则计数。C 在网关核对外部直连的丢弃记录；客机内部的回环通信只在客机内可见。 |
| ⑤ Wi-Fi、以太网或热点切换 | 切换前、切换中、切换后向测试端点发新请求，记录接口变化。 | 成功请求的出口一致；失效的物理绑定表现为明确失败。重新绑定后的结果单独记录。 |
| ⑥ 重启、登录与睡眠唤醒 | 在隧道未就绪时测试第一条连接，再在会话恢复后重复。B 同时检查 PF 父规则、子规则和计数。 | 受保护应用首个请求未直连，恢复后走专用出口；有对应的时间线、过滤事件或网关记录。 |

只有超时、体检输出或服务器没收到请求时，阻断原因仍待验证。提交测试 PR 时请注明 macOS 版本、芯片、工具版本、选用的方案及逐项结果，区分实测、模拟与未测试。
