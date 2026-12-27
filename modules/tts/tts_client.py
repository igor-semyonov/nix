"""`tts [SPEED]`: speak stdin via tts_server.py. Blocks until spoken; killing it cancels.
`tts --stop`: cancel what is speaking and everything queued."""

import os
import socket
import sys


def main() -> int:
    if len(sys.argv) > 2:
        print("usage: tts [SPEED] < text | tts --stop", file=sys.stderr)
        return 2
    arg = sys.argv[1] if len(sys.argv) == 2 else ""
    if arg == "--stop":
        speed, text = "stop", ""
    else:
        speed, text = arg, sys.stdin.read()
    path = os.path.join(
        os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"), "tts.sock"
    )
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(path)
    except OSError as e:
        print(
            f"tts: cannot reach {path}: {e} (systemctl --user status tts.socket)",
            file=sys.stderr,
        )
        return 1
    s.sendall(f"{speed}\n{text}".encode())
    s.shutdown(socket.SHUT_WR)
    reply = b""
    while chunk := s.recv(4096):
        reply += chunk
    msg = reply.decode(errors="replace").strip()
    if msg in ("ok", "stopped"):
        return 0
    print(f"tts: {msg or 'daemon closed the connection'}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
