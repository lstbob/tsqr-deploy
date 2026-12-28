#!/usr/bin/env python3
"""Minimal AMQP 0-9-1 probe for the RabbitMQ user checks.

Usage:
  amqp_probe.py publish --user U --exchange X --key K [--key K2 ...]
  amqp_probe.py get --user U --queue Q
  amqp_probe.py declare-exchange --user U --exchange X
  amqp_probe.py bind-exchange --user U --source S --exchange DESTINATION
  amqp_probe.py delete-exchange --user U --exchange X

The password is read from AMQP_PASSWORD. The transport is the command in AMQP_TUNNEL
(its stdin and stdout carry the AMQP bytes), or a TCP connection to AMQP_HOST:AMQP_PORT.
Each key or read prints one line: ACCEPTED, NACKED or REFUSED <reply-code>.
"""
import argparse
import os
import shlex
import signal
import socket
import struct
import subprocess
import sys

FRAME_END = b"\xce"


class Transport:
    def __init__(self):
        tunnel = os.environ.get("AMQP_TUNNEL")
        self.proc = None
        self.sock = None
        if tunnel:
            self.proc = subprocess.Popen(shlex.split(tunnel), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.DEVNULL, bufsize=0)
        else:
            self.sock = socket.create_connection((os.environ.get("AMQP_HOST", "127.0.0.1"),
                                                  int(os.environ.get("AMQP_PORT", "5672"))), timeout=20)

    def send(self, data):
        if self.proc:
            self.proc.stdin.write(data)
            self.proc.stdin.flush()
        else:
            self.sock.sendall(data)

    def recv(self, n):
        buf = b""
        while len(buf) < n:
            chunk = self.proc.stdout.read(n - len(buf)) if self.proc else self.sock.recv(n - len(buf))
            if not chunk:
                raise EOFError("connection closed")
            buf += chunk
        return buf

    def close(self):
        try:
            if self.proc:
                self.proc.kill()
                self.proc.wait(timeout=5)
            elif self.sock:
                self.sock.close()
        except Exception:
            pass


def shortstr(s):
    b = s.encode()
    return struct.pack("B", len(b)) + b


def longstr(b):
    return struct.pack(">I", len(b)) + b


def frame(ftype, channel, payload):
    return struct.pack(">BHI", ftype, channel, len(payload)) + payload + FRAME_END


def method(channel, cls, mth, args=b""):
    return frame(1, channel, struct.pack(">HH", cls, mth) + args)


def read_frame(t):
    head = t.recv(7)
    ftype, channel, size = struct.unpack(">BHI", head)
    payload = t.recv(size)
    end = t.recv(1)
    if end != FRAME_END:
        raise ValueError("bad frame end")
    return ftype, channel, payload


def read_method(t):
    while True:
        ftype, channel, payload = read_frame(t)
        if ftype == 8:
            continue
        if ftype != 1:
            continue
        cls, mth = struct.unpack(">HH", payload[:4])
        return channel, cls, mth, payload[4:]


def parse_close(args):
    code = struct.unpack(">H", args[:2])[0]
    n = args[2]
    text = args[3:3 + n].decode(errors="replace")
    return code, text


class Refused(Exception):
    def __init__(self, code):
        self.code = code


def expect(t, cls, mth, t_channel=None):
    while True:
        channel, c, m, args = read_method(t)
        if (c, m) == (10, 50):
            code, _ = parse_close(args)
            t.send(method(0, 10, 51))
            raise Refused(code)
        if (c, m) == (20, 40):
            code, _ = parse_close(args)
            t.send(method(channel, 20, 41))
            raise Refused(code)
        if (c, m) == (cls, mth):
            return args


def connect(t, user, password):
    t.send(b"AMQP\x00\x00\x09\x01")
    expect(t, 10, 10)
    response = b"\x00" + user.encode() + b"\x00" + password.encode()
    t.send(method(0, 10, 11, longstr(b"") + shortstr("PLAIN") + longstr(response) + shortstr("en_US")))
    args = expect(t, 10, 30)
    channel_max, frame_max, _hb = struct.unpack(">HIH", args[:8])
    t.send(method(0, 10, 31, struct.pack(">HIH", channel_max, frame_max or 131072, 0)))
    t.send(method(0, 10, 40, shortstr("/") + shortstr("") + b"\x00"))
    expect(t, 10, 41)


def open_channel(t, ch, confirm):
    t.send(method(ch, 20, 10, shortstr("")))
    expect(t, 20, 11)
    if confirm:
        t.send(method(ch, 85, 10, b"\x00"))
        expect(t, 85, 11)


