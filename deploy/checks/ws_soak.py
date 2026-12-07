#!/usr/bin/env python3
"""WebSocket soak test for Bije, Python 3 standard library only.

Opens <url> with a Bearer token, sends {"type":"ping"} every --interval seconds for --minutes and
expects {"type":"pong"} each time. Fails if the connection closes or a pong is missing.
"""
import argparse
import base64
import json
import os
import socket
import ssl
import struct
import sys
import time
from urllib.parse import urlsplit


def recv_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("connection closed by the server or the proxy")
        buf += chunk
    return buf


def send_frame(sock, opcode, payload):
    header = bytearray([0x80 | opcode])
    n = len(payload)
    if n < 126:
        header.append(0x80 | n)
    elif n < 65536:
        header.append(0x80 | 126)
        header += struct.pack("!H", n)
    else:
        header.append(0x80 | 127)
        header += struct.pack("!Q", n)
    mask = os.urandom(4)
    header += mask
    sock.sendall(bytes(header) + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))


def recv_frame(sock):
    b1, b2 = recv_exact(sock, 2)
    opcode = b1 & 0x0F
    n = b2 & 0x7F
    if n == 126:
        n = struct.unpack("!H", recv_exact(sock, 2))[0]
    elif n == 127:
        n = struct.unpack("!Q", recv_exact(sock, 8))[0]
    mask = recv_exact(sock, 4) if b2 & 0x80 else None
    payload = recv_exact(sock, n)
    if mask:
        payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    return opcode, payload


def connect(url, token, cafile, timeout):
    u = urlsplit(url)
    secure = u.scheme == "wss"
    port = u.port or (443 if secure else 80)
    sock = socket.create_connection((u.hostname, port), timeout=timeout)
    if secure:
        ctx = ssl.create_default_context(cafile=cafile)
        sock = ctx.wrap_socket(sock, server_hostname=u.hostname)
    key = base64.b64encode(os.urandom(16)).decode()
    host = u.hostname if u.port is None else "%s:%d" % (u.hostname, u.port)
    request = (
        "GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
        "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nAuthorization: Bearer %s\r\n\r\n"
        % (u.path or "/", host, key, token)
    )
    sock.sendall(request.encode())
    head = b""
    while b"\r\n\r\n" not in head:
        head += recv_exact(sock, 1)
    status = head.split(b"\r\n", 1)[0].decode(errors="replace")
    if " 101 " not in status + " ":
        raise ConnectionError("handshake answered: %s" % status)
    return sock


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", required=True)
    parser.add_argument("--token", required=True)
    parser.add_argument("--minutes", type=float, default=6.0)
    parser.add_argument("--interval", type=float, default=30.0)
    default_ca = "/etc/ssl/cert.pem" if os.path.exists("/etc/ssl/cert.pem") else None
    parser.add_argument("--cafile", default=default_ca)
    args = parser.parse_args()

    started = time.monotonic()
    try:
        sock = connect(args.url, args.token, args.cafile, timeout=15)
    except (OSError, ConnectionError) as e:
        print("FAIL: %s" % e)
        return 1
    print("connected to %s" % args.url)
    pongs = 0
    deadline = started + args.minutes * 60
    try:
        while time.monotonic() < deadline:
            send_frame(sock, 0x1, json.dumps({"type": "ping"}).encode())
            sent = time.monotonic()
            got_pong = False
            while not got_pong:
                remaining = 10 - (time.monotonic() - sent)
                if remaining <= 0:
                    print("FAIL: no pong within 10 s at %.0f s" % (time.monotonic() - started))
                    return 1
                sock.settimeout(remaining)
                opcode, payload = recv_frame(sock)
                if opcode == 0x8:
                    print("FAIL: close frame at %.0f s: %r" % (time.monotonic() - started, payload))
                    return 1
                if opcode == 0x9:
                    send_frame(sock, 0xA, payload)
                elif opcode == 0x1 and json.loads(payload.decode()).get("type") == "pong":
                    got_pong = True
            pongs += 1
            print("pong %d at %.0f s" % (pongs, time.monotonic() - started))
            # Keep reading (pokes, presence) until the next ping is due.
            next_ping = sent + args.interval
            while time.monotonic() < min(next_ping, deadline):
                sock.settimeout(max(0.1, min(next_ping, deadline) - time.monotonic()))
                try:
                    opcode, payload = recv_frame(sock)
                except socket.timeout:
                    break
                if opcode == 0x8:
                    print("FAIL: close frame at %.0f s: %r" % (time.monotonic() - started, payload))
                    return 1
                if opcode == 0x9:
                    send_frame(sock, 0xA, payload)
    except (OSError, ConnectionError) as e:
        print("FAIL: %s at %.0f s" % (e, time.monotonic() - started))
        return 1
    try:
        send_frame(sock, 0x8, struct.pack("!H", 1000))
        sock.close()
    except OSError:
        pass
    print("WS OK: %d pongs over %.1f min" % (pongs, (time.monotonic() - started) / 60))
    return 0


if __name__ == "__main__":
    sys.exit(main())
