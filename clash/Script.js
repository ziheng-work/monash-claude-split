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
    url: "http://www.msftconnecttest.com/connecttest.txt",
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
    `PROCESS-NAME,openconnect,${defaultGroup}`,
    `PROCESS-NAME,ocproxy,${defaultGroup}`,
    `DOMAIN-SUFFIX,gp.monash.edu,${defaultGroup}`,
    `DOMAIN-SUFFIX,okta.com,${defaultGroup}`,
    `DOMAIN-SUFFIX,monash.edu.my,${defaultGroup}`,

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

    // 5. 其余 AI 服务（OpenAI / Gemini / Perplexity / Grok 等）不写死节点，
    //    交给 profile 自带的 🤖 AI 服务 / 🌐 Google 服务 组，统一走新加坡保速度。
    ...otherAIDomains.map((d) => `DOMAIN-SUFFIX,${d},${defaultGroup}`),

    // 6. Monash 校内域名：直连（my.monash / 门户 / Okta 登录页都是公网可访问的，
    //    经隧道反而会被网关的 TLS 处理搞挂，实测直连 302 正常、隧道 20s 超时）
    //    校内网段仍走 Monash 组（断隧自动回退默认组）
    ...monashDomains.map((d) => `DOMAIN-SUFFIX,${d},DIRECT`),
    "IP-CIDR,130.194.0.0/16,Monash,no-resolve",
  ];

  const injectedSet = new Set(injectedRules);
  const remainingRules = rules.filter((r) => !injectedSet.has(r));
  config.rules = [...injectedRules, ...remainingRules];
  // ── 兜底规则保持指向默认组（宝可梦/新加坡）──
  // 策略：AI 服务走 Monash（上面的注入规则），其余境外一律走默认组新加坡，国内直连。
  // 这里不做改写，保留 profile 原本的 MATCH 目标。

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
