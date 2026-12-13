// 离线验证：用一个最小假配置跑 Script.js 的 main()，检查注入顺序
const fs = require("fs");
const path = process.env.SCRIPT_PATH || (process.env.HOME + "/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/profiles/Script.js");
const src = fs.readFileSync(path, "utf8");

// Script.js 是 Clash Verge 的 profile script：导出 main(config)
const mod = { exports: {} };
new Function("module", "exports", src + "\n;module.exports = main;")(mod, {});
const main = mod.exports;

const cfg = {
  proxies: [
    { name: "香港04", type: "vmess", server: "1.1.1.1", port: 443 },
    { name: "香港05", type: "vmess", server: "1.1.1.2", port: 443 },
  ],
  "proxy-groups": [
    { name: "宝可梦", type: "select", proxies: ["香港04", "香港05"] },
    { name: "🤖 AI 服务", type: "select", proxies: ["香港04"] },
    { name: "🌐 Google 服务", type: "select", proxies: ["香港04"] },
  ],
  rules: [
    "DOMAIN-SUFFIX,baidu.com,DIRECT",
    "MATCH,宝可梦",
  ],
};

const out = main(cfg, "test");

const show = (label, pred) =>
  out.rules.filter(pred).slice(0, 8).forEach((r, i) => console.log(`  ${label}${i + 1}. ${r}`));

console.log("=== 前 12 条注入规则 ===");
out.rules.slice(0, 12).forEach((r, i) => console.log(`  ${String(i + 1).padStart(2)}. ${r}`));

console.log("\n=== 关键顺序检查 ===");
const idxStatic = out.rules.findIndex((r) => r.startsWith("DOMAIN-SUFFIX,oaistatic.com"));
const idxOpenAI = out.rules.findIndex((r) => r.startsWith("DOMAIN-SUFFIX,openai.com"));
const idxAnthropic = out.rules.findIndex((r) => r.startsWith("DOMAIN-SUFFIX,anthropic.com"));
console.log(`  oaistatic.com  (#${idxStatic}) -> ${out.rules[idxStatic]}`);
console.log(`  openai.com     (#${idxOpenAI}) -> ${out.rules[idxOpenAI]}`);
console.log(`  anthropic.com  (#${idxAnthropic}) -> ${out.rules[idxAnthropic]}`);
console.log(
  idxStatic >= 0 && idxStatic < idxOpenAI
    ? "  ✓ 静态资源规则排在接口规则之前，先命中先生效"
    : "  ✗ 顺序错误，静态资源规则会被覆盖"
);
console.log(`  Claude 是否仍全绑澳洲: ${out.rules[idxAnthropic].endsWith(",Monash-AU") ? "✓" : "✗"}`);
console.log(`  兜底: ${out.rules[out.rules.length - 1]}`);
