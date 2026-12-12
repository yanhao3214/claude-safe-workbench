# 离线回归

在仓库根目录分别运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\run-offline.ps1
pwsh -NoProfile -File .\tests\run-offline.ps1
```

需要 Git、Python 3、Windows PowerShell 5.1 / PowerShell 7。入口先解析全部 PowerShell 脚本，再运行防火墙与启动门禁模拟、模式切换/Hook、隐私审计和网关顺序回归。测试使用仓库外临时目录；不会修改真实金库、系统防火墙、代理、Profile 或计划任务，也不会登录或访问 Claude。

这些是 `Simulated` 或 `Config-Only` 证据。真实 WFP 阻断、隧道出口、VS Code 扩展行为与 Hyper-V / Linux 网关必须分别按[第 05 章](../docs/05-firewall-killswitch-and-testing.md)和[第 06 章](../docs/06-claude-desktop-architecture.md)验收。网关静态测试不代替 Linux 上的 `nft -c -f` 与实际抓包。

提交前暂存改动，再运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\audit-secrets.ps1
```

审计扫描工作区文本及完整索引，包括审计脚本自身。私人域名、端口、城市、机构和本机软件标识可放入**仓库外** JSON 字符串数组，通过 `-PrivateTermsFile` 加查；不要提交词表。图片需人工检查，静态扫描不能证明所有可能的隐私标识均不存在。
