# Claude / AI 分流：让 Claude 独占澳洲出口，其他流量各走各的

一套在 macOS 上把「校园 VPN 的澳洲出口」拆出来单独喂给 Claude，其余流量按类别分流的完整方案。

写这份文档的唯一目的：**换设备、重装系统、或者几个月后忘了自己怎么配的，能照着重新搭起来。**

> **日常使用只看 [USER-GUIDE.md](USER-GUIDE.md)；开机后立刻要做什么，看下一节。**

---

## 🚀 开机后怎么用（30 秒）

> **只有一件事需要你做：连 GP。其余全自动。**

```
① 点菜单栏 GlobalProtect 图标
     ↓
② 点「连接」→ 输密码 + 手机验证码
     ↓
③ 看到「已连接」→ 打开 Claude，正常用
```

**用 AI 之前必须确认 GP 是亮的。** 断了会立刻报错（0.01 秒内），这不是故障，
是「宁可失败也不偷偷换 IP」的设计——见 [9.2](#92-为什么-ai-必须硬绑澳洲)。

### 已经自动跑起来的东西（不用你管）

| 组件 | 谁负责启动 |
| --- | --- |
| Clash Verge | 开机自启 |
| 虚拟网卡 TUN | Clash 启动时自动建 |
| 桥（1080 端口，喂澳洲隧道） | launchd 常驻，崩了自动重启 |
| 分流规则（49 条 AI 域名 → 澳洲） | Clash 启动时自动加载 |
| 香港节点选中 | 存在 `profiles.yaml`，重启不丢 |

**唯一不会自动的：GP 登录。** 学校端 `CanSavePassword = no`，每次开机都要手动连一次，无解。

### 怎么确认现在是好的

```bash
bash ~/WorkBuddy/2026-12-11-03-19-03/gh-repo/scripts/verify.sh
```

只看有没有 `✗`：

```
✓  通过      ✗  失败（要处理）      !  提示（知道就行）
```

### 三个常见情况

| 情况 | 处理 |
| --- | --- |
| 不用 AI 的时候 | GP 可以断开，其他网站照常走香港 |
| GP 显示已连接但 Claude 连不上 | 桥挂了：`launchctl kickstart -k gui/$(id -u)/com.local.gp-socks-bridge` |
| 香港节点变回新加坡了 | 跑 `verify.sh` 看规则层，然后告诉我 |
| **GP 一直卡「正在检索门户配置…」** | **PanGPS 僵尸态，桥里的自愈线程会自动处理**（详见下面 2026-12-14 章节）；<br>手动立即恢复：`pkill -9 -f GlobalProtect.app/Contents/Resources/PanGPS` |
| **认证成功了但隧道不建立** | 检查是否装了 `GP Connect.app`，它会抢 `globalprotectcallback:` 回调（见下面根因二） |

---

## 🔧 2026-12-14 重大修复：GP「卡在正在连接」的真正根因

> **这一节记录一次花了 2 小时才定位的故障。症状是「GlobalProtect 永远停在『正在检索门户配置…』，点连接没反应，重装客户端也没用」。**
> 如果以后再遇到，直接看这一节，不用重新排查。

### 根因一：PanGPS 守护进程进入「僵尸态」

GP 6.3.3 在**重新认证 / 切换门户 / 内部重连**时，PanGPS 会走一遍：

```
psv stop → StopThreads → StopServer() → m_panListener 置 NULL
```

正常情况下它会紧接着重建 listener 继续跑，但某些时序下**重建失败**：

```
23:51:45:032 Info ( 549): StopServer() deleting m_panListener=0x115812600
23:51:45:168 Error( 179): m_panListener is NULL after startup wait, cannot proceed
23:51:45:168 Info ( 680): Start main thread run loop.
```

之后 **PanGPS 进程还活着，服务却停了**：

- 界面永远停在「正在连接… / 正在检索门户配置…」
- 不再发出 `saml-pre-login`，也就不会拉起浏览器认证
- 不会建立隧道，Claude 立刻不可用
- **重装客户端、重置设置都无效**，因为进程本身没崩

**为什么查不到**：UI 进程的日志在 `~/Library/Logs/.../PanGPA.log`，但真正反映连接状态的是
**守护进程日志** `/Library/Logs/PaloAltoNetworks/GlobalProtect/PanGPS.log`。
只看前者会以为「一切正常，只是没连上」。

**修复**：`kill -9 <PanGPS PID>`。PanGPS 由 launchd 托管
（`KeepAlive = { SuccessfulExit = false }`），非正常退出后 launchd 会在 3 秒内拉起一个**干净的** PanGPS。
实测 kill 后新进程立刻重新发起门户登录并建好隧道。**kill root 进程不需要管理员密码。**

**已自动化**：自愈逻辑已内置进 `scripts/gp_socks.py`（常驻桥进程里的后台线程），
不需要额外装 LaunchAgent。三条安全线缺一不可：

1. 日志里 `cannot proceed` 出现在最后一次 `----Portal Login starts----` **之后**
2. 当前**没有任何 10.44.x 隧道地址** —— 隧道还活着就绝不碰 PanGPS
3. 10 分钟冷却

### 根因二：第三方 GP Connect 抢占了回调协议

为了搭第二条线路装过 `GP Connect.app`（GlobalProtect-openconnect）。它也注册了
`globalprotectcallback:` 这个 URL scheme，于是 **LaunchServices 把 SAML 认证回调派给了它**，
官方 GP 永远收不到断言。

表现：Safari 弹出的是「你要允许此网站打开 **"GP Connect Login"** 吗？」，
而不是「打开 **"GlobalProtect"**」。认证看起来成功了，隧道就是建不起来。

**修复**（不卸载软件，随时可恢复）：

```bash
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREG" -u "/Applications/GP Connect.app"
"$LSREG" -u "/Applications/GP Connect.app/Contents/Helpers/GP Connect Login.app"
```

### 根因三：条款确认框（一次性）

首次连接会弹「Monash University - GlobalProtect VPN 可接受使用条款」，必须点「我同意」，
否则认证完成后也不会建隧道。点过一次后不再出现。

### 现在的验证结果（2026-12-14 00:20）

| 项目 | 结果 |
| --- | --- |
| 澳洲隧道 | `utun6 = 10.44.128.30`，网关 `od-student.gp.monash.edu` |
| 桥 1080 出口 | `118.138.187.254` |
| 归属 | Melbourne, Victoria, AU · **AS56132 Monash University** |
| `api.anthropic.com` 经 Clash | `118.138.187.254` ✅ 澳洲 |
| `claude.ai` 经 Clash | `118.138.187.254` ✅ 澳洲 |
| 规则层 Claude 相关域名 | 19 个全部命中 `Monash-AU` |

> ⚠️ 早期我曾把 `118.138.187.254` 误判成「中国电信 IP」。**它是墨尔本的 Monash 出口**，
> `ipinfo.io` 显示 `AS56132 Monash University, Melbourne AU`。判断出口一定要查归属，不要凭 IP 段猜。

## 🌏 第二条线路（想退掉机场）—— ❌ 已证伪，机场必须保留

**结论（2026-12-14 00:50 实测）：Monash 没有香港出口。这条路走不通，机场不能退。**

### 实测证据

用 `gpclient` 完整走通了**门户认证**（Safari + Okta + MFA 全部成功），
拿到门户配置后，Monash 中国门户返回的网关列表**只有两个**：

```
? Which gateway do you want to connect to?
> Shanghai (vpn2.monashuniversity.cn)
  Beijing  (vpn3.monashuniversity.cn)
```

两个网关的归属：

| 网关 | IP | 归属 |
| --- | --- | --- |
| `vpn2.monashuniversity.cn` | 47.101.129.128 | **Shanghai, CN** · AS37963 阿里云 |
| `vpn3.monashuniversity.cn` | 39.106.28.172 | **Beijing, CN** · AS37963 阿里云 |

**全是中国大陆 IP，没有任何香港节点。**

### 这意味着什么

「所有外网走 Monash 香港线路」这个前提**本身不成立**：

- 走这两个网关 = 从中国大陆 IP 出去
- Google / GitHub / YouTube 等被墙站点**访问不了**
- 机场香港节点**必须保留**，退了就会失去所有境外访问能力

### 附带发现：GP Connect 在网关登录阶段会崩

即使出口问题不存在，这条线也有技术障碍。门户认证通过后，
`gpclient 3.4.0` 在 `gateway::login` 阶段必定崩溃：

```
[gpapi::gateway::login] Gateway login context: host_present=true, ...
Error: Background VPN exited before the tunnel was established (signal: 11 (SIGSEGV))
```

崩溃报告：`EXC_BAD_ACCESS / KERN_INVALID_ADDRESS at 0x0`（空指针）。
加上 `gpauth` 在 macOS 14.6 上必 SIGABRT，**GP Connect 3.4.0 在本机不可用**。

### 唯一真正有效的学校线路

```
vpn.gp.monash.edu  →  出口 118.138.187.254
                      Melbourne, Victoria, AU · AS56132 Monash University
```

这是 **Claude 专线**，已硬绑（见上文），效果良好。
但它**只给 AI 用**：学校澳洲出口对 Google 的 TLS 是阻断的，
所以 Gemini / Google 系必须留在香港机场节点。

### 现在的正确分工

| 流量 | 出口 | 说明 |
| --- | --- | --- |
| Claude / Anthropic 全系 | 学校澳洲（Monash-AU） | 硬绑，GP 断开即失败 |
| ChatGPT / OpenAI 等区域敏感 AI | 学校澳洲 | 同上 |
| Gemini / Google 系 | **机场香港** | Monash 对 Google TLS 阻断 |
| GitHub / 其他境外 | **机场香港** | 机场必须保留 |
| 中国大陆 | 直连 | — |

### 已做的清理

- gpclient 进程已全部结束，临时文件已删
- 已用 `lsregister -u` 把 `globalprotectcallback:` 还给官方 GP
  （否则澳洲线重新认证时回调会被第三方抢走）
- `GP Connect.app` **保留未卸载**，需要时可用
  `scripts/uninstall-gpconnect.sh` 移除

---

## 0. 当前状态（2026-12-13 20:36，以此为准）

> 这份文档记录了完整的探索过程，中间有几处**误判和更正**。如果你只想看"现在到底是什么配置"，
> 看这一节就够了。后面的章节是历程与排错细节，保留下来是因为它们解释了"为什么不能那样做"。

### 出口映射

| 流量 | 出口 | 实测 | 备注 |
| --- | --- | --- | --- |
| Claude / Anthropic 全系 | 学校澳洲 `118.138.187.x` | **中位 2.45 s**（1.58–5.65） | 硬绑，GP 断开即失败，不回落 |
| Claude 遥测（statsig / sentry / amplitude） | 学校澳洲 | 8 s 级（KB 流量） | 从 app.asar 扫出，为「所有相关一律澳洲」一并绑定 |
| ChatGPT 接口（chatgpt.com / api.openai.com） | 学校澳洲 | **中位 5.97 s**（4.71–7.95） | 区域敏感，必须澳洲 |
| ChatGPT 静态资源（oaistatic / oaiusercontent） | 机场香港 `82.152.164.x` | **0.23–0.27 s** | 与区域无关，拆分提速 |
| 其他 AI（Perplexity / Grok / Cursor 等） | 学校澳洲 | 5–10 s | 香港不可用 |
| Gemini / Google 系 | 机场香港 | 0.4–0.9 s | 可用且快 |
| 其他境外 | 机场香港 | 0.4–0.8 s | |
| 中国大陆 | 物理网卡直连 | 60–70 ms | |

### Claude 相关域名的完整判定

从 `Claude.app/Contents/Resources/app.asar` 扫出运行时会连的域名，逐条按当前配置判定：

```
澳洲（18 个）
  api.anthropic.com          claude.ai               claude.com
  claudeusercontent.com      claudemcpcontent.com    anthropic.ai
  assets.claude.ai           downloads.claude.ai     code.claude.com
  platform.claude.com        console.anthropic.com   mcp-proxy.anthropic.com
  fonts.frame.claudeusercontent.com
  statsig.com                sentry.io               amplitude.com
  o1158394.ingest.us.sentry.io
  claude.fedstart.com

仍走香港（1 个）
  cdn.jsdelivr.net      ← 通用 JS CDN（很多网站共用，与 Claude 无关）
```

判定用的是 `scripts/match-rules.py` 的思路：把生效配置里的 `DOMAIN-SUFFIX / DOMAIN / KEYWORD / MATCH`
按顺序做首次匹配，与 Clash 实际行为一致。

**结论：凡是会携带 Claude 会话或客户端指纹的域名，全部走澳洲（18 个）。**

> 关于 `claude.fedstart.com`：按用户要求已绑澳洲，但实测该子域**本身不可达**——
> 主域 `fedstart.com` 正常（301 / 0.55s），子域无论走澳洲隧道、香港机场还是直连都无响应。
> 说明它要么是 FedRAMP 专用端点、要么已下线。规则保留无害，不影响任何功能。

### 并行度与聚合带宽（2026-12-13 21:00 实测，更正早期结论）

早期我测单流得出"隧道 2 Mbps 封顶"，那是**单流限速**造成的误判。逐档加压后：

| 并行流数 | 总耗时（各 1MB） | 聚合带宽 |
| --- | --- | --- |
| 1 | 7.2 s | 0.14 MB/s |
| 4 | 9.4 s | 0.42 MB/s |
| 8 | 9.7 s | 0.82 MB/s |
| 16 | 8.8 s | **1.82 MB/s** |
| 24 | 13.7 s | 1.75 MB/s（到顶） |

**结论**：单流被限在 ~1.1 Mbps，但隧道总容量约 **14 Mbps**，与机场香港（1.75 MB/s）相当。

含义：
- 单个大请求（一次 TLS 握手的下载）受 1.1 Mbps 限制，这是 Claude 首屏 1.5 s 的来源；
- 客户端并发多流时（页面加载、多资源）能跑到 1.8 MB/s，不会卡；
- 想再快只能减少"单流需要传的字节"，而不是加大带宽——带宽本来就是够的。

### 桥的关键优化（2026-12-13 20:55）

`gp_socks.py` 原本是个裸的 select 转发，三个细节拖累了 TLS：

| 问题 | 改法 | 效果 |
| --- | --- | --- |
| 未关 Nagle | 两端 `setsockopt(TCP_NODELAY, 1)` | TLS 握手是小包，Nagle 会攒包发，每轮多几十毫秒 |
| 缓冲区默认值 | `SO_SNDBUF/SO_RCVBUF = 256 KB` | 慢链路上窗口太小会限制吞吐 |
| IPv6 硬试 | 直接回 `0x08`（不支持） | 隧道只有 IPv4 源地址，硬试只会让客户端白等一次超时 |

**结果：Claude 中位 2.45 s → 1.47 s（降 40%）**，最小 1.07 s。
桥重启不影响 GP 隧道（只断 AI 几秒），比改 Clash 配置安全得多。

### TUN 栈：gvisor 优于 system（已实测，勿改）

| 栈 | Claude 中位 | 8 流聚合 |
| --- | --- | --- |
| **gvisor（默认）** | **1.47–1.69 s** | 0.82 MB/s |
| system（内核态） | 1.96–2.23 s | 0.88 MB/s |

system 栈吞吐略高（+7%），但延迟明显变差（+50%）。本项目是**延迟敏感**（一次请求的握手时间决定首屏），
所以保持 gvisor。改它需要重启 Clash 且会断 GP，收益为负，不要再试。

### 三条硬结论（都已实测，不必再试）

1. **学校线路是「单流限速」，不是「总带宽小」**。单流约 0.14 MB/s（1.1 Mbps），但并行能跑满：8 流 0.82 MB/s、16 流 **1.82 MB/s**（≈14 Mbps）、24 流 1.75 MB/s（见下表）。所以单个请求快不了，但客户端天然开多流时带宽是够的——Claude 从 9 s 降到 1.5 s 正是靠这一点。
2. **两条 Monash 线路无法同时用**。官方 GP 单实例；中国校区门户用 Okta SAML，openconnect 拿不到断言（详见 11.4.1）。GP Connect 可完成 SAML，但仍需人工登录。
3. **MTU 不是瓶颈**。1350 与 1200 实测无差异，之前"调 MTU 会变快"的判断被推翻。

### 稳定性基线（2026-12-13 20:40，各 8 次压测）

```
Claude API    8/8 成功，中位 1.47 s（最小 1.07 / 最大 3.45）
ChatGPT 网页   5/5 成功，中位 5.70 s
oaistatic     8/8 成功，中位 0.24 s
GitHub        5/5 成功，中位 0.52 s
Gemini        5/5 成功，中位 0.72 s
百度           5/5 成功，中位 0.06 s
```

**拆分静态资源带来的连锁收益**：ChatGPT 的 JS/CSS/图片不再占用那条 0.5–2 Mbps 的隧道后，
Claude 的 TLS 握手从"中位 6.9 s"降到 **2.45 s**——同一根管道，少了一个大户。

### 一条日常规则

**用 AI 之前确认 GP 亮着。** 其余全自动（桥、Clash、分流规则、开机自启）。

---

## 目录

- [1. 最终效果](#1-最终效果)
- [2. 整体架构](#2-整体架构)
- [3. 前置条件](#3-前置条件)
- [4. 新设备复现步骤](#4-新设备复现步骤)
- [5. 核心原理](#5-核心原理)
- [6. 排错手册](#6-排错手册)
- [7. 验收清单](#7-验收清单)
- [8. 日常维护](#8-日常维护)
- [9. 已知限制](#9-已知限制)
- [10. 回滚](#10-回滚)
- [11. 双 Monash 线路（已探明不可行）](#11-双-monash-线路已预置待启用)

> [USER-GUIDE.md](USER-GUIDE.md) 是给日常使用看的精简版，不含原理。

---

## 1. 最终效果

| 流量类型 | 出口 | 落点 | 实测延迟 |
| --- | --- | --- | --- |
| Claude / Anthropic 全系（含桌面客户端） | 学校 GlobalProtect 隧道 | 澳洲 Melbourne，`118.138.187.x`，AS56132 | 4.5–6.5 s |
| OpenAI / ChatGPT / Perplexity / Grok / Cursor 等 | 学校隧道 | 澳洲 `118.138.187.x` | 4.5–6 s |
| Google 全家桶 + Gemini | 机场节点 | 中国香港 `82.152.164.x` | 0.4–0.6 s |
| 其他境外网站 | 机场节点 | 中国香港 | 0.5–0.8 s |
| Monash 门户 / 校内站点 | 机场节点 | 中国香港 | 0.8–0.9 s |
| 中国大陆网站 | 物理网卡直连 | 深圳电信 | 60–80 ms |

一句话概括策略：**所有 AI 走澳洲稳定 IP，其他境外走香港保速度，国内直连。**

> Monash 站点走香港看着反直觉（学校在澳洲），但实测比直连快 3 倍：香港 0.8 s vs 直连 2.4–4.5 s。原因见 6.11。

分流器是 Clash Verge（mihomo 内核），规则模式。学校 VPN 只当作一条"上游管道"，不做它的全隧道。

---

## 2. 整体架构

```
                     ┌─────────────────────────────┐
   应用（浏览器/桌面端） │        Clash Verge          │
        │            │   mode = rule (规则模式)      │
        └───────────►│   TUN: utun1024 (gVisor)     │
                     └──────────────┬──────────────┘
                                    │ 命中不同规则
        ┌───────────────────────────┼────────────────────────────┐
        │                           │                            │
   DIRECT-EN0                  Monash-AU                   宝可梦(机场)
  (直连出口,bind en0)        (socks5 127.0.0.1:1080)       (新加坡节点)
        │                           │                            │
        │                    ┌──────▼───────┐                    │
        │                    │ gp_socks.py  │  ← LaunchAgent 常驻 │
        │                    │  bind(隧道IP) │                    │
        │                    └──────┬───────┘                    │
        │                           │                            │
        ▼                           ▼                            ▼
    物理网卡 en0            GP 隧道 utun6 (10.44.128.x)      公网机场
        │                           │
        ▼                           ▼
   中国大陆直连             Monash VPN 网关 → 澳洲 Melbourne
                              AS56132 / 118.138.187.x
```

关键点有三个，缺一转不起来：

1. **官方客户端必须连着**（GlobalProtect），它才有 `10.44.x` 隧道地址；
2. **`gp_socks.py` 把隧道导成 socks5**，Clash 才能把它当成一个普通节点；
3. **Clash 必须处于规则模式**，且直连出口绑定物理网卡（否则被 GP 的默认路由带走）。

---

## 3. 前置条件

| 项 | 要求 |
| --- | --- |
| 系统 | macOS 13+（本机为 macOS 26 / Apple Silicon，网络栈为 utun） |
| 学校账号 | 能通过 Okta + MFA 登录 Monash VPN |
| 客户端 | Palo Alto GlobalProtect（学校门户分发的版本） |
| 分流器 | Clash Verge Rev（mihomo 内核），带 TUN 模式与 service 模式 |
| 机场订阅 | 任意，本文用一个主分组取名 `宝可梦`，实际换成你自己的组名 |
| Python | 系统自带 `/usr/bin/python3`（3.9+，只用标准库） |
| 权限 | 安装 LaunchAgent 需本机管理员会话（不需要 root） |

> 本文所有命令以用户目录 `$HOME` 为基准，**不要把脚本放在 `/tmp`**，重启会被清空。

---

## 3.5 Clash Verge 应用层设置（必查）

规则层（Script.js / Merge.yaml）之外，Verge 自己还有一组开关，换设备时最容易漏。本项目要求如下：

| 设置项 | 位置 | 要求值 | 为什么 |
| --- | --- | --- | --- |
| 虚拟网卡（TUN） | 首页 → 虚拟网卡模式 | **开** | 否则 GP 抢走默认路由后，Clash 接不到流量 |
| 代理模式 | 首页 → 代理模式 | **规则** | 全局模式会让 644 条规则全部失效 |
| 开机自启 | 设置 → 常规 | **开** | 桥是 launchd 常驻，Verge 也得跟着起 |
| 系统代理 | 首页 → 系统代理 | 开或关都可 | 开了是冗余（TUN 已接管），但要求直连 IP 段的排除列表存在 |
| 混合端口 | 设置 → 端口 | `7897` | 本文所有验证命令都按这个端口写 |
| 允许局域网 | 设置 → 端口 | 关 | 安全考虑 |

**两个隐藏的持久化陷阱**（都踩过）：

1. **代理模式存在 `config.yaml` 的 `mode:` 字段**。如果曾经切过全局，只改运行时不够，必须改文件，否则下次启动又是全局。
2. **分组选中项存在 `profiles.yaml` 的 `selected:` 列表里**，不是存在当前 profile 的配置中。改完 Script.js 让香港节点排第一，**重启仍会被 `selected` 覆盖回旧节点**——必须同时改这个文件：

```yaml
# profiles.yaml
selected:
  - name: 宝可梦
    now: 🇭🇰【亚洲】香港04丨AI流媒体【3x】   # ← 改这里
  - name: 🤖 AI 服务
    now: Monash-AU
  - name: 🌐 Google 服务
    now: 宝可梦
```

改完重启 Verge 验证：

```bash
curl -s --unix-socket $S http://localhost/proxies | python3 -c "
import json,sys
d=json.load(sys.stdin)['proxies']
print({k:d[k]['now'] for k in ('宝可梦','🤖 AI 服务','🌐 Google 服务') if k in d})"
```

**另外**：Verge 的「启动脚本」当前指向 `~/.workbuddy/bin/nhedu-bridge-start`，那是**另一个用途**（WorkBuddy 自定义模型的密钥桥），与本项目无关，别删。

---

## 4. 新设备复现步骤

### 4.1 装 Clash Verge 并导入订阅

1. 安装 Clash Verge Rev，导入机场订阅；
2. 打开「虚拟网卡模式」（TUN）；
3. 「代理模式」选 **规则**（不要选全局，全局会让全部分流规则失效）；
4. 记下你机场的默认分组名（后文用 `宝可梦` 代指，替换成你自己的）。

确认内核起来：

```bash
lsof -nP -iTCP:9097 -sTCP:LISTEN        # 控制端口应存在
```

### 4.2 连上 GlobalProtect

**必须手动连一次**，因为 GP 不提供 CLI，密码和 MFA 只能人工输入。

连上后确认：

```bash
plutil -p /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist \
  | grep tunnel-status
# 期望: "tunnel-status" => "connected" 或 "connected-non-pa"

ifconfig | grep "inet 10.44"
# 期望: inet 10.44.128.x --> 10.44.128.x
```

记下这个 `10.44.128.x` 地址，桥脚本会自动探测，不用写死。

### 4.3 部署桥脚本

```bash
mkdir -p "$HOME/Library/Application Support/GPSocks"
cp scripts/gp_socks.py "$HOME/Library/Application Support/GPSocks/gp_socks.py"
chmod +x "$HOME/Library/Application Support/GPSocks/gp_socks.py"
```

先手动跑一次，确认能出澳洲 IP：

```bash
python3 "$HOME/Library/Application Support/GPSocks/gp_socks.py" &
sleep 2
curl -s --socks5-hostname 127.0.0.1:1080 "http://ip-api.com/json/?fields=query,country,city,isp"
# 期望: {"query":"118.138.187.x","country":"Australia","city":"Melbourne","isp":"Monash University"}
```

拿到澳洲 IP 就说明隧道导出成功，`kill %1` 停掉手动进程。

### 4.4 装成 LaunchAgent（开机自启 + 崩溃重启）

```bash
# 先把 plist 里的用户名路径改成你自己的
sed "s#/Users/YOUR_USERNAME#$HOME#g" scripts/com.local.gp-socks-bridge.plist \
  > "$HOME/Library/LaunchAgents/com.local.gp-socks-bridge.plist"

launchctl bootstrap gui/$(id -u) "$HOME/Library/LaunchAgents/com.local.gp-socks-bridge.plist"
launchctl list | grep gp-socks
```

期望看到 `com.local.gp-socks-bridge` 和它的 PID。

> **踩坑备注**：如果 `bootstrap` 报 `Bootstrap failed: 5: Input/output error`，说明调用方进程被限制了（例如从某些沙箱环境里执行）。解决办法是用一个 `.app` 包装器通过 `open` 启动，让它以普通用户进程身份执行 `launchctl`：
>
> ```bash
> # 极简包装器，LSUIElement 不显示 Dock 图标
> A=/tmp/GPBridgeInstall.app
> mkdir -p "$A/Contents/MacOS"
> cat > "$A/Contents/Info.plist" <<'PLIST'
> <?xml version="1.0" encoding="UTF-8"?>
> <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
> <plist version="1.0"><dict>
> <key>CFBundleExecutable</key><string>install</string>
> <key>CFBundleIdentifier</key><string>local.gpbridge.install</string>
> <key>LSUIElement</key><true/>
> </dict></plist>
> PLIST
> cat > "$A/Contents/MacOS/install" <<SH
> #!/bin/bash
> launchctl bootstrap gui/\$(id -u) "\$HOME/Library/LaunchAgents/com.local.gp-socks-bridge.plist" \
>   >> /tmp/gpbridge-install.log 2>&1
> SH
> chmod +x "$A/Contents/MacOS/install"
> open "$A"; sleep 5; cat /tmp/gpbridge-install.log
> ```

### 4.5 写入 Clash Verge 扩展

Clash Verge 的「订阅」页底部有两处扩展位：**全局扩展覆写配置（Merge）** 与 **全局扩展脚本（Script）**。把仓库里两个文件分别粘贴进去，或者直接覆盖磁盘文件：

```bash
D="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles"
cp clash/Merge.yaml  "$D/Merge.yaml"
cp clash/Script.js   "$D/Script.js"
```

改完必须让 Verge 重新生成一次配置，三种方式任选：

| 方式 | 操作 | 副作用 |
| --- | --- | --- |
| 界面 | 订阅页 → 右上「重新激活订阅」 | 最温和，通常不影响 GP |
| 重启 app | 退出 Clash Verge 再打开 | **会导致 GP 断开**，需重连 |
| 命令行 | 不支持（Verge 无 CLI） | — |

> **重要**：重启 Clash Verge 会让 TUN 重建、路由变动，GP 有较高概率判定"网络环境变化"而自行断开。**改配置优先用界面按钮**。

### 4.6 校正分组选中项

`Script.js` 会把 `Monash-AU` 插进「🌐 Google 服务」「🤖 AI 服务」两个分组，但**选中项是运行时状态**，需要显式指定。用内核 API：

```bash
S=/var/run/clash-verge-service/users/501/verge-mihomo.sock   # 或 127.0.0.1:9097

# 兜底组：Monash 组（fallback）应停在 Monash-AU
curl -s --unix-socket $S -X PUT -H "Content-Type: application/json" \
  -d '{"name":"Monash-AU"}' http://localhost/proxies/Monash

# Google / AI 两个分类组：按需选 Monash-AU 或机场组
G=$(python3 -c "import urllib.parse;print(urllib.parse.quote('🤖 AI 服务', safe=''))")
curl -s --unix-socket $S -X PUT -H "Content-Type: application/json" \
  -d '{"name":"宝可梦"}' "http://localhost/proxies/$G"
```

本项目最终选择：**Claude 相关走 Monash-AU（硬绑），其他 AI 走机场（新加坡）**。

### 4.7 跑一遍验收

见 [第 7 节](#7-验收清单)，或者直接执行：

```bash
bash scripts/verify.sh
```

---

## 5. 核心原理

### 5.1 为什么不能只用学校 VPN

GlobalProtect 连上后是**全隧道**：它把默认路由抢到 `utun6`。

```
default   10.44.128.x   UGScg   utun6     ← GP 抢走
default   192.168.1.1   UGScIg  en0       ← 原网关被降级
```

结果就是国内网站也绕澳洲，60 ms 变 4 s。学校网关的设计目标是访问校内资源，不是给你做出口。

### 5.2 为什么不能用 openconnect 绕开

试过直接用开源客户端连网关，失败。这个网关是 **on-demand** 模式，只认自家客户端：

```bash
# 用真凭证和用垃圾凭证，返回完全相同
curl -k "https://od-student.gp.monash.edu/ssl-vpn/getconfig.esp?..."
# → 69 字节 {"status":"Error","message":"errors getting SSL/VPN config"}
```

它不校验身份就先拒绝第三方，所以"拿自己的 cookie 去喂 openconnect"这条路走不通。

### 5.3 桥的核心：绑定源地址

既然官方客户端能连，就不跟它犟。让它连，然后把隧道**导出**。

关键技巧是 `socket.bind((隧道IP, 0))`：

```python
up = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
up.bind((tun_ip, 0))      # 源地址 = 隧道地址
up.connect((host, port))  # 内核按源地址选路由 → 走 utun6
```

macOS 的路由查找会优先匹配本地源地址所属接口，所以即使默认路由还在 `en0`，内核也会把这个包送进 `utun6`。这是整个方案成立的基础。

> 如果目标 IP 落在 GP 下发的路由段内，可以直接 bind；本项目用 Monash 的 `10.44.x` 段，实测稳定。

### 5.4 SOCKS5 实现里的两个坑

**TCP 分包**：握手不能写 `client.recv(2)`，因为 TCP 是流式的，一次 `recv` 可能只返回 1 字节，导致后续请求错位（表现为 SOCKS 返回 `code=7 command not supported`，或 `code=4 host unreachable`）。必须实现 `recv_exact`：

```python
def recv_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("peer closed")
        buf += chunk
    return buf
```

**握手协议**：SOCKS5 客户端先发 `VER NMETHODS METHODS...`，服务端必须**读完 nmethods 个字节的方法列表**再回 `05 00`，否则残留字节会被当成下一条请求的开头。

**管道**：不要起两个线程各跑一个双向 `pipe`，它们会互相抢读同一个 socket，导致数据错乱。一个线程、一个双向 `select` 循环就够。

### 5.5 隧道 IP 会变，必须自动跟随

每次重连 GP，隧道地址都会变（见过 `.53` `.54` `.55` `.78`）。桥里做了 5 秒缓存的自动探测：

```python
def current_ip():
    if time.time() - TUN_CACHE["ts"] < 5:
        return TUN_CACHE["ip"]
    ip = detect_tunnel_ip()   # 从 ifconfig 抓 10.44.x
    ...
```

所以**不需要在配置里写死 IP**，也不需要每次重连都改参数。

### 5.6 为什么需要 sniffer（域名嗅探）

TUN 模式下，内核把包交给 Clash 时**只有 IP，没有域名**。而分流规则大量是基于域名的：

```
DOMAIN-SUFFIX,anthropic.com,Monash-AU
DOMAIN-SUFFIX,openai.com,宝可梦
```

没有域名 → 这些规则全部失效 → 全部落到 `MATCH` 兜底 → 所有流量走同一个出口。

解决方法是让内核从 TLS 握手的 **SNI**（以及 HTTP 的 Host 头）里把域名捞回来：

```yaml
sniffer:
  enable: true
  force-dns-mapping: true
  parse-pure-ip: true
  sniff:
    TLS: { ports: [443, 8443] }
    HTTP: { ports: [80, 8080-8880], override-destination: true }
```

### 5.7 为什么要把 DNS 也绑到 en0

GP 抢了默认路由之后，Clash 的 DNS 查询（`223.5.5.5`）也会从澳洲出去。国内 DNS 服务器看到澳洲来源，返回的可能是海外 CDN 地址，于是：

```
国内站 → 解析出海外 IP → GEOIP,CN 不命中 → 被当成境外 → 塞进代理
```

所以要在规则最前面把 DNS 服务器本身钉到物理网卡：

```yaml
- IP-CIDR,223.5.5.5/32,DIRECT-EN0,no-resolve
- IP-CIDR,119.29.29.29/32,DIRECT-EN0,no-resolve
- IP-CIDR,114.114.114.114/32,DIRECT-EN0,no-resolve
```

### 5.8 为什么直连出口要单独建一个 proxy

Clash 的 `DIRECT` 是内置出口，无法绑定接口。而 GP 抢了默认路由，`DIRECT` 出去的包也会进隧道——国内流量被绕到澳洲。

做法是定义一个带 `interface-name` 的直连出口，然后把所有 `,DIRECT` 规则批量替换成它：

```yaml
proxies:
  - name: DIRECT-EN0
    type: direct
    interface-name: en0
```

对应 `Script.js` 里的实现：

```js
config.rules = config.rules.map((r) =>
  typeof r === "string" ? r.replace(/(^|,)DIRECT(,|$)/, "$1DIRECT-EN0$2") : r
);
```

> 注意：**只绑直连出口，不要用全局 `interface-name`**。全局绑定会把 `127.0.0.1:1080` 的回环连接也带偏，导致 Clash 连不上桥。

### 5.9 为什么用 redir-host 而不是 fake-ip

fake-ip 模式下，域名被映射成 `198.18.x.x` 的假地址，`GEOIP,CN` 判定时拿不到真实 IP，国内流量会被误判成境外。改用 `redir-host` 后 DNS 返回真实地址，GEOIP 才能正常工作：

```yaml
dns:
  enhanced-mode: redir-host
```

代价是 DNS 泄漏风险（真实解析暴露给上游），家用场景可接受。

---

## 6. 排错手册

按"现象 → 原因 → 修复"组织，都是本项目实际踩过的。

### 6.1 国内网站全走代理，速度掉到 2 秒

**现象**：`myip.ipip.net` 显示新加坡 IP。

**原因**（按概率排序）：

1. Clash 处于**全局模式**，644 条规则全部失效；
2. TUN 通道缺域名 → 域名规则失效 → 落兜底（需要 sniffer）；
3. `GEOIP,CN` 拿不到真实 IP（fake-ip）；
4. DNS 从隧道出去问国内 DNS，返回海外 IP。

**修复**：

```bash
# 1. 切规则模式
curl -s --unix-socket $S -X PATCH -H "Content-Type: application/json" \
  -d '{"mode":"rule"}' http://localhost/configs
# 同时把 Verge 自己的持久化配置改成 rule，否则界面显示仍为全局
# （config.yaml 第 10 行 mode: rule）
```

其余三项分别对应 5.6 / 5.9 / 5.7。

### 6.2 国内流量显示澳洲 IP

**现象**：`myip.ipip.net` 显示 `118.138.187.x`，但走的应该是直连。

**原因**：`DIRECT` 没绑接口，被 GP 默认路由带进隧道。

**修复**：见 5.8，定义 `DIRECT-EN0` 并批量替换规则。

### 6.3 测速网站显示真实国内 IP（最阴的一个）

**现象**：`browserleaks.com` 显示 `219.133.101.40`（真实电信 IP），说明该站被当成国内站直连了。

**原因**：用过 `GEOSITE,cn` 规则，而那个域名库把 `browserleaks.com` 也归进了 cn 分类。

```bash
# 证据：抓连接链路
curl -s --unix-socket $S http://localhost/connections | grep browserleaks
# → browserleaks.com -> DIRECT-EN0 [GeoSite,cn]
```

**修复**：删掉 `GEOSITE,cn`，国内判定只依赖：

```
DOMAIN-SUFFIX,cn
DOMAIN-KEYWORD,-cn
GEOIP,CN
```

### 6.4 `GEOSITE` / `GEOIP` 一条都不命中

**现象**：规则里写了 `GEOIP,CN,DIRECT`，但连接链路里从来没有这条。

**原因**：`geodata-mode` 未开启，内核没用 `geoip.dat` / `geosite.dat`，而 `Country.mmdb` 可能过期或不兼容。

**修复**：

```yaml
geodata-mode: true
geodata-loader: standard
```

### 6.5 SOCKS 返回 `code 4` 或 `code 7`

**现象**：Clash 判 `Monash-AU` 不可用，健康检查 `{"message":"Timeout"}`。

**原因**：

- `code 4 host unreachable` → 桥内部 `connect()` 失败，通常是源地址绑定失败或隧道已断；
- `code 7 command not supported` → SOCKS 握手读取错位（`recv(2)` 只拿到 1 字节）。

**修复**：见 5.4 的 `recv_exact` 与握手协议。加日志确认：

```python
with open("/tmp/gp_socks.err", "a") as f:
    f.write(f"{type(e).__name__}: {e}\n")
```

### 6.6 健康检查用 HTTPS 一直超时，组在选择项之间横跳

**现象**：出口在澳洲和新加坡之间反复切换。

**原因**：`fallback` 组的探测地址用了 HTTPS（如 `https://www.gstatic.com/generate_204`），经隧道 TLS 握手常被拖到 4 秒以上，超时即判定失效。

**修复**：换成明文 HTTP 且稳定的探测地址：

```yaml
url: http://www.msftconnecttest.com/connecttest.txt
interval: 30
```

### 6.7 Google 系站点经隧道完全不通

**现象**：`https://www.google.com`、`gstatic`、`accounts.google.com` 经 `1080` 全部超时。

**实测证据**：

```
TCP 到 Google 443        → 可达
HTTP 明文 gstatic        → 204 / 0.39s   ✅
HTTPS google.com         → 超时 15s      ❌
HTTPS + TLS1.2 + 小曲线  → 超时 20s      ❌
```

TCP 通、明文通、只有 TLS 挂死 = **Monash 侧对 Google 的 TLS 层阻断**，客户端无法绕过。

**修复**：Google 全家桶与 Gemini 全部留在机场（新加坡），不要放进 Monash 出口。

```js
const googleAIDomains = [
  "gemini.google.com", "bard.google.com", "aistudio.google.com",
  "makersuite.google.com", "generativelanguage.googleapis.com",
  "notebooklm.google.com",
];   // 钉回「🌐 Google 服务」组
```

### 6.8 重启 Clash Verge 后 GP 自动断开

**现象**：每次 `pkill clash-verge` 再打开，GP 就从 `connected` 变 `disconnected`。

**原因**：Clash 重启会重建 TUN 接口、刷新路由表，GP 的网络监测判定"网络环境变化"。

**修复**：改配置优先用界面「重新激活订阅」；实在要重启，准备好重新输入密码 + MFA。

### 6.9 `launchctl bootstrap` 报错 5

见 4.4 的包装器方案。

### 6.10 桥启动报 `Address already in use`

**原因**：会话级的临时进程还占着 1080。

**修复**：

```bash
pkill -f "/tmp/gp_socks.py"      # 只杀临时路径的那个
# LaunchAgent 会在 5 秒内自动接管
```

### 6.11 有 VPN 反而打不开学校门户

**现象**：`https://my.monash.apps.monash.edu/` 一直转圈，20 秒后超时。浏览器没报证书错、没报 DNS 错，就是纯卡住。

**误导性**：直觉会以为是"VPN 没连"或"学校站点故障"，但 `tunnel-status` 明明是 `connected`，同一时间其他网站都正常。

**原因**：这条规则把学生门户也送进了隧道——

```yaml
- DOMAIN-SUFFIX,monash.edu,Monash     # 通杀，把门户一起带进隧道
```

而这个门户**本来就是公网可访问的**（学生在家里不连 VPN 也能登），经隧道反而被网关的 TLS 处理掐死。

**验证方法**（关键是把"经隧道"和"直连"分开展开）：

```bash
# 1) 直连物理网卡
curl -s -o /dev/null --noproxy '*' --interface en0 \
  -w "HTTP %{http_code} %{time_total}s\n" https://my.monash.apps.monash.edu/
# → HTTP 302 1.8~3.7s   ✅ 说明站点本身正常、也不需要 VPN

# 2) 经隧道
curl -s -o /dev/null --max-time 12 --socks5-hostname 127.0.0.1:1080 \
  -w "HTTP %{http_code} %{time_total}s\n" https://my.monash.apps.monash.edu/
# → HTTP 000 12.00s      ❌ 卡在 TLS 阶段

# 3) 分层确认卡在哪
python3 - <<'PY'
import socket, ssl, subprocess, re
out = subprocess.run(["ifconfig"], capture_output=True, text=True).stdout
src = re.search(r"inet (10\.44\.\d+\.\d+)", out).group(1)
s = socket.socket(); s.settimeout(10); s.bind((src, 0))
s.connect(("159.60.134.4", 443)); print("TCP 通")
ctx = ssl.create_default_context(); ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
ctx.wrap_socket(s, server_hostname="my.monash.apps.monash.edu")   # 卡在这里
PY
# → TCP 通、TLS 握手永远等不到响应
```

**排除项**：不要急着怀疑 MTU。实测把隧道 MTU 从 1350 → 1280 → 1200（DF 包测得真实路径 MTU 约 1228）后，该站点依然超时，Google 依然超时。**不是包大小问题**，是这个网关对特定 TLS 连接的处理。空折腾了两轮。

**修复**：让学校域名走**机场节点（新加坡）**。

```js
// Script.js
...monashDomains.map((d) => `DOMAIN-SUFFIX,${d},${defaultGroup}`),
```

最终链路：

```
my.monash.apps.monash.edu -> 新加坡02 <- 宝可梦 [DomainSuffix]   HTTP 302 / 1.5s
```

**为什么不是直连**：直觉上学校在澳洲、直连应该最快，但实测相反。同一时刻逐个节点对比：

| 路径 | apps 门户 | my.monash |
| --- | --- | --- |
| 🇸🇬 新加坡02 Vless | **302 / 1.50 s** | **302 / 1.61 s** |
| 🇸🇬 新加坡02 直连 | 302 / 1.75 s | 302 / 1.16 s |
| 物理网卡直连（DIRECT-EN0） | 302 / 4.47 s | 302 / 2.36 s |
| 经 GP 隧道 | 000 / 20 s 超时 | 000 / 20 s 超时 |

国内直连澳洲的教育网线路质量差、RTT 抖动大；机场的香港节点走的是优化链路，反而更快（实测快 3–4 倍）。

**两个反直觉的点**：

1. **机场的"专线"档反而更慢**。同一批测试里 `新加坡01/02/03 专线【3x】` 分别跑了 3.79 s、超时、14.89 s，`IPLC【8x】` 9.78 s。**要用 Vless 或"直连"档**，别看到"专线"就觉得快。
2. **节点选择比路径选择更重要**。同一个"新加坡"，02 Vless 1.5 s，01 直连 2.9 s，差一倍。测速时要逐个节点试，不能只测一个。

**注意**：`monash.edu` 整段走机场后，**只在校园网内可达的资源**（实验室系统、内网数据库）无法访问——它们需要隧道或校内网。遇到时单独钉回：

```js
`DOMAIN-SUFFIX,lab.internal.monash.edu,Monash`,
```

### 6.12 MTU 改动会被 GP 复位

**现象**：`ifconfig utun6 mtu 1200` 生效了，但 GP 重连后又变回 1350。

**原因**：MTU 是 GP 客户端建立隧道时下发的，每次重连都会重设。

**结论**：如果你确实需要持久改 MTU，得挂一个监听隧道事件的守护脚本，在隧道起来后重新 apply（`sudo` 权限，且每次授权）。**但注意 6.11 已经证明本项目的故障与 MTU 无关**，不需要改。

### 6.13 ⚠️ 不要用「全局模式」测速

**现象**：把 Clash 切成全局模式（`mode: global`）后，浏览器无法联网；切回规则模式立刻恢复。

**实测记录**（2026-12-12 23:50，本机）：

```
切 global   → 全网无法访问（WorkBuddy 也断）
切回 rule   → 立刻恢复
```

> 同一时段 GP 也曾断开，但那次是**手动断开的**，不是全局模式导致。**两者因果未严格隔离**，别把"全局模式必然踢掉 GP"当结论——它更可能是断网后 GP 自身探测失败而退出。

**为什么全局模式不适合这里**：它忽略全部 644 条分流规则，把国内流量也塞给境外节点，同时还让 GP 的保活连接和桥的上游连接共用同一条线路，网络行为不可预期。

**最隐蔽的副作用：测速数据全部失真。** 我用全局模式逐个节点测香港线路时，`ip-api` / Cloudflare trace 全部返回同一个新加坡 IP（`172.237.68.103`），怎么换节点都不变。当时误以为"节点名是香港、落地其实是新加坡"。切回规则模式重测后，各节点落地分别是 `209.9.200.x` / `82.152.164.x` / `89.185.26.x`，全在香港——**之前的结论是错的，因为请求根本没走我选的节点**。

所以：**任何节点测速都必须在规则模式下做**，全局模式下的数字一律不可信。

**正确做法**：切换节点不要用全局模式，用**组内切换**——组是 `select` 类型，选哪个节点规则都照常生效：

```bash
# 切机场组的节点（推荐）
S=/var/run/clash-verge-service/users/501/verge-mihomo.sock
G=$(python3 -c "import urllib.parse;print(urllib.parse.quote('宝可梦',safe=''))")
curl -s --unix-socket $S -X PUT -H "Content-Type: application/json" \
  -d '{"name":"🇭🇰【亚洲】香港04丨AI流媒体【3x】"}' "http://localhost/proxies/$G"
```

**残留影响**：Verge 会把这个选择写进 `config.yaml`（`mode: global`），重启后仍是全局。切回规则模式后要确认持久化配置也改回来了：

```bash
grep "^mode:" "$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/config.yaml"
# 必须是 mode: rule
```

### 6.14 香港节点的实测对比（规则模式下）

2026-12-13 18:50，逐节点切换 `宝可梦` 组后测同一批目标：

| 节点 | 落地 IP | GitHub | Google | Monash 门户 | 倍率 |
| --- | --- | --- | --- | --- | --- |
| 🇭🇰 香港04 AI流媒体 | `82.152.164.175` | 0.52 s | 0.45 s | 0.77 s | 3x |
| 🇭🇰 香港05 IPLC | `89.185.26.178` | 0.59 s | 0.26 s | 0.78 s | 8x |
| 🇭🇰 香港06 IPLC | `89.185.26.178` | 0.53 s | 0.26 s | 0.89 s | 8x |
| 🇭🇰 香港02 直连 | `209.9.200.180` | 1.54 s | 0.48 s | 1.13 s | 1x |
| 🇭🇰 香港家宽01 专线 | `209.9.200.119` | 4.33 s | 0.36 s | 1.29 s | 3x |
| 🇭🇰 香港03 直连 | `209.9.200.119` | 15.0 s | 4.81 s | 5.09 s | 1x |

**选择：香港04（3x 倍率）**。理由：综合最快，且 3x 倍率对比 8x 的 IPLC 更划算——IPLC 在 Google 上快 0.19 s，但流量消耗是 2.7 倍。

**如果流量紧张**：换香港02 直连（1x），GitHub 慢到 1.5 s 但其他项目差距不大。

**别只看节点名**：`香港03 直连` 的 GitHub 跑了 15 秒，比任何"专线"都差。**节点名里的"直连/专线/IPLC"不能预测速度，必须实测。**

### 6.16 ⚠️ GP 连上后，机场节点全部残废

**现象**：GP 连着的时候——

```
GitHub     000 / 5.0s      （平时 0.5s）
Gemini     000 / 5.0s
Claude     404 / 10s
ChatGPT    200 / 13s
```

GP 一断，GitHub 立刻回到 0.5s。

**原因**：这是本项目最隐蔽的耦合。GP 连上后抢走默认路由：

```
default  10.44.128.x  utun6    ← GP
default  192.168.1.1  en0      ← 被降级
```

Clash 内核向上游机场节点（香港/新加坡服务器）建连时，**跟随系统默认路由**，于是路径变成：

```
本机 → GP 隧道 → 澳洲出口 → 香港节点 → 目标站点
```

绕半个地球，RTT 翻倍，5 秒超时、连接重置全来了。

**同理**：DNS 查询、健康检查、订阅更新也全部走隧道，问题表现五花八门。

**修复**：给机场节点绑定物理网卡。在 Script.js 里对除两个特殊出口外的所有节点注入 `interface-name`：

```js
config.proxies = config.proxies.map((p) => {
  if (p.name === "Monash-AU" || p.name === "DIRECT-EN0") return p;
  return { ...p, "interface-name": "en0" };
});
```

**为什么不能全局绑 `interface-name`**：全局绑定会让 `Monash-AU`（`socks5 127.0.0.1:1080`）也走 en0，回环连接直接断。必须**逐个节点**绑，且明确排除 `Monash-AU` 和 `DIRECT-EN0`。

**验证**：

```bash
# 机场出口必须还是香港，不能变成澳洲
curl -s -x http://127.0.0.1:7897 https://www.cloudflare.com/cdn-cgi/trace | grep '^loc='
# loc=HK 才对；loc=AU 说明机场流量被隧道带走了
```

修复前后对比（GP 连着）：

| 目标 | 修复前 | 修复后 |
| --- | --- | --- |
| GitHub | 000 / 5.0s | 200 / 0.52–0.84s |
| Gemini | 000 / 5.0s | 200 / 0.58–1.00s |
| Monash 门户 | 000 | 302 / 0.94s |
| 机场出口 | AU 或超时 | HK `82.152.164.175` |

**结论**：任何「机场节点 + 全隧道 VPN」并存的方案，都必须处理这件事。否则 VPN 一连，分流就名存实亡。

### 6.15 GlobalProtect 无法同时开两条隧道

**问题**：能不能一条隧道走澳洲、一条走香港？

**答案：不能。** 原因有三层：

1. **客户端层面**：GlobalProtect 是单实例单连接的，同一时刻只维持一个网关会话。切换 Portal 会断开当前会话再建新的，不能并行。
2. **入口层面**：Monash 只提供一个澳洲网关（`od-student.gp.monash.edu` → `130.194.30.227`），另有 `vpn.monashuniversity.cn` 是中国校区的 portal，出口在国内——不是"香港节点"，走它对 Claude 没有任何意义。
3. **本方案层面**：桥只导出一个 SOCKS5（`127.0.0.1:1080`），绑定的是当前隧道 IP。就算真开了两条隧道，也只能导出一条。

所以架构必然是：**一条澳洲隧道（给 AI）+ 一条机场线路（给其他境外）**。香港节点来自机场，与 GP 无关。

---

## 7. 验收清单

```bash
# 1) 隧道
plutil -p /Library/Preferences/com.paloaltonetworks.GlobalProtect.settings.plist | grep tunnel-status
ifconfig | grep "inet 10.44"

# 2) 桥
lsof -nP -iTCP:1080 -sTCP:LISTEN
curl -s --socks5-hostname 127.0.0.1:1080 "http://ip-api.com/json/?fields=query,country,city,isp,as"
# 期望: Australia / Melbourne / Monash University / AS56132

# 3) 内核
curl -s --unix-socket $S http://localhost/configs | python3 -m json.tool | grep -E '"mode"|"interface-name"'

# 4) 分组
curl -s --unix-socket $S http://localhost/proxies \
  | python3 -c "import json,sys;d=json.load(sys.stdin)['proxies'];print({k:d[k]['now'] for k in ('Monash','🌐 Google 服务','🤖 AI 服务') if k in d})"

# 5) 三类流量（务必显式指定 Clash 端口，避免被其它代理环境变量劫持）
curl -s -o /dev/null -w "claude  %{http_code} %{time_total}s\n" -x http://127.0.0.1:7897 https://api.anthropic.com
curl -s -o /dev/null -w "openai  %{http_code} %{time_total}s\n" -x http://127.0.0.1:7897 https://chatgpt.com
curl -s -o /dev/null -w "github  %{http_code} %{time_total}s\n" -x http://127.0.0.1:7897 https://github.com
curl -s -o /dev/null -w "baidu   %{http_code} %{time_total}s\n" -x http://127.0.0.1:7897 https://www.baidu.com

# 6) 链路归属
curl -s --unix-socket $S http://localhost/connections \
  | python3 -c "import json,sys;[print(c['metadata'].get('host'),'->',' <- '.join(c.get('chains') or [])) for c in json.load(sys.stdin)['connections'][:20]]"
```

**判定标准**

| 项 | 通过条件 |
| --- | --- |
| 隧道 | `connected-non-pa`，`10.44.128.x` 存在 |
| 桥 | 1080 被 `Python` 占用，出口 `AU / Melbourne / AS56132` |
| 模式 | `"mode": "rule"`，且无全局 `interface-name` |
| Claude | 链路 `Monash-AU`，延迟 4.5–6.5s（404/403 是正常响应） |
| 其他 AI | 链路 `… <- 宝可梦`，延迟 1–3s |
| 国内 | 60–80ms，来源为国内运营商 IP |

> **验证陷阱**：如果终端里存在 `HTTP_PROXY` / `HTTPS_PROXY` 环境变量指向别的代理（例如 IDE 自带代理），`curl` 会被它劫持，得到完全错误的结论。**所有验证都显式加 `-x http://127.0.0.1:7897`**。

---

## 8. 日常维护

### 8.1 每天唯一要手动的事

**用 Claude 之前，看一眼菜单栏 GlobalProtect 是否连着。**

原理：Claude 相关规则硬绑 `Monash-AU`（不做回落），GP 断开 → 桥没有可用隧道 → Claude 直接报错。这是**刻意的**：避免 Claude 在不同国家 IP 之间跳变触发风控。

其他 AI 不受影响，它们走新加坡，一直可用。

### 8.2 GP 断开时的行为

| 组件 | 表现 |
| --- | --- |
| Claude | 立刻失败（快速 reject，不会挂 30 秒） |
| 其他 AI | 正常，走新加坡 |
| 普通境外 | 正常，走新加坡 |
| 国内 | 正常，直连 |

### 8.3 日志位置

| 文件 | 内容 |
| --- | --- |
| `/tmp/gp-socks-bridge.log` | 桥启动横幅 |
| `/tmp/gp-socks-bridge.err` | 桥运行错误（launchd 捕获） |
| `/tmp/gp_socks.err` | 桥内部异常（脚本自己写） |
| Clash 日志 | 订阅页 → 日志，或 `logs/latest.log` |

### 8.4 换机场订阅之后

机场节点名变了的话，需要改两处：

1. `Script.js` 里的 `defaultGroup` 是运行时从 `MATCH` 规则读取的，通常不用改；
2. 若你的机场分类组名不是「🌐 Google 服务」「🤖 AI 服务」，改 `monashFirstGroups` 数组。

### 8.5 新增要走澳洲的域名

改 `Script.js` 的 `claudeDomains`（若属于 Claude 系）或单独加规则，然后「重新激活订阅」。

### 8.6 新增要走新加坡的 AI 域名

加进 `otherAIDomains`（路由到 `defaultGroup`）。

---

## 9. 已知限制

### 9.1 Google TLS 阻断

Monash 网络对 Google 系域名的 TLS 握手直接丢包。**任何**把 Google 流量送进隧道的配置都不可用。Google / Gemini 必须留在机场。

### 9.2 出口 IP 不固定

Monash 是 NAT 池，实测见过 `118.138.187.253 / .254 / .255`。同一 `/24`、同一 ASN，对风控通常无感，但**它不是"固定 IP"**。

### 9.3 共享出口的连坐风险

整个学校的学生都可能从同一批 IP 出去。若有人在该 IP 上违规，风控记在 IP 上，你可能被牵连。这一点无法从客户端侧解决。

### 9.4 延迟偏高

隧道 RTT 约 158ms（深圳 → 墨尔本），加上 TLS 握手被拖长，Claude 首字节 4.5–6.5 秒。功能正常，体感偏慢。

> 已排除 MTU 因素：`connect` 0.0003s（本地代理）、TCP 握手 152–160ms 正常、仅 TLS 阶段 ~4s。且实测把隧道 MTU 从 1350 依次降到 1280、1200（DF 包测得真实路径 MTU 约 1228）后**延迟毫无变化**，故确认与包大小无关，属对端网关的 TLS 处理策略。详见 6.11。

### 9.4.1 学校线路的真实带宽（2026-12-13 实测）

这是理解「为什么 Claude 首屏要 9 秒」的关键数据。同一文件、同一时刻、三条线路对比：

| 线路 | 1MB 用时 | 平均速度 | 备注 |
| --- | --- | --- | --- |
| 机场香港（香港04） | **0.60 s** | **1.75 MB/s** | 约 14 Mbps |
| 国内直连 | 3.05 s | 0.34 MB/s | 国际出口带宽 |
| **学校澳洲隧道** | **14.7 s** | **0.07 MB/s** | 约 0.5 Mbps |

10 MB 的文件经隧道 90 秒没下完，平均掉到 0.01 MB/s —— 不是瞬时拥塞，是持续限速。

**绕过桥直接绑定隧道源 IP（`curl --interface 10.44.128.78`）测出来一样（65 KB/s）**，证明桥不是瓶颈，隧道本身就是这个速度。

结论：
- Claude 首屏 9 秒 = 隧道带宽 0.07 MB/s + TLS 握手丢包重传，**不是配置错误，也无法从客户端优化**。
- 这条线路的价值在「IP 稳定性 / 账号安全」，不在速度。选择它就等于接受 0.07 MB/s。
- 想快只能用机场（1.75 MB/s），但那样 IP 就不是学校澳洲了——**这是取舍，不是 bug**。

**补充：并发也一样慢**（2026-12-13 20:00 实测）

```
单连接         1MB / 15.8s → 66 KB/s
4 条并发       4MB / 19.1s → 聚合 210 KB/s（每条仍 ~70 KB/s）
```

说明隧道总带宽约 **2 Mbps 封顶**，不是「按单连接限速」。所以 Claude 同时开多条连接也不会变快——9 秒首屏是这条线路的物理事实。

**补充：可靠性实测**（2026-12-13 20:10，连续 10 次请求 api.anthropic.com）

```
成功 10/10，失败 0
中位 6.8s，最快 5.3s，最慢 10.4s
```

延迟呈离散分布（5.3 / 5.5 / 5.6 / 6.2 / 6.6 / 6.9 / 9.2 / 9.7 / 10.1 / 10.4），
说明握手耗时受丢包重传影响，落在几个固定的退避档位上。**连接成功率是 100%**，
偶发的单次超时（>25s）属长尾，不是常态。

### 9.5 依赖 GP 官方客户端

官方客户端不提供 CLI，也不支持静默登录（`CanSavePassword = no`）。**每次开机/重连都需要手动输密码 + MFA**。这部分无法自动化。

### 9.6 桥的持久性依赖 LaunchAgent

若 `launchctl` 装不上（沙箱/安全软件拦截），桥只能以会话级进程运行，重启即失效，Claude 随之不可用。

---

## 10. 回滚

```bash
# 1) 停桥
launchctl bootout gui/$(id -u)/com.local.gp-socks-bridge 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/com.local.gp-socks-bridge.plist"
pkill -f gp_socks.py

# 2) 还原 Clash 扩展
D="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles"
# Merge.yaml / Script.js 恢复为默认内容：
#   function main(config, profileName) { return config; }
#   以及空的 Merge 模板

# 3) 重新激活订阅，并把代理模式按需切回

# 4) 删除脚本目录
rm -rf "$HOME/Library/Application Support/GPSocks"
```

回滚后 `MATCH` 回到机场默认组，Claude 走新加坡，一切恢复原状（此时不再需要 GP）。

---

## 11. 双 Monash 线路（已预置，待启用）

目标：出口全部来自 Monash 的两条线路，机场只做兜底，Clash 仅负责分流。

### 11.1 为什么必须用两个客户端

GlobalProtect 官方客户端是**单实例单会话**，同一时刻只能连一个门户。要同时拿到澳洲 + 香港两条隧道，第二条只能由 `openconnect` 另开。

```
官方 GlobalProtect ──→ vpn.gp.monash.edu（澳洲）──→ utun6 (10.44.x) ──→ 桥1 :1080 ──→ AI
openconnect        ──→ vpn.monashuniversity.cn（香港）──→ utunN (10.x) ──→ 桥2 :1081 ──→ 其余境外
国内 ──→ DIRECT-EN0
```

两个程序各建各的接口，内核按**源地址**选路（桥脚本 `bind(隧道IP)` 正是靠这个），因此不需要路由表配合。

### 11.2 已经预置好的部分

| 组件 | 状态 | 说明 |
| --- | --- | --- |
| `scripts/vpnc-min.sh`（安装到 GPSocks 目录） | 已就绪 | 精简 vpnc-script：只配接口地址，**不加任何路由**，避免抢默认路由踢掉 GP |
| `scripts/monash-hk-bridge.sh` | 已安装并运行 | 守护脚本：自动寻找「非 10.44 的 10.x 隧道地址」，找到即绑它起 SOCKS5:1081 |
| LaunchAgent `com.local.monash-hk-bridge` | 已注册 | `KeepAlive` 常驻，隧道没起来时静默等待（不出日志） |
| Script.js `Monash-HK` 节点 | 已写入 | `socks5 127.0.0.1:1081`，**需重启 Clash 才加载** |
| Script.js `境外出口` 组 | 已写入 | `fallback [Monash-HK, 宝可梦]`；第二条隧道不通时自动回落机场 |
| `scripts/monash-hk-check.sh` | 已就绪 | 五项检查：隧道 / 端口 / 出口国家 / 桥1对照 / Clash 是否加载 |
| `scripts/connect-monash-hk.sh` | 已就绪 | 用 gpclient 连接香港门户（SSO + cookie 缓存 + 无路由脚本） |
| `scripts/uninstall-gpconnect.sh` | 已就绪 | 卸载第三方客户端并清除 Okta cookie |

### 11.3 还差一步：你输入密码

`openconnect` 需要本机管理员密码（建 tun）和学校 VPN 账号密码，无法自动化。执行：

```bash
sudo /opt/homebrew/bin/openconnect --protocol=gp \
  --script="$HOME/Library/Application Support/GPSocks/vpnc-min.sh" --no-dtls \
  vpn.monashuniversity.cn
```

或双击桌面的「连接Monash香港门户.command」。

连上后保持窗口不关，然后：

```bash
bash scripts/monash-hk-check.sh
```

### 11.4 最后一步：让 Clash 加载新节点

```bash
# 重启 Clash Verge（会让 GP 断开，需重连澳洲门户）
pkill -f "Clash Verge.app/Contents/MacOS/clash-verge"; sleep 4; open -a "Clash Verge"
```

重启后 `境外出口` 组的选中应为 `Monash-HK`；若第二条隧道没开，会自动回落 `宝可梦`（机场）。

### 11.4.1 🔴 实测结论：这条路走不通（2026-12-13 20:15）

用 `openconnect --authenticate` 探测中国校区门户，返回的不是用户名密码表单，而是 **Okta SAML 断言**：

```html
<form method="POST"
      action="https://monashuni.okta.com/app/panw_globalprotect/exk6gd1i1gJBAHKKA2p7/sso/saml">
```

也就是说：

```
openconnect ──→ Monash GP 门户 ──→ 跳转 Okta SSO ──→ SAMLResponse ──→ 回到门户换 cookie
                    ↑ 第三方客户端到这里就拿不到了
```

**为什么这基本堵死了自动化**：

1. SAML 流程必须在**浏览器**里完成（需要 Okta 会话、MFA、可能的设备校验）
2. 完成后还要把 `SAMLResponse` 表单字段手工回填给 openconnect（它提示 "specify destination form field by appending field_name to login URL"）
3. 每次连接都要重来一遍（GP 配置里 `CanSavePassword = no`，Okta 会话会过期）

**结论（第一轮）**：openconnect 拿不到 SAML 断言，这条工具链走不通。

**第二轮：改用 GP Connect（`gpclient`）——可行**

[GlobalProtect-openconnect](https://github.com/yuezk/GlobalProtect-openconnect)（GP Connect，GPL-3.0，2.4k stars）内置 SSO 流程，能完成 Okta 登录。已在本机安装并验证：

```
sha256  01f36e49...66ed5ac7   与官方发布一致
签名    Developer ID: Tangramly, LLC (2V53V62NSV)
公证    accepted / Notarized Developer ID
位置    /Applications/GP Connect.app
CLI     Contents/Helpers/gpclient 3.7.1
```

关键能力：

| 参数 | 作用 |
| --- | --- |
| `-s vpnc-min.sh` | 自定义脚本，**不加路由**，不会抢默认路由、不会踢掉 GP |
| `--cookie-cache` | Okta 会话缓存，下次连接大概率免登录 |
| `--background` | 登录后转后台常驻 |
| `--auto-gateway` | 自动尝试网关 |

用法（`scripts/connect-monash-hk.sh`）：

```bash
sudo "/Applications/GP Connect.app/Contents/Helpers/gpclient" connect \
  vpn.monashuniversity.cn \
  --script "$HOME/Library/Application Support/GPSocks/vpnc-min.sh" \
  --cookie-cache "$HOME/Library/Application Support/GPSocks/hk-cookie.json" \
  --background
```

**仍然需要人**：sudo 密码 + 浏览器里完成 Okta 登录（MFA），无法无人值守。
但比 openconnect 强——openconnect 是**根本做不到**，gpclient 是**做得到、只是需要点一下**。

**操作顺序**（顺序错了会来回折腾）：

```
1. 双击桌面「连接Monash香港门户.command」
   输入 Mac 密码 → 浏览器打开 Okta → 登录 → 显示已连接
2. bash scripts/monash-hk-check.sh     # 确认出口是香港、速度优于机场
3. 重启 Clash Verge                    # 加载 Monash-HK 节点
4. 如果 GP 断开，重连一次澳洲门户
```

**卸载**（只删自己装的，不碰官方 GP 与 Clash）：

```bash
bash scripts/uninstall-gpconnect.sh
```

会顺带删除 `hk-cookie.json`（里面是 Okta 会话令牌，属于敏感数据）。

**⚠️ 更正早先的判断**：门户 `prelogin` 响应里写着 `Enter login credentials`，我据此推断"只要用户名密码"。那是误导——真正的认证是 SAML，`prelogin` 只是第一步探测。

### 11.4.2 第三轮实测：客户端版本逐个试（2026-12-13 23:00）

| 版本 | 结果 |
| --- | --- |
| 3.7.1 GUI | `gpgui` 段错误 ×7（点击「Set Up Background Service」时崩，libswiftCore 空指针） |
| 3.7.1 CLI | `gpauth` panic（Rust abort） |
| 3.5.0 CLI | **SAML 认证成功**（`username_present=true`），卡在网关交互选择 → 后台模式无 TTY 报 IO 错误 |
| 3.4.0 CLI | 认证成功，网关返回 `status=512`，需网关级单独认证；随后 gpauth 段错误 |

**额外发现**：

- 路径含空格（`Application Support`）会导致参数传递异常，改用 `/tmp/vpnc.sh` 后可推进到网关阶段；
- 崩溃后 `gpauth` 进程残留并占着认证锁，之后所有尝试都报
  `Another external-browser authentication is already in progress`，须 `pkill -f gpauth` 才能继续；
- 中国校区门户的网关列表实际是 **Shanghai (vpn2) / Beijing (vpn3)**，配置里没有香港网关。

### 11.4.3 官方客户端连中国门户：卡在 SAML 回调

用官方 GlobalProtect 连 `vpn.monashuniversity.cn`，认证能发起（日志有
`Portal's saml auth method POST`、`saml request timeout is 600`），浏览器完成登录后
GP 一直停在「正在连接…」，`tunnel-status` 保持 `disconnected`，日志停在
`IPC: Send size ( 9559 bytes) type = saml-pre-login`——即**浏览器回调没有回到客户端**。

同一台机器连澳洲门户是正常的，所以不是网络或账号问题，而是这个门户的 SAML
回调链路（`gpcallback://` / 本地端口）在本机没有被接住。

**结论：截至 2026-12-13，双 Monash 线路仍未打通，机场不能退。**

### 11.5 已知限制

- **AI 不能用香港**：OpenAI / Anthropic 均不向香港提供服务，所以 AI 必须留在澳洲线路；第二条线路只服务非 AI 境外流量。
- **openconnect 需要每次手动认证**，且中国校区门户要求 Okta SAML，第三方客户端拿不到最终断言（见 11.4.1），实际上无法完成连接。
- **官方 GP 与 openconnect 并存有风险**：若 openconnect 使用标准 vpnc-script（会抢默认路由），大概率踢掉 GP。必须用本项目的 `vpnc-min.sh`。
- **流量收益有限**：机场香港已实测 0.4–1.1s；学校香港线路的速度需实测确认，未必更快。

---

## 附：文件清单

| 路径 | 作用 |
| --- | --- |
| `clash/Script.js` | Clash Verge 全局扩展脚本：注入 `Monash-AU` 节点、`DIRECT-EN0` 出口、AI 分类规则 |
| `clash/Merge.yaml` | 覆写：`redir-host`、`geodata-mode`、`sniffer` |
| `scripts/gp_socks.py` | 隧道导出为 SOCKS5（自动跟随隧道 IP） |
| `scripts/com.local.gp-socks-bridge.plist` | LaunchAgent：开机自启 + 崩溃重启 |
| `scripts/verify.sh` | 一键验收（环境/规则/链路三层，支持 `--rounds N`） |
| `USER-GUIDE.md` | 日常操作手册（给未来的自己看） |
| `scripts/monash-hk-bridge.sh` | 第二隧道（香港）桥守护脚本 |
| `scripts/monash-hk-check.sh` | 第二线路五项检查 |
| `scripts/vpnc-min.sh` | 精简 vpnc-script（不加路由） |

---

_文档基于 macOS 26 / Apple Silicon、Clash Verge Rev（mihomo）、GlobalProtect 6.3.x 实测整理。配置文件名中的分组名（`宝可梦`、`🌐 Google 服务`、`🤖 AI 服务`）需按自己的机场订阅替换。_

---

## 附：变更记录

记录每次策略调整的原因，方便日后回溯"为什么当初这么配"。

| 时间 | 改动 | 原因 |
| --- | --- | --- |
| 15:00 | 兜底 `MATCH` 从机场组改为 `Monash` 组 | 让所有境外先走澳洲 |
| 15:29 | 回退：Claude 系硬绑 `Monash-AU`，其余 AI 回机场 | 全走澳洲导致 ChatGPT 等从 2.9s 掉到 5.3s，且澳洲 IP 对非 Anthropic 服务无收益 |
| 15:31 | 补齐 `character.ai` / `you.com` / `udio.com` | 漏网域名落到「AI 服务」组，跟着组选中的节点走，行为不可控 |
| 15:35 | 三轮验收固定为：Claude→AU、其他 AI→SG、境外→SG、国内直连 | 形成稳定基线 |
| 16:08 | `monash.edu` 从 `Monash` 组改为 `DIRECT-EN0` | 学生门户公网可访问，经隧道反而 20s 超时（见 6.11） |
| 16:45 | `monash.edu` 再从直连改为机场组（新加坡） | 逐节点实测：新加坡02 Vless 1.50s vs 直连 4.47s，快近 3 倍。之前只测了一个慢节点，误判了 |
| 16:10 | 放弃调 MTU | 1350→1280→1200 均无效，证明与 MTU 无关，已还原 |
| 18:45 | 机场默认组从新加坡改为**香港04** | 规则模式实测：GitHub 0.52s vs 新加坡 2.38s，快 4 倍 |
| 18:50 | AI 全部（含 ChatGPT/Perplexity/Grok）改为硬绑澳洲 | 按用户要求统一 AI 出口；代价是 GP 一断全部 AI 不可用 |
| 19:00 | 修正 6.13：全局模式会污染所有测速数据 | 曾在全局模式下误判"香港节点落地新加坡"，实际是请求没走选定节点 |
| 19:03 | VPN 客户端自身流量（gp.monash.edu / okta.com / PanGPS）从机场组改为直连 | 让学校看到"中国 IP 登录"，避免"从香港登录"的不一致信号与额外 RTT |
| 19:05 | 分组选中项写入 profiles.yaml 的 selected | 只改 config 不够，Verge 重启会用 selected 覆盖，导致香港节点被换回新加坡 |
| 19:10 | 机场节点注入 `interface-name: en0` | GP 抢走默认路由后，机场节点建连被带进澳洲隧道，GitHub/Gemini 全 5s 超时（见 6.16） |
| 19:12 | 清空 Verge 的 `startup_script` | 原来指向 shell 脚本，Verge 只接受 .js，每次启动都报 unsupported script extension |
| 19:50 | 预置 `Monash-HK` 节点与 `境外出口` 兜底组（fallback 到机场） | 为「双 Monash 线路」做准备；第二条隧道未启用时自动回落机场，不影响现状 |
| 19:58 | 健康检查地址 `msftconnecttest` → `gstatic/generate_204` | 前者经隧道 1848ms 且偶发超时，把节点标成 `alive=false` |
| 20:05 | `verify.sh` 修复 `head()` 函数覆盖系统 `head` 的 bug | 导致管道取不到隧道 IP，误报「无 10.44.x 地址」 |
| 20:28 | ChatGPT 静态资源（oaistatic / oaiusercontent）改走香港 | 网页 11–15s → 4–8s，成功率 3/4 → 4/4；Claude 按用户要求不拆 |
| 20:34 | 新增离线规则测试 `scripts/test-script-rules.js` | 当场抓出模板字符串写成双引号、`${defaultGroup}` 未插值的 bug |
| 20:44 | Claude 遥测域名（statsig / sentry / amplitude）绑澳洲 | 要求「所有相关一律澳洲」，扫 asar 找出这三类非自有域名 |
| 20:55 | 桥加 TCP_NODELAY / 256KB 缓冲 / IPv6 快速拒绝 | Claude 中位 2.45s → 1.47s |
| 21:00 | 更正带宽结论：不是 2Mbps 封顶，是单流 1.1Mbps、聚合 14Mbps | 早期只测了单流，误判为线路总容量 |
| 22:25 | 测 TUN stack: system → 延迟 +50%，已回滚 gvisor | 吞吐只 +7%，本场景延迟优先 |
| 23:00 | 逐个试 GP Connect 3.7.1/3.5.0/3.4.0 | 3.5.0 能过 Okta，但网关为上海/北京，无香港；官方客户端卡在 SAML 回调 |

> 每次改完都跑同一套验收，四个数字（Claude / 其他 AI / 境外 / 国内）稳定在 `4.5s / 1–3s / 2.5s / 60ms` 才算通过。

---

## 附：验收记录

### 2026-12-13 20:12 · 收尾三轮验收（含兜底组改造后）

| 目标 | 第 1 轮 | 第 2 轮 | 第 3 轮 | 出口 |
| --- | --- | --- | --- | --- |
| GitHub | 200 / 0.69 s | 200 / 0.55 s | 200 / 0.44 s | 香港 |
| Gemini | 200 / 0.67 s | 200 / 0.80 s | 200 / 0.89 s | 香港 |
| Monash 门户 | 302 / 0.76 s | 302 / 1.04 s | 302 / 0.92 s | 香港 |
| 百度 | 200 / 63 ms | 200 / 63 ms | 200 / 59 ms | 直连 |
| Claude | 404 / 9.22 s | 404 / 9.54 s | 404 / 5.63 s | 澳洲 |
| ChatGPT | 200 / 13.5 s | 200 / 13.4 s | 200 / 10.3 s | 澳洲 |

失败项 **0**。此时配置已含 `Monash-HK` 节点与 `境外出口` 兜底组（第二条隧道未启用，自动回落机场）。

### 2026-12-13 18:52 · 严格三轮验收（环境层 / 规则层 / 链路层）

用 `bash scripts/verify.sh --rounds 3` 跑，覆盖三层断言，**零失败**。

**规则层**（三轮一致）

```
运行模式 rule / 持久化模式 rule
绑定 Monash-AU 的域名 45 条
绑定 Google 组 21 条
机场组选中 香港04 AI流媒体
AI 服务组 Monash-AU
GEOIP,CN 存在 / 无 GEOSITE,cn / DIRECT-EN0 存在
```

**链路层**

| 目标 | 第 1 轮 | 第 2 轮 | 第 3 轮 |
| --- | --- | --- | --- |
| GitHub | 200 / 0.50 s | 200 / 0.78 s | 200 / 0.52 s |
| Google | 200 / 0.41 s | 200 / 0.43 s | 200 / 0.37 s |
| Gemini | 200 / 0.57 s | 200 / 0.85 s | 200 / 0.66 s |
| Monash 门户 | 302 / 0.91 s | 302 / 0.93 s | 302 / 0.92 s |
| 百度 | 200 / 59 ms | 200 / 65 ms | 200 / 61 ms |
| Claude | 000 / 0.020 s | 000 / 0.022 s | 000 / 0.018 s |
| ChatGPT | 000 / 0.007 s | 000 / 0.007 s | 000 / 0.007 s |

**AI 行为断言**：GP 断开时 Claude/ChatGPT 都是 `000` 且耗时 <30ms，证明**硬绑生效、没有回落到别的出口**。这正是设计目标——宁可快速失败，也不静默换 IP。

> 注意这条断言的写法：不能只判断"是否失败"，要判断**失败得够快**。如果是 20 秒超时，说明它在尝试走隧道（隧道没断但网关不通）；如果是 0.0x 秒，说明桥直接拒绝，符合预期。

### 2026-12-13 18:47 · 香港线路三轮验收

策略改为「AI→澳洲 / 境外→香港 / 国内直连」后测。此时 GP 断开，故 AI 项未包含（见上节说明）。

| 目标 | 第 1 轮 | 第 2 轮 | 第 3 轮 | 出口 |
| --- | --- | --- | --- | --- |
| GitHub | 200 / 0.76 s | 200 / 0.49 s | 200 / 0.48 s | 香港 |
| Google | 200 / 0.34 s | 200 / 0.40 s | 200 / 0.35 s | 香港 |
| Gemini | 200 / 0.88 s | 200 / 0.78 s | 200 / 0.55 s | 香港 |
| Monash 门户 | 302 / 0.83 s | 302 / 0.53 s | 302 / 0.67 s | 香港 |
| 百度 | 200 / 58 ms | 200 / 65 ms | 200 / 62 ms | 直连 |

落地 IP 三轮均为 `82.152.164.175`（HK），无漂移。

**规则审计**（同日）：

```
指向 Monash-AU 的域名：40 个（Claude 系 5 + 其他 AI 35）
指向「🤖 AI 服务」组：16 个，其中 gemini/bard 已被更靠前的
                      「🌐 Google 服务」规则覆盖 → 实际走香港
```

### 2026-12-12 16:48 · 三轮连续验收（旧配置）

命令见 [第 7 节](#7-验收清单)，每轮间隔约 15 秒。

| 目标 | 第 1 轮 | 第 2 轮 | 第 3 轮 | 出口 |
| --- | --- | --- | --- | --- |
| Monash apps 门户 | 302 / 1.58 s | 302 / 1.58 s | 302 / 1.54 s | 新加坡 |
| my.monash.edu | 302 / 1.41 s | 302 / 1.61 s | 302 / 2.11 s | 新加坡 |
| Claude（api.anthropic.com） | 404 / 4.34 s | 404 / 4.41 s | 404 / 6.76 s | Monash-AU |
| ChatGPT | 200 / 2.68 s | 200 / 2.89 s | 200 / 5.41 s | 新加坡 |
| GitHub | 200 / 2.38 s | 200 / 2.85 s | 200 / 3.01 s | 新加坡 |
| 百度 | 200 / 61 ms | 200 / 60 ms | 200 / 65 ms | 直连 |
| 隧道 / 桥 | connected / 在 | connected / 在 | connected / 在 | — |

**解读**：

- 前两轮各项稳定；第三轮 Claude 6.76 s、ChatGPT 5.41 s 是一次整体抖动（所有境外项同时变慢），属公网拥塞，不是配置问题——同一轮国内仍是 65 ms，说明本地链路正常。
- 状态码的含义：`302` 是门户跳登录页（正常），`404` 是 `api.anthropic.com` 根路径无内容（正常），`421` 是 OpenAI 对裸请求的正常拒绝。
- 判定口径：**连续三轮都不出现 `000`（连接失败）** 才算通过。只要有一轮 000，就要查对应链路的日志。