def publish(t, ch, exchange, key):
    open_channel(t, ch, True)
    t.send(method(ch, 60, 40, struct.pack(">H", 0) + shortstr(exchange) + shortstr(key) + b"\x00"))
    body = b"probe"
    t.send(frame(2, ch, struct.pack(">HHQH", 60, 0, len(body), 0)))
    t.send(frame(3, ch, body))
    while True:
        channel, c, m, args = read_method(t)
        if (c, m) == (60, 80):
            return "ACCEPTED"
        if (c, m) == (60, 120):
            return "NACKED"
        if (c, m) == (20, 40):
            code, _ = parse_close(args)
            t.send(method(channel, 20, 41))
            return f"REFUSED {code}"
        if (c, m) == (10, 50):
            code, _ = parse_close(args)
            t.send(method(0, 10, 51))
            raise Refused(code)


def get(t, ch, queue):
    open_channel(t, ch, False)
    t.send(method(ch, 60, 70, struct.pack(">H", 0) + shortstr(queue) + b"\x01"))
    while True:
        channel, c, m, args = read_method(t)
        if (c, m) in ((60, 71), (60, 72)):
            return "ACCEPTED"
        if (c, m) == (20, 40):
            code, _ = parse_close(args)
            t.send(method(channel, 20, 41))
            return f"REFUSED {code}"
        if (c, m) == (10, 50):
            code, _ = parse_close(args)
            t.send(method(0, 10, 51))
            raise Refused(code)


EMPTY_TABLE = struct.pack(">I", 0)


def exchange_method(t, ch, mth, ok_mth, args):
    open_channel(t, ch, False)
    t.send(method(ch, 40, mth, args))
    while True:
        channel, c, m, a = read_method(t)
        if (c, m) == (40, ok_mth):
            return "ACCEPTED"
        if (c, m) == (20, 40):
            code, _ = parse_close(a)
            t.send(method(channel, 20, 41))
            return f"REFUSED {code}"
        if (c, m) == (10, 50):
            code, _ = parse_close(a)
            t.send(method(0, 10, 51))
            raise Refused(code)


def declare_exchange(t, ch, exchange):
    args = struct.pack(">H", 0) + shortstr(exchange) + shortstr("topic") + b"\x02" + EMPTY_TABLE
    return exchange_method(t, ch, 10, 11, args)


def bind_exchange(t, ch, source, destination):
    args = struct.pack(">H", 0) + shortstr(destination) + shortstr(source) + shortstr("#") + b"\x00" + EMPTY_TABLE
    return exchange_method(t, ch, 30, 31, args)


def delete_exchange(t, ch, exchange):
    args = struct.pack(">H", 0) + shortstr(exchange) + b"\x00"
    return exchange_method(t, ch, 20, 21, args)


def on_alarm(signum, frame_):
    raise TimeoutError("probe timed out")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("action", choices=["publish", "get", "declare-exchange", "bind-exchange", "delete-exchange"])
    ap.add_argument("--user", required=True)
    ap.add_argument("--exchange")
    ap.add_argument("--key", action="append", default=[])
    ap.add_argument("--queue")
    ap.add_argument("--source")
    a = ap.parse_args()
    signal.signal(signal.SIGALRM, on_alarm)
    signal.alarm(45)
    t = Transport()
    try:
        connect(t, a.user, os.environ.get("AMQP_PASSWORD", ""))
        if a.action == "publish":
            for i, key in enumerate(a.key, start=1):
                print(publish(t, i, a.exchange, key), flush=True)
        elif a.action == "get":
            print(get(t, 1, a.queue), flush=True)
        elif a.action == "declare-exchange":
            print(declare_exchange(t, 1, a.exchange), flush=True)
        elif a.action == "bind-exchange":
            print(bind_exchange(t, 1, a.source, a.exchange), flush=True)
        else:
            print(delete_exchange(t, 1, a.exchange), flush=True)
        try:
            t.send(method(0, 10, 50, struct.pack(">H", 200) + shortstr("bye") + struct.pack(">HH", 0, 0)))
        except Exception:
            pass
    except Refused as r:
        print(f"REFUSED {r.code}", flush=True)
    except (EOFError, BrokenPipeError, ConnectionError) as e:
        print(f"ERROR {e}", flush=True)
        sys.exit(2)
    except Exception as e:
        print(f"ERROR {type(e).__name__}: {e}", flush=True)
        sys.exit(2)
    finally:
        t.close()


if __name__ == "__main__":
    main()
