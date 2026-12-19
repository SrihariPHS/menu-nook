#!/usr/bin/env python3
"""Pretends to be Tandem, for checking Nook's Tandem window: the real web files, made-up devices and a test picture.
   tandem-standin.py PORT WEB_FOLDER LOG      (needs ffmpeg; listens on this Mac only)"""
import base64, hashlib, http.server, json, os, struct, subprocess, sys, tempfile, time
PORT, WEB, LOG = int(sys.argv[1]), os.path.abspath(sys.argv[2]), open(sys.argv[3], "w", buffering=1)
DEVICES = [{"id": "screen:me", "kind": "screen", "name": "This Mac", "os": "mac", "self": True},
           {"id": "screen:desk", "kind": "screen", "name": "Desk", "os": "linux"}, {"id": "phone:p1", "kind": "phone", "name": "Pixel", "os": "android", "via": "USB"}]
SIZE = {"screen:desk": (1280, 800), "phone:p1": (540, 1200)}

def picture(w, h):
    """Access units of a moving test pattern, one second each, all starting with a keyframe."""
    path = os.path.join(tempfile.mkdtemp(), "a.h264")
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", f"testsrc2=s={w}x{h}:r=30", "-t", "2", "-c:v", "libx264", "-profile:v", "baseline", "-tune", "zerolatency",
                    "-pix_fmt", "yuv420p", "-g", "30", "-x264-params", "aud=1:repeat-headers=1:slices=1", "-f", "h264", path], check=True)
    return [b"\0\0\0\1\x09" + u for u in open(path, "rb").read().split(b"\0\0\0\1\x09")[1:]]
VIDEO = {k: picture(*v) for k, v in SIZE.items()}

class H(http.server.SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def __init__(self, *a): super().__init__(*a, directory=WEB)
    def log_message(self, *a): pass
    def end_headers(self):
        self.send_header("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; media-src 'self' blob:; connect-src 'self'; frame-ancestors 'none'")
        if self.path == "/": self.send_header("Set-Cookie", "tandem=ok; Path=/; HttpOnly; SameSite=Strict")
        super().end_headers()
    def reply(self, value):
        body = json.dumps(value).encode(); self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        path = self.path.split("?")[0]
        if path.startswith(("/api", "/ws")) and "tandem=ok" not in (self.headers.get("Cookie") or ""): LOG.write("no cookie\n"); return self.send_error(401)
        if path == "/api/devices": return self.reply(DEVICES)
        if path == "/api/info": return self.reply({"id": "me", "name": "This Mac", "os": "mac", "key": "stand-in", "addr": "127.0.0.1", "web": PORT, "host": 0, "hostError": "", "phoneSetup": ""})
        if path == "/ws/view": return self.view()
        super().do_GET()
    def view(self):
        from urllib.parse import parse_qs, urlparse
        target = parse_qs(urlparse(self.path).query)["target"][0]
        accept = base64.b64encode(hashlib.sha1((self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.wfile.write(f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n".encode()); self.close_connection = True
        def send(op, data):
            n = len(data); head = bytes([0x80 | op]) + (bytes([n]) if n < 126 else b"\x7e" + struct.pack(">H", n) if n < 65536 else b"\x7f" + struct.pack(">Q", n)); self.connection.sendall(head + data)
        LOG.write(f"open {target}\n"); w, h = SIZE[target]
        send(1, json.dumps({"t": "ready", "kind": "phone" if target.startswith("phone") else "screen", "w": w, "h": h}).encode())
        self.connection.setblocking(False); left = b""; i = 0
        try:
            while True:
                unit = VIDEO[target][i % len(VIDEO[target])]; i += 1
                self.connection.setblocking(True); send(2, bytes([1 if b"\0\0\0\1\x67" in unit or b"\0\0\1\x67" in unit else 2]) + struct.pack(">Q", i * 33333) + unit); self.connection.setblocking(False)
                try:
                    more = self.connection.recv(65536)
                    if not more: break
                    left += more
                except BlockingIOError: pass
                while len(left) >= 6:
                    n = left[1] & 127; at = 2
                    if n == 126: n = struct.unpack(">H", left[2:4])[0]; at = 4
                    if len(left) < at + 4 + n: break
                    key, body = left[at:at + 4], left[at + 4:at + 4 + n]; plain = bytes(b ^ key[k % 4] for k, b in enumerate(body)); op = left[0] & 15; left = left[at + 4 + n:]
                    if op == 8: raise ConnectionError
                    LOG.write(f"got {plain.hex()}\n")
                time.sleep(1 / 30)
        except (ConnectionError, OSError): pass
        LOG.write(f"closed {target}\n")
LOG.write("ready\n"); http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
