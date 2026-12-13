#!/usr/bin/env python3
"""把官方 GlobalProtect 的隧道导出成 127.0.0.1:1080 的 SOCKS5。

原理: 每条出站 socket 先 bind((隧道IP, 0))，macOS 内核据此选中 GP 的 utun 接口，
      即使默认路由仍在 en0，流量也会被强制送进隧道。
用法:
  python3 gp_socks.py            # 自动探测 10.44.x 隧道地址，端口 1080
  python3 gp_socks.py 10.44.128.78 1080
"""
import socket, struct, select, sys, threading, subprocess, re, time

PORT = 1080
TUN_IP = None
if len(sys.argv) > 1:
    TUN_IP = sys.argv[1]
    if len(sys.argv) > 2:
        PORT = int(sys.argv[2])


def detect_tunnel_ip():
    """从 ifconfig 找 utun 上的 10.44.x 地址（Monash 隧道段）"""
    try:
        out = subprocess.run(["ifconfig"], capture_output=True, text=True, timeout=5).stdout
    except Exception:
        return None
    cur = None
    for line in out.splitlines():
        m = re.match(r"^(utun\d+):", line)
        if m:
            cur = m.group(1)
            continue
        m = re.search(r"inet (10\.44\.\d+\.\d+)", line)
        if m and cur:
            return m.group(1)
    return None


def wait_tunnel(timeout=600):
    global TUN_IP
    if TUN_IP:
        return TUN_IP
    t0 = time.time()
    while time.time() - t0 < timeout:
        ip = detect_tunnel_ip()
        if ip:
            TUN_IP = ip
            return ip
        time.sleep(3)
    return None


def pipe(a, b):
    try:
        while True:
            r, _, _ = select.select([a, b], [], [], 300)
            if not r:
                return
            for s in r:
                data = s.recv(65536)
                if not data:
                    return
                (b if s is a else a).sendall(data)
    except Exception:
        pass


def recv_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("peer closed")
        buf += chunk
    return buf


def handle(client):
    up = None
    try:
        client.settimeout(20)
        try:
            client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        except Exception:
            pass
        ver, nmethods = recv_exact(client, 2)
        if ver != 5:
            client.close(); return
        recv_exact(client, nmethods)          # 吃掉客户端提供的方法列表
        client.sendall(b"\x05\x00")
        ver, cmd, rsv, atyp = recv_exact(client, 4)
        if cmd != 1:
            client.sendall(b"\x05\x07\x00\x01" + b"\x00" * 6); client.close(); return
        if atyp == 1:
            host = socket.inet_ntoa(recv_exact(client, 4))
            fam = socket.AF_INET
        elif atyp == 3:
            n = recv_exact(client, 1)[0]
            host = recv_exact(client, n).decode()
            fam = socket.AF_INET
        elif atyp == 4:
            recv_exact(client, 16)
            # 隧道只有 IPv4 源地址，IPv6 根本绑不上；直接回「不支持」，
            # 让客户端立刻用 IPv4 重试，而不是等一次超时。
            client.sendall(b"\x05\x08\x00\x01" + b"\x00" * 6)
            return
        else:
            client.close(); return
        port = struct.unpack("!H", recv_exact(client, 2))[0]

        tun = current_ip()
        if not tun:
            client.sendall(b"\x05\x04\x00\x01" + b"\x00" * 6)
            return
        up = socket.socket(fam, socket.SOCK_STREAM)
        # 关 Nagle：TLS 握手全是小包，攒包会额外引入延迟
        try:
            up.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            up.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 262144)
            up.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 262144)
        except Exception:
            pass
        # 关键: 源地址绑定到隧道 IP，强制内核走 utun
        up.bind((tun, 0))
        up.settimeout(25)
        up.connect((host, port))
        client.sendall(b"\x05\x00\x00\x01" + b"\x00" * 6)
        client.settimeout(None); up.settimeout(None)
        pipe(client, up)
    except Exception as e:
        try:
            with open("/tmp/gp_socks.err", "a") as f:
                f.write(f"{time.strftime('%H:%M:%S')} {type(e).__name__}: {e}\n")
        except Exception:
            pass
        try:
            client.sendall(b"\x05\x04\x00\x01" + b"\x00" * 6)
        except Exception:
            pass
    finally:
        for s in (client, up):
            try:
                if s: s.close()
            except Exception:
                pass


TUN_CACHE = {"ip": None, "ts": 0.0}


def current_ip():
    now = time.time()
    if now - TUN_CACHE["ts"] < 5:
        return TUN_CACHE["ip"]
    ip = TUN_IP or detect_tunnel_ip()
    TUN_CACHE["ip"] = ip
    TUN_CACHE["ts"] = now
    return ip

srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", PORT))
srv.listen(128)
print(f"OK 127.0.0.1:{PORT} 监听中（隧道 IP 自动跟随）", flush=True)
while True:
    c, _ = srv.accept()
    threading.Thread(target=handle, args=(c,), daemon=True).start()
