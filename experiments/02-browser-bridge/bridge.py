#!/usr/bin/env python3
"""
Camera Mouse bridge.

Serves camera-mouse.html and turns the gestures the page sends into real
mouse/keyboard actions on this computer.

  python bridge.py            # laptop webcam: open http://localhost:8765
  python bridge.py --phone    # phone/tablet camera: HTTPS on your Wi-Fi
  python bridge.py --dry      # print actions instead of moving the mouse

Install once:  pip install websockets pyautogui cryptography
Free, local only. Nothing leaves your network except the page loading the
open-source hand model (MediaPipe) from a public CDN.
"""
import argparse
import asyncio
import datetime
import ipaddress
import json
import pathlib
import platform
import re
import socket
import ssl
import sys

ALLOWED_ORIGINS = {"https://ikoffman.github.io"}
HERE = pathlib.Path(__file__).resolve().parent
PAGE = HERE / "camera-mouse.html"

try:
    from websockets.asyncio.server import serve
    from websockets.datastructures import Headers
    from websockets.http11 import Response
except ImportError:
    sys.exit("חסרה ספרייה. הרץ:  pip install websockets pyautogui cryptography")


def local_ip():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))  # no packet is sent
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def make_cert(ip):
    """Self-signed certificate so phone browsers allow the camera (needs HTTPS)."""
    cert, key = HERE / "cert.pem", HERE / "key.pem"
    if cert.exists() and key.exists():
        return cert, key
    try:
        from cryptography import x509
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import rsa
        from cryptography.x509.oid import NameOID
    except ImportError:
        sys.exit("למצב טלפון צריך:  pip install cryptography")
    k = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "camera-mouse.local")])
    now = datetime.datetime.now(datetime.timezone.utc)
    san = [x509.DNSName("localhost"), x509.IPAddress(ipaddress.ip_address("127.0.0.1"))]
    try:
        san.append(x509.IPAddress(ipaddress.ip_address(ip)))
    except ValueError:
        pass
    c = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
         .public_key(k.public_key()).serial_number(x509.random_serial_number())
         .not_valid_before(now - datetime.timedelta(days=1))
         .not_valid_after(now + datetime.timedelta(days=825))
         .add_extension(x509.SubjectAlternativeName(san), critical=False)
         .sign(k, hashes.SHA256()))
    cert.write_bytes(c.public_bytes(serialization.Encoding.PEM))
    key.write_bytes(k.private_bytes(serialization.Encoding.PEM,
                                    serialization.PrivateFormat.TraditionalOpenSSL,
                                    serialization.NoEncryption()))
    return cert, key


class Mouse:
    def __init__(self, dry):
        self.dry = dry
        self.mac = platform.system() == "Darwin"
        self.win = platform.system() == "Windows"
        self.scroll_acc = 0.0
        if dry:
            self.w, self.h = 1920, 1080
            return
        try:
            import pyautogui
        except ImportError:
            sys.exit("חסרה ספרייה. הרץ:  pip install pyautogui")
        pyautogui.FAILSAFE = False  # absolute mode visits corners on purpose
        pyautogui.PAUSE = 0
        self.g = pyautogui
        self.w, self.h = pyautogui.size()

    def do(self, m):
        t = m.get("t")
        if self.dry:
            print("·", m)
            return
        g = self.g
        if t == "abs":
            x = min(max(float(m["x"]), 0.0), 1.0) * (self.w - 1)
            y = min(max(float(m["y"]), 0.0), 1.0) * (self.h - 1)
            g.moveTo(int(x), int(y))
        elif t == "rel":
            g.moveRel(int(float(m["dx"]) * self.w), int(float(m["dy"]) * self.h))
        elif t == "down":
            g.mouseDown()
        elif t == "up":
            g.mouseUp()
        elif t == "dbl":
            g.doubleClick()
        elif t == "click":
            g.click(button="right" if m.get("b") == "right" else "left")
        elif t == "scroll":
            n = float(m["n"])
            if self.win:  # Windows counts wheel in 1/120 notches
                g.scroll(int(n * 120))
            else:
                self.scroll_acc += n
                whole = int(self.scroll_acc)
                if whole:
                    g.scroll(whole)
                    self.scroll_acc -= whole
        elif t == "zoom":
            self.key("zoomin" if float(m["n"]) > 0 else "zoomout")
        elif t == "key":
            self.key(str(m.get("k", "")))

    def key(self, k):
        g = self.g
        mod = "command" if self.mac else "ctrl"
        media = {"playpause": "playpause", "next": "nexttrack", "prev": "prevtrack",
                 "volup": "volumeup", "voldown": "volumedown", "mute": "volumemute"}
        if k in {"left", "right", "up", "down", "space", "enter", "esc", "tab", "pageup", "pagedown"}:
            g.press(k)
        elif k in media:
            g.press(media[k])
        elif k == "shifttab":
            g.hotkey("shift", "tab")
        elif k == "zoomin":
            g.hotkey(mod, "+")
        elif k == "zoomout":
            g.hotkey(mod, "-")
        elif k == "back":
            g.hotkey("command", "[") if self.mac else g.hotkey("alt", "left")


