import os, re, sys

CFG = os.path.expanduser("~/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml")

# 解析生效配置里的规则（只处理与域名匹配相关的类型）
rules = []
for line in open(CFG, errors="replace"):
    s = line.strip()
    if not s.startswith("- "):
        continue
    parts = s[2:].split(",")
    if len(parts) < 2:
        continue
    rtype = parts[0].upper()
    if rtype in ("DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "MATCH"):
        rules.append(parts)

def match(host):
    for p in rules:
        rtype = p[0].upper()
        if rtype == "MATCH":
            return f"MATCH → {p[1]}"
        if rtype == "DOMAIN" and len(p) >= 3 and host == p[1]:
            return f"DOMAIN {p[1]} → {p[2]}"
        if rtype == "DOMAIN-SUFFIX" and len(p) >= 3:
            suf = p[1].lstrip(".")
            if host == suf or host.endswith("." + suf):
                return f"DOMAIN-SUFFIX {suf} → {p[2]}"
        if rtype == "DOMAIN-KEYWORD" and len(p) >= 3 and p[1] in host:
            return f"KEYWORD {p[1]} → {p[2]}"
    return "（无匹配，走 GEOIP/MATCH 后的逻辑）"

hosts = sys.argv[1:] or [
    "api.anthropic.com", "claude.ai", "claude.com", "claudeusercontent.com",
    "claudemcpcontent.com", "anthropic.ai",
    "assets.claude.ai", "downloads.claude.ai", "preview.claude.ai",
    "pivot.claude.ai", "code.claude.com", "platform.claude.com",
    "console.anthropic.com", "mcp-proxy.anthropic.com", "assets-proxy.anthropic.com",
    "fonts.frame.claudeusercontent.com", "claude.fedstart.com",
    "claude.findahelpline.com", "support.claude.com",
    "fonts.googleapis.com", "cdn.jsdelivr.net", "statsig.com",
]

au = hk = other = 0
print(f"{'域名':42s} 判定")
print("-" * 96)
for h in hosts:
    r = match(h)
    tag = "澳洲" if "Monash-AU" in r else ("香港/机场" if ("宝可梦" in r or "境外出口" in r) else "其他")
    if tag == "澳洲": au += 1
    elif tag == "香港/机场": hk += 1
    else: other += 1
    print(f"{h:42s} {tag:6s}  {r}")

print("-" * 96)
print(f"合计：澳洲 {au} / 香港 {hk} / 其他 {other}")
