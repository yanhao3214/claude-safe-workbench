# 07｜Claude 账号注册、订阅支付、使用提示与申诉

> 本章供个人用户在注册、付款、查看用量和处理账号通知时查阅。请在受支持地区使用服务并如实填写资料。涉及生物、逆向工程或模型蒸馏时，按首页所列用途和官方政策判断。[受支持地区](https://www.anthropic.com/supported-countries) · [日常使用 Claude 的注意事项](../README.md#日常使用-claude-的注意事项)

---

## 一、邮箱准备与邮件收信防泄露

1. **邮箱选择。** 使用自己可长期收信并能找回的邮箱，保留接收验证邮件与账号通知的能力。
2. **注册方式。** 在选定的浏览器配置中打开 `https://claude.ai`，选择页面提供的登录方式。使用 `Continue with email` 时，核对发件人和链接目的地。
3. **收信与浏览器隔离。** 如果在日常浏览器内收信，而希望登录会话保存在工作用浏览器中，可以复制验证链接到工作窗口打开。验证链接等同临时登录凭证，请勿转发或粘贴到公开渠道。邮箱可开启「显示外部图像前先询问」，以减少加载远端跟踪像素。

---

## 二、订阅、合规支付与额度

### 1. 注册后按实际需要选择套餐

可以先用免费版尝试自己的工作或学习任务，再按所需功能、预算及结算页说明决定是否订阅。无需为订阅安排固定天数的试聊。

### 2. 绑卡开通 Pro 时的 5 个实战避坑点

| 检查项 | 实战操作要点 | 常见翻车点 |
|---|---|---|
| **① 计费周期开关** | 查看结算页的 `Monthly`（月付）或 `Yearly`（年付）、本次总额及续费日期，按需要选择 | 把按月折算价误读为本次扣款金额 |
| **② 银行卡与账单资料** | 使用本人获授权的支付方式，核对服务地区和支付资格；如实填写发卡行预留的账单地址与持卡人姓名 | 账单地址拼写、邮编或卡片资料不符 |
| **③ 发票与网页扩展** | 按页面要求填写税号（Tax ID）等适用信息；若卡片输入框显示异常，可暂时关闭修改网页内容的扩展后重载 | 输入框被扩展遮挡或改写 |
| **④ 3DS 银行验证** | 如发卡行要求验证，按页面提示及时通过银行 App 或短信完成 3D Secure 确认 | 验证未完成或已超时 |
| **⑤ 遇拒付（`Card declined`）** | 先核对账单地址、余额、限额和验证状态；原因不明时联系发卡行或按官方指引处理 | 未排查原因就重复提交同一笔支付 |

关于账单地址、资金及 3DS 验证，见[官方拒付排查](https://support.claude.com/en/articles/9402418-why-was-my-card-declined)。

### 3. Pro 与 Max 套餐切换与额度须知

- **日常用量。** 同一订阅下的网页版、桌面版和 Claude Code 共享用量。可让 Claude 处理架构设计、方案权衡与疑难排错，将可重复的批量操作交给本地工具。[官方用量说明](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work)
- **Pro 升 Max。** 经常达到使用上限时，可在账单设置查看升级选项。确认当前渠道显示的应付金额、生效时间及本期抵扣后再提交。[官方升级说明](https://support.claude.com/en/articles/11049752-how-do-i-sign-up-for-the-max-plan)
- **额外计费。** 若套餐提供 usage credits，购买或启用前请核对价格、自动充值设置及预算上限。[官方使用点数说明](https://support.claude.com/en/articles/12429409-manage-usage-credits-for-paid-claude-plans)

---

## 三、网页端界面、语言与隐私设置建议

1. **语言。** 在设置的 `Language` 一栏选择产品提供的显示语言，也可直接用中文提问。显示语言和对话语言可以分别选择。[Claude 官方语言说明](https://support.claude.com/en/articles/10769299-how-to-use-claude-in-your-preferred-language)
2. **界面与隐私设置**：
   - `Appearance → Transcript width`：从窄列 `Narrow` 改为 **`Wide`（宽屏）**，阅读长表格、Mermaid 图和代码块舒适得多；
   - `Privacy`：根据自身对数据隐私的需求，确认是否关闭模型训练授权（如 `Help improve Claude`）；
   - **`Connectors / Tool Permissions`（工具权限提示）**。只授权当前任务所需的账号、数据和操作，留意工具在哪些情况下可以自动执行。
3. **长对话。** 模型、功能及对话长度都会影响用量。切换主题时可以另开对话，用 `Projects` 保存反复需要的背景资料。[用量与上下文长度说明](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work)

---

## 四、如何处理用量上限、回答受限和正式警告

| 看到什么 | 如何处理 |
|---|---|
| 提示已达到用量或会话长度上限 | 查看 `Settings → Usage` 中的用量和重置时间。会话过长时另开对话并携带摘要；用量用尽时等待重置，或核对套餐提供的付费选项。[官方额度说明](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work) |
| 单条请求被拒答或回答受限 | 先核对任务目的与政策边界。官方说明，实时防护可以拦截特定输出，单次被拦本身不能证明账号违规。生物、逆向工程与蒸馏等主题的用途边界见[首页说明](../README.md#日常使用-claude-的注意事项)和[官方使用政策](https://www.anthropic.com/legal/aup)。 |
| 收到正式使用警告 | 阅读通知所指的行为并停止违规使用。认为误判时，按官方警告页面给出的渠道说明情况，保留通知和必要上下文。[警告及申诉说明](https://support.claude.com/en/articles/8241253-safeguards-warnings-and-appeals) |

如果目标是本项目的网络隔离，换设备后应重新验证该设备的路由和断线保护。设备类型、界面语言、回答长短和第三方 IP 检测分数都不足以诊断账号处置。

---

## 五、万一遇到 KYC 实名或系统误伤封禁（Appeal）怎么办？

### 1. 遇到短信验证或身份核验（KYC）

- **短信验证。** 在官方流程要求时，用自己能正常接收验证码的合规号码完成验证；不要向他人转发验证码。
- **身份核验（`Verify your identity`）。** 从账号内的官方提示进入指定验证流程，并按要求提供本人有效证件。官方合作方为 Persona，个人验证可能需要用带摄像头的手机完成实时自拍。仅向指定验证页面提交资料。[官方身份验证说明](https://support.claude.com/en/articles/14328960-identity-verification-on-claude)

### 2. 遇到系统误伤限制（`Account disabled`）

登录受影响的 Claude 账号，从官方帮助页进入申诉表单。写明收到通知的时间、当时的真实用途及申请复核的理由，保留提交记录。按表单要求提供资料，勿通过第三方代办发送证件、登录链接或支付凭据。[官方封停与申诉入口](https://support.claude.com/en/articles/8241253-safeguards-warnings-and-appeals)