def main():
    ap = argparse.ArgumentParser(description="Camera Mouse bridge")
    ap.add_argument("--phone", action="store_true", help="HTTPS so a phone/tablet on the same Wi-Fi can use its camera")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--dry", action="store_true", help="print actions only")
    a = ap.parse_args()

    mouse = Mouse(a.dry)
    ip = local_ip()
    ctx = None
    if a.phone:
        cert, key = make_cert(ip)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(cert, key)

    def http(connection, request):
        path = request.path.split("?")[0]
        if path == "/ws":
            # Only our own pages may drive the mouse, never some other website.
            origin = request.headers.get("Origin", "")
            host = request.headers.get("Host", "")
            ok = (origin in ALLOWED_ORIGINS
                  or re.fullmatch(r"https?://(localhost|127\.0\.0\.1)(:\d+)?", origin or "-")
                  or origin.split("://", 1)[-1] == host)
            if not ok:
                print("נחסם חיבור מ:", origin)
                return Response(403, "Forbidden", Headers([("Content-Length", "0")]), b"")
            return None  # continue to WebSocket handshake
        if path in ("/", "/index.html"):
            body = PAGE.read_bytes()
            ctype = "text/html; charset=utf-8"
            status, reason = 200, "OK"
        else:
            body, ctype, status, reason = b"not found", "text/plain", 404, "Not Found"
        return Response(status, reason, Headers([
            ("Content-Type", ctype), ("Content-Length", str(len(body))),
            ("Cache-Control", "no-store"), ("Connection", "close")]), body)

    async def handler(ws):
        peer = ws.remote_address[0] if ws.remote_address else "?"
        print(f"✔ מכשיר התחבר: {peer}")
        try:
            async for raw in ws:
                try:
                    mouse.do(json.loads(raw))
                except Exception as e:  # keep the session alive on a bad message
                    print("שגיאה:", e)
        finally:
            if not a.dry:
                try:
                    mouse.g.mouseUp()
                except Exception:
                    pass
            print(f"✖ מכשיר התנתק: {peer}")

    async def run():
        host = "0.0.0.0" if a.phone else "127.0.0.1"
        async with serve(handler, host, a.port, process_request=http, ssl=ctx, max_size=2**16):
            print("\nעכבר מצלמה פועל. מסך:", f"{mouse.w}x{mouse.h}")
            if a.phone:
                print(f"בטלפון/טאבלט (אותה רשת Wi-Fi) פתח:  https://{ip}:{a.port}")
                print("הדפדפן יזהיר על אישור לא מוכר. בחר 'מתקדם' ואז 'המשך'. זה האישור שהסקריפט יצר כרגע.")
            else:
                print(f"פתח בדפדפן במחשב הזה:  http://localhost:{a.port}")
            print("עצירה: Ctrl+C\n")
            await asyncio.Future()

    try:
        asyncio.run(run())
    except KeyboardInterrupt:
        print("\nנעצר.")


if __name__ == "__main__":
    main()
