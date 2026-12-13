# 使用手册（给未来的自己）

> 这份文档不讲原理，只讲**怎么做**。原理和排错看 README。

## 🚀 开机后 30 秒

```
① 点菜单栏 GlobalProtect → 点「连接」
② 输密码 + 手机验证码
③ 看到「已连接」→ 打开 Claude
```

**只有这一件要你做的事。** Clash、桥、分流规则都是开机自启的。

---

---

## 每天要做的事

### 用 AI 之前

```
① 看菜单栏 → GlobalProtect 图标显示「已连接」
② 没连 → 点它 → 输入密码 + 验证码 → 等 30 秒
③ 打开 Claude / ChatGPT 用
```

**就这一步。** 连的是 `vpn.gp.monash.edu`（澳洲），不是带 `.cn` 那个。

连上后桥会在 5 秒内自动跟上，不用重启任何东西。

### 不用 AI 的时候

**什么都不用管。** 断不断 GP 都行：

- 连着：AI 可用，其他网站走香港（不受影响）
- 断开：AI 报错（0.01 秒内），其他网站照常

### 重启电脑之后

GP 需要手动登录一次（学校端不支持保存密码，无解）。其他全自动：桥、Clash、规则都会自己起来。

---

## 四件不要做的事

| 别做 | 后果 |
| --- | --- |
| ❌ 切「全局模式」 | 644 条规则失效，国内流量绕道，可能断网，且测速数据全部失真 |
| ❌ 手动点选 Clash 节点 | 出口跑偏（例如变回新加坡），与规则不匹配 |
| ❌ 退出 Clash Verge | 没有分流，所有流量走默认路由 |
| ❌ GP 断着用 Claude | 立刻报错。这不是 bug——宁可失败也不偷偷换 IP |

---

## 出问题怎么查

```bash
bash ~/WorkBuddy/2026-12-11-03-19-03/gh-repo/scripts/verify.sh
```

它分三层告诉你哪里坏了：

| 层 | 红了说明 |
| --- | --- |
| 环境层 | GP 没连 / 桥挂了 / Clash 没开 / 模式不是 rule |
| 规则层 | 配置被覆盖了（多半是切过全局，或者 Verge 重启把分组打回默认） |
| 链路层 | 具体哪个站不通，连同延迟和出口地一起列出来 |

看到 `✗` 就把整段输出发给 AI 助手。

---

## 能接受的和不能接受的

### 正常现象（不用管）

| 现象 | 原因 |
| --- | --- |
| Claude 首屏 9–10 秒 | 学校线路带宽只有 0.07 MB/s，物理上限 |
| Claude 偶尔 25 秒超时 | 同上，带宽低 + 丢包重传 |
| ChatGPT 8–15 秒 | 同上，它也在澳洲线上 |
| GP 每天要重登一次 | 学校端 `CanSavePassword = no` |

### 真正的故障

| 现象 | 先查 |
| --- | --- |
| 所有网站都打不开 | Clash 是否在运行、模式是否 rule |
| 国内网站变慢 | 是否误切了全局模式 |
| Claude 完全连不上但 GP 显示已连接 | 桥是否在跑：`lsof -nP -iTCP:1080 -sTCP:LISTEN` |
| 出口不是香港/澳洲 | 是否手动点过节点 |
| **GP 永远停在「正在检索门户配置…」，点连接没反应** | **PanGPS 僵尸态。桥里的自愈线程会自动处理**；<br>想立刻恢复：`pkill -9 -f GlobalProtect.app/Contents/Resources/PanGPS`（3 秒内自动重连，不需要密码） |
| **认证成功了但隧道不建立** | 是否装了 `GP Connect.app`，它会抢 `globalprotectcallback:` 回调。<br>看 Safari 弹窗写的是 "GlobalProtect"（正常）还是 "GP Connect Login"（被抢）。<br>修复见 README「根因二」 |

---

## 两条线路的分工

```
Claude / Anthropic 全系        → 学校澳洲（必须，防封号）
ChatGPT / OpenAI / Perplexity  → 学校澳洲（香港不可用）
Gemini / Google 系             → 香港（0.4–0.9s）
其他境外                        → 香港（0.5–1.1s）
国内                            → 直连（60ms）
```

**为什么 AI 不能走香港**：OpenAI 和 Anthropic 都不向香港提供服务，不是速度问题是能否用的问题。

---

## 换机场订阅之后

告诉我一声，需要同步两处，否则香港会变回新加坡：

1. `Script.js` 里「香港节点排第一」的关键词（现在匹配 `香港04丨AI流媒体`）
2. `profiles.yaml` 的 `selected:` 列表

---

## 可选：启用第二条 Monash 线路（想退掉机场）

现在**没启用**。启用后非 AI 境外流量改走学校线路，不消耗机场流量。

### 为什么需要第三方客户端

中国校区门户用 **Okta SAML** 认证，openconnect 拿不到断言；官方 GP 客户端虽然能连，但一次只能连一个门户。所以第二条隧道用 [GP Connect](https://github.com/yuezk/GlobalProtect-openconnect)（已安装、苹果公证、sha256 已核对）。

### 一条命令搞定（2026-12-14 版）

```bash
bash ~/WorkBuddy/2026-12-11-03-19-03/gh-repo/scripts/connect-monash-hk.sh
```

它会：

1. 起本地认证端点，**用 Safari 打开**（不要用内嵌窗口——`gpauth` 在 macOS 14.6 上必崩）
2. 你输入**一次学校密码 + MFA**（这一步无法自动化，见下）
3. 建隧道 → 自动拉起 1081 桥
4. **实测出口 IP 归属 + 能否访问 Google/GitHub**
5. 直接告诉你「能不能退机场」

### 为什么密码这一步省不掉

中国门户的 Okta 应用是 `panw_globalprotect`，登录策略**强制「密码 + MFA」**。
澳洲门户用的 `monashuni_byodglobalprotectvpn_1` 才是「session 有效时直接推 MFA」。
实测：即使 Safari 里 Okta 会话完全有效，访问 `panw_globalprotect` 也会被要求密码。

### ⚠️ 退机场前必须先看实测结果

中国门户 `region = CN`，服务器 IP `120.76.194.101` 在**中国大陆（阿里云）**。
它的网关出口**很可能在中国大陆而不是香港**。如果出口在国内：

- Google / GitHub 等被墙站点**访问不了**
- 机场香港节点**不能退**

**判定标准**：

- `country=HK` **且** Google/GitHub 均 200 → 可以退机场
- `country=CN` **或** Google 不通 → 机场必须保留

在脚本打印出明确结论之前，**不要退机场**。

### 卸载

```bash
bash ~/WorkBuddy/2026-12-11-03-19-03/gh-repo/scripts/uninstall-gpconnect.sh
```

会删除 app 和 `hk-cookie.json`（Okta 会话令牌，敏感），不碰官方 GP 和 Clash。
**注意**：如果只想让官方 GP 正常收认证回调而不卸载软件，用 README「根因二」里的
`lsregister -u` 注销方案。

---

## 一句话记住

**用 AI 之前，确认 GP 亮着。** 其他都是自动的。
