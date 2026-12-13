// ─────────────────────────────────────────────────────────────
// Clash Verge 全局扩展脚本
//
// 策略（2026-12-12 定稿）：
//   Claude / Anthropic 全系  → Monash-AU（学校 VPN 澳洲出口，IP 稳定、不回退）
//   其他 AI / Google / 境外站 → 机场节点（新加坡，保速度）
//   中国大陆                  → DIRECT-EN0（物理网卡直连）
//   Monash 门户 / Okta        → DIRECT-EN0（公网可达，走隧道反而超时）
//
// 三个必须同时成立的前提：
//   1. 官方 GlobalProtect 连着，才有 10.44.x 隧道地址
//   2. gp_socks.py 把隧道导出为 socks5 127.0.0.1:1080
//   3. 本脚本的 DIRECT-EN0 出口 + Merge 里的 sniffer / redir-host 生效
//
// 改动前务必读：README 6.11（门户超时的排查）与 5.8（为什么不能全局绑 interface-name）
// ─────────────────────────────────────────────────────────────
// 原默认模板备份: function main(config, profileName) { return config; }
function main(config, profileName) {
  config.proxies = (config.proxies || []).filter((p) => p.name !== "Monash-AU");
  config.proxies.push({
    name: "Monash-AU",
    type: "socks5",
    server: "127.0.0.1",
    port: 1080,
    udp: false,
  });

  // ── 机场节点强制从物理网卡 en0 出去（2026-12-13 修）──
  // GP 连上后会抢走默认路由（default → utun6）。Clash 内核向上游机场节点建连时
  // 会跟随系统路由，于是机场流量变成「本机 → 澳洲隧道 → 香港节点」，直接残废
  // （实测 GitHub 5.0s 超时、Gemini 11s、部分请求 000）。
  // 给除 Monash-AU / DIRECT-EN0 以外的所有节点绑定 interface-name: en0 即可。
  // 注意：不能全局绑 interface-name，否则 127.0.0.1:1080 回环会被带偏（见 README 5.8）。
  config.proxies = config.proxies.map((p) => {
    if (p.name === "Monash-AU" || p.name === "DIRECT-EN0") return p;
    return { ...p, "interface-name": "en0" };
  });

  // ── 第二条 Monash 线路：中国校区门户（香港出口）──
  // 由 openconnect 另开一条隧道（官方 GP 只能连一个门户），桥2 监听 1081。
  // 这里只做「可用则用、不可用自动回落机场」的声明，不负责建隧道。
  config.proxies = (config.proxies || []).filter((p) => p.name !== "Monash-HK");
  config.proxies.push({
    name: "Monash-HK",
    type: "socks5",
    server: "127.0.0.1",
    port: 1081,
    udp: false,
  });

  // ── TUN 的 MTU 下调到 1280 ──
  // 本机实际路径 MTU 约 1228（DF 包实测），TUN 默认 1500 会让本地先分片一次，
  // 多一层无谓开销。1280 是 IPv6 最小 MTU，通用安全值。
  if (config.tun && typeof config.tun === "object") {
    config.tun.mtu = 1280;
  }

  const rules = config.rules || [];
  const matchRule = rules.find(
    (r) => typeof r === "string" && r.startsWith("MATCH,")
  );
  const defaultGroup = (matchRule && matchRule.split(",")[1]) || "DIRECT";

  // 境外流量出口组：fallback 自动选优，隧道断开时自动回落默认组，保证始终能上网
  config["proxy-groups"] = (config["proxy-groups"] || []).filter(
    (g) => g.name !== "Monash"
  );
  config["proxy-groups"].push({
    name: "Monash",
    type: "fallback",
    proxies:
      defaultGroup === "Monash-AU"
        ? ["Monash-AU"]
        : ["Monash-AU", defaultGroup],
    url: "http://www.gstatic.com/generate_204",
    interval: 30,
  });

  // ── 境外总出口：优先学校香港线路（Monash-HK），不可用自动回落机场 ──
  // 探测地址用明文 HTTP 的 gstatic（经隧道 343ms），不要用 msftconnecttest
  // （经隧道 1848ms，偶尔超时把节点标死，导致 fallback 逻辑瞎掉）。
  config["proxy-groups"] = (config["proxy-groups"] || []).filter(
    (g) => g.name !== "境外出口"
  );
  config["proxy-groups"].push({
    name: "境外出口",
    type: "fallback",
    proxies: ["Monash-HK", defaultGroup],
    url: "http://www.gstatic.com/generate_204",
    interval: 30,
  });

  // ── 把 Monash-AU 插进指定分类组，并让它们默认走 Monash ──
  // 这些组原本只有宝可梦等机场节点；插入 Monash-AU 后可在组内自由切换，
  // 分组结构保持不变（随时可以切回宝可梦）。
  const monashFirstGroups = ["🌐 Google 服务", "🤖 AI 服务"];
  config["proxy-groups"] = (config["proxy-groups"] || []).map((g) => {
    if (!monashFirstGroups.includes(g.name)) return g;
    const rest = (g.proxies || []).filter((n) => n !== "Monash-AU");
    return { ...g, proxies: ["Monash-AU", ...rest] };
  });

  // ── 让机场组默认首选香港节点 ──
  // 每次 Verge 重启都会用机场订阅的默认首选（通常是第一个节点）覆盖运行时选择，
  // 所以这里把香港节点提到最前，保证「默认出口 = 香港」不依赖手动点选。
  // 2026-12-12 实测：香港04 比新加坡快 3–4 倍（GitHub 0.8s vs 2.4s）
  const hkKeyword = "香港04丨AI流媒体";
  const hkFallback = "香港";
  const prefGroup = (config["proxy-groups"] || []).find(
    (g) => g.name === defaultGroup
  );
  if (prefGroup && Array.isArray(prefGroup.proxies)) {
    const isNode = (n) => typeof n === "string" && !/^(剩余流量|距离下次|套餐到期|建议|放丢失)/.test(n);
    let idx = prefGroup.proxies.findIndex((n) => isNode(n) && n.includes(hkKeyword));
    if (idx < 0) idx = prefGroup.proxies.findIndex((n) => isNode(n) && n.includes(hkFallback));
    if (idx > 0) {
      const [node] = prefGroup.proxies.splice(idx, 1);
      prefGroup.proxies.unshift(node);
    }
  }

  const claudeDomains = [
    "anthropic.com",
    "claude.ai",
    "claude.com",
    "claudeusercontent.com",
    "claudemcpcontent.com",
  ];

  // 其余 AI 服务：统一走 Monash-AU（澳洲出口，IP 稳定，不回退防串 IP）
  // 注意：Google 系 AI（gemini / bard / aistudio / generativelanguage）不在其中，
  // 因为 Monash 网络对 Google 的 TLS 是阻断的，那几条单独指回 Google 服务组。
  const otherAIDomains = [
    "openai.com",
    "chatgpt.com",
    "chat.com",
    "oaistatic.com",
    "oaiusercontent.com",
    "sora.com",
    "ai.com",
    "perplexity.ai",
    "mistral.ai",
    "cohere.ai",
    "cohere.com",
    "groq.com",
    "together.ai",
    "together.xyz",
    "openrouter.ai",
    "huggingface.co",
    "hf.co",
    "x.ai",
    "grok.com",
    "poe.com",
    "you.com",
    "character.ai",
    "udio.com",
    "midjourney.com",
    "suno.ai",
    "suno.com",
    "elevenlabs.io",
    "runwayml.com",
    "stability.ai",
    "replicate.com",
    "deepseek.com",
    "cursor.com",
    "cursor.sh",
    "anthropic.ai",
    "copilot.microsoft.com",
  ];

  // Google 系 AI：必须留在 Google 服务组（新加坡），否则 TLS 被 Monash 阻断
  const googleAIDomains = [
    "gemini.google.com",
    "bard.google.com",
    "aistudio.google.com",
    "makersuite.google.com",
    "generativelanguage.googleapis.com",
    "notebooklm.google.com",
  ];

  const monashDomains = [
    "monash.edu",
    "monash.edu.au",
  ];

  const injectedRules = [
    // 1. 本地回环直连 & 防 VPN 路由环路
    "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
    "IP-CIDR6,::1/128,DIRECT,no-resolve",
    // VPN 客户端自身的流量必须直连物理网卡（2026-12-13 改）
    // 原因：这些域名若走机场节点，Monash 会看到「一个中国学生从香港登录」，
    //       既增加 GP 掉线概率（多一跳 RTT），也是账号风控的不一致信号。
    // 实测直连均可达：vpn.gp.monash.edu 302/2.0s，monash.okta.com 302/1.1s
    `PROCESS-NAME,PanGPS,DIRECT`,
    `PROCESS-NAME,GlobalProtect,DIRECT`,
    `PROCESS-NAME,openconnect,DIRECT`,
    `PROCESS-NAME,ocproxy,DIRECT`,
    "DOMAIN-SUFFIX,gp.monash.edu,DIRECT",
    "DOMAIN-SUFFIX,okta.com,DIRECT",
    "DOMAIN-SUFFIX,monash.edu.my,DIRECT",

    // 2. 拦截目标域名 UDP/443 (QUIC)，强制走 TCP 防止绕过 SOCKS5
    ...claudeDomains.map(
      (d) => `AND,((NETWORK,UDP),(DST-PORT,443),(DOMAIN-SUFFIX,${d})),REJECT`
    ),
    ...monashDomains.map(
      (d) => `AND,((NETWORK,UDP),(DST-PORT,443),(DOMAIN-SUFFIX,${d})),REJECT`
    ),

    // 3. Google 系 AI 先钉回 Google 服务组（新加坡），必须在 AI 规则之前
    ...googleAIDomains.map((d) => `DOMAIN-SUFFIX,${d},🌐 Google 服务`),

    // 4. 仅 Claude / Anthropic 相关走 Monash-AU（澳洲出口，IP 稳定不回落）
    "PROCESS-NAME,Claude,Monash-AU",
    "PROCESS-NAME,Claude Helper,Monash-AU",
    "PROCESS-NAME,Claude Helper (Renderer),Monash-AU",
    "PROCESS-NAME,Claude Helper (GPU),Monash-AU",
    "PROCESS-NAME,Claude Helper (Plugin),Monash-AU",
    ...claudeDomains.map((d) => `DOMAIN-SUFFIX,${d},Monash-AU`),

    // 5. AI 服务全部走 Monash-AU（澳洲出口）
    //    2026-12-12 决策：除 Google 系以外，所有 AI 域名统一从澳洲出，不接受回落。
    //    代价：GP 断开时全部 AI 不可用（Claude / ChatGPT / Perplexity 一起挂）。
    // ── Claude 桌面端的遥测/特性开关域名（2026-12-13）──
    // 从 app.asar 里扫出来的：statsig.com（特性开关）、sentry.io（崩溃上报）、
    // amplitude.com（埋点）。它们不是 Claude 自有域名，但会带客户端 IP。
    // 用户要求「Claude 所有相关一律澳洲」，故一并硬绑，避免任何 IP 混用。
    // 流量极小（KB 级），不影响隧道带宽；jsdelivr 等通用 CDN 不在此列，仍走香港。
    "DOMAIN-SUFFIX,statsig.com,Monash-AU",
    "DOMAIN-SUFFIX,sentry.io,Monash-AU",
    "DOMAIN-SUFFIX,amplitude.com,Monash-AU",
    // FedRAMP 合规页（claude.fedstart.com）——用户要求纳入澳洲，只绑该子域，不放宽到 fedstart.com
    "DOMAIN-SUFFIX,claude.fedstart.com,Monash-AU",

    // ── ChatGPT 静态资源拆分（2026-12-13）──
    // 网页版要加载几十个静态资源，在 0.07MB/s 的隧道上极易单个卡死
    // （实测 chatgpt.com 4 次里 1 次 35s 超时，而 api.openai.com 4/4 全过）。
    // 静态 CDN 与区域无关，改走香港（0.5s）；接口域名仍留在澳洲保证区域一致。
    // 必须放在 otherAIDomains 之前：先命中先生效。
    // 注意：Claude 不做此拆分——用户要求保持全链路澳洲，避免任何 IP 混用风险。
    `DOMAIN-SUFFIX,oaistatic.com,${defaultGroup}`,
    `DOMAIN-SUFFIX,oaiusercontent.com,${defaultGroup}`,
    ...otherAIDomains.map((d) => `DOMAIN-SUFFIX,${d},Monash-AU`),

    // 6. Monash 校内域名 → 机场组（新加坡，实测比直连快）
    //    2026-12-12 实测（同一时刻对比）：
    //      · 新加坡02 Vless：apps 302 / 1.50s，my.monash 302 / 1.61s   ← 最快
    //      · 新加坡02 直连 ：302 / 1.75s / 1.16s
    //      · 物理网卡直连  ：302 / 4.47s / 2.36s
    //      · 走 GP 隧道    ：000 / 20s 超时（网关 TLS 处理问题，见 README 6.11）
    //    注意：机场的"专线/IPLC"节点反而更慢（3.7–14.9s），要用 Vless 或"直连"档
    ...monashDomains.map((d) => `DOMAIN-SUFFIX,${d},${defaultGroup}`),
    "IP-CIDR,130.194.0.0/16,Monash,no-resolve",
  ];

  const injectedSet = new Set(injectedRules);
  const remainingRules = rules.filter((r) => !injectedSet.has(r));
  config.rules = [...injectedRules, ...remainingRules];
  // ── 兜底改走「境外出口」组 ──
  // 「境外出口」= fallback [Monash-HK（学校香港线路）, 宝可梦（机场）]。
  // 第二条隧道没开时，Monash-HK 探测失败 → 自动回落机场，行为与之前一致。
  // 第二条隧道开了 → 非 AI 境外流量全部改走学校香港出口，不消耗机场流量。
  config.rules = (config.rules || []).map((r) =>
    typeof r === "string" && r.startsWith("MATCH,") ? "MATCH,境外出口" : r
  );

  // ── 直连出口绑定物理网卡 en0 ──
  // GP 隧道接管默认路由后，标记 DIRECT 的国内流量会被带进隧道；绑 en0 强制走物理网卡。
  // 只绑直连出口，不动全局，避免 127.0.0.1:1080 回环被带偏。
  config.proxies = (config.proxies || []).filter((p) => p.name !== "DIRECT-EN0");
  config.proxies.push({
    name: "DIRECT-EN0",
    type: "direct",
    "interface-name": "en0",
  });

  // DNS 服务器同样走 en0：否则会从隧道出去问国内 DNS，返回海外 CDN IP，
  // 导致 GEOIP,CN 判不中，国内流量被误送进代理。
  const dnsServers = ["223.5.5.5", "119.29.29.29", "114.114.114.114"];
  const dnsRules = dnsServers.map(
    (ip) => `IP-CIDR,${ip}/32,DIRECT-EN0,no-resolve`
  );

  // 国内判定交给 profile 自带的 DOMAIN-SUFFIX,cn / DOMAIN-KEYWORD,-cn / GEOIP,CN。
  // 不要再用 GEOSITE,cn：该域名库把 browserleaks.com 等境外站点也归进了 cn，
  // 会导致境外流量被误判成国内而直接走本地出口（真实 IP 泄漏）。
  // DNS 服务器本身仍需走 en0，否则会从隧道出去问国内 DNS 拿到海外 CDN IP。
  config.rules = [ ...dnsRules, ...config.rules].map((r) => {
    if (typeof r !== "string") return r;
    return r.replace(/(^|,)DIRECT(,|$)/, "$1DIRECT-EN0$2");
  });

  return config;
}
