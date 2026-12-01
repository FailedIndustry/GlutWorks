#!/usr/bin/env python3
"""Relays one TCP port across the sandbox boundary through a Unix socket.

The game client proves ownership by talking to the Steam client on 127.0.0.1:57343. The
sandbox has no network, so the host side of this relay listens on a Unix socket that is
bound into the sandbox and forwards to Steam, and the sandbox side listens on the same TCP
port on the sandbox's own loopback and forwards to that socket. Nothing else gets out.

    portproxy.py --session <pid> host <unix-socket> <tcp-port>       # outside the sandbox
    portproxy.py sandbox <unix-socket> <tcp-port>    # inside the sandbox
    portproxy.py check                               # exits 0 when its TCP sockets get TCP_NODELAY

Every TCP socket the relay uses has TCP_NODELAY: the game's Steam traffic is small
request/answer writes, and Nagle's algorithm held them back long enough to cut the game's
frame rate to a fraction.
"""
import os
import select
import socket
import sys
import threading


def pump(source, sink):
    try:
        while True:
            data = source.recv(65536)
            if not data:
                break
            sink.sendall(data)
    except OSError:
        pass
    finally:
        for sock in (source, sink):
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            sock.close()


def nodelay(sock):
    if sock.family in (socket.AF_INET, socket.AF_INET6):
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    return sock


def has_nodelay(sock):
    return sock.getsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY) != 0


def serve(listener, connect):
    while True:
        client = nodelay(listener.accept()[0])
        try:
            upstream = connect()
        except OSError:
            client.close()
            continue
        threading.Thread(target=pump, args=(client, upstream), daemon=True).start()
        threading.Thread(target=pump, args=(upstream, client), daemon=True).start()


def watch_session(pid):
    """A host relay must close its listeners and connections when its sandbox exits."""
    try:
        owner = os.pidfd_open(pid)
    except ProcessLookupError:
        sys.exit(0)

    def watch():
        select.select([owner], [], [])
        os._exit(0)  # the relay can be blocked in accept or a connection attempt

    threading.Thread(target=watch, daemon=True).start()


def check():
    """Relays one connection through `serve`, as `sandbox` and `host` do, and checks both TCP ends."""
    upstream_listener = socket.create_server(("127.0.0.1", 0))
    listener = socket.create_server(("127.0.0.1", 0))
    used = []

    class Recorded:  # hands `serve` the real listener and keeps what it accepted
        def accept(self):
            pair = listener.accept()
            used.append(pair[0])
            return pair

    def connect():
        used.append(nodelay(socket.create_connection(upstream_listener.getsockname())))
        return used[-1]

    threading.Thread(target=serve, args=(Recorded(), connect), daemon=True).start()
    caller = socket.create_connection(listener.getsockname())
    upstream_listener.settimeout(5)
    far, _ = upstream_listener.accept()
    caller.sendall(b"ping")
    far.settimeout(5)
    ok = far.recv(4) == b"ping" and len(used) == 2 and all(has_nodelay(sock) for sock in used)
    print("TCP_NODELAY is " + ("set" if ok else "NOT set") + " on the accepted and the upstream socket")
    sys.exit(0 if ok else 1)


def main():
    args = sys.argv[1:]
    if args == ["check"]:
        check()
    if args[0] == "--session":
        watch_session(int(args[1]))
        args = args[2:]
    side, path, port = args[0], args[1], int(args[-1])
    # Use the socket basename for both bind and connect so deep cache paths work.
    os.chdir(os.path.dirname(path) or ".")
    name = os.path.basename(path)
    if side == "host":
        if os.path.exists(name):
            os.unlink(name)
        listener = socket.socket(socket.AF_UNIX)
        listener.bind(name)
        connect = lambda: nodelay(socket.create_connection(("127.0.0.1", port)))
    else:
        listener = socket.socket(socket.AF_INET)
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        listener.bind(("127.0.0.1", port))

        def connect():
            upstream = socket.socket(socket.AF_UNIX)
            upstream.connect(name)
            return upstream
    listener.listen(16)
    serve(listener, connect)


if __name__ == "__main__":
    main()
