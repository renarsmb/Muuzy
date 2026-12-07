"""Paired LAN companion for Muuzy. spotDL runs on loopback behind this server."""
import hashlib
import hmac
import http.client
import ipaddress
import json
import os
import re
import secrets
import socket
import subprocess
import sys
import threading
import time
from collections import defaultdict, deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit

PORT = 8787
STATE_DIR = Path.home() / ".muuzy-companion"
LOG = STATE_DIR / "spotdl.log"
CLIENT_ID = re.compile(r"[A-Za-z0-9_-]{1,64}\Z")
SPOTIFY_PATH = re.compile(r"/(track|album|playlist)/[A-Za-z0-9]{22}\Z")


def spotify_link(input_url, allowed):
    try:
        parts = urlsplit(input_url)
        match = SPOTIFY_PATH.fullmatch(parts.path)
        if parts.scheme == "https" and parts.netloc == "open.spotify.com" and match and match[1] in allowed:
            return f"https://open.spotify.com{parts.path}"
    except ValueError:
        pass
    return None


class Pairing:
    def __init__(self):
        self.lock = threading.Lock()
        self.token_hash = None
        self.clients = set()
        self.files = defaultdict(set)
        self.attempts = defaultdict(deque)
        self.rotate()

    def rotate(self):
        with self.lock:
            self.code = f"{secrets.randbelow(1_000_000):06}"
            self.expires = time.monotonic() + 600
            return self.code

    def revoke(self):
        with self.lock:
            self.token_hash = None
            self.clients.clear()
            self.files.clear()
        return self.rotate()

    def pair(self, ip, code):
        with self.lock:
            now = time.monotonic()
            attempts = self.attempts[ip]
            while attempts and now - attempts[0] > 60:
                attempts.popleft()
            if len(attempts) >= 6:
                return 429, None
            attempts.append(now)
            if (not re.fullmatch(r"[0-9]{6}", code) or now >= self.expires
                    or not hmac.compare_digest(code, self.code)):
                return 401, None
            self.expires = 0
            token = secrets.token_urlsafe(32)
            self.token_hash = hashlib.sha256(token.encode()).digest()
            self.clients.clear()
            self.files.clear()
            return 200, token

    def authenticate(self, authorization):
        if not authorization.startswith("Bearer ") or len(authorization) > 160:
            return None
        digest = hashlib.sha256(authorization.removeprefix("Bearer ").encode()).digest()
        with self.lock:
            return digest if self.token_hash and hmac.compare_digest(digest, self.token_hash) else None

    def has_client(self, credential, client):
        with self.lock:
            return self.token_hash == credential and client in self.clients

    def has_file(self, credential, client, file_path):
        with self.lock:
            return self.token_hash == credential and file_path in self.files.get(client, ())

    def remember(self, credential, client, file_path):
        with self.lock:
            if self.token_hash == credential:
                self.clients.add(client)
                if file_path:
                    self.files[client].add(file_path)


class CompanionServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, upstream_port, pairing):
        self.upstream_port = upstream_port
        self.pairing = pairing
        self.conversions = threading.BoundedSemaphore(3)
        super().__init__(address, CompanionHandler)


class CompanionHandler(BaseHTTPRequestHandler):
    def log_message(self, _format, *_args):
        # Keep pairing and song URLs out of HTTP request logs.
        pass

    def do_GET(self):
        self.handle_request("GET")

    def do_POST(self):
        self.handle_request("POST")

    def handle_request(self, method):
        try:
            url = urlsplit(self.path)
            params = parse_qs(url.query, max_num_fields=4)
        except ValueError:
            self.reply(400, {"error": "Invalid request"})
            return
        if method == "POST" and url.path == "/pair":
            self.pair()
            return
        pairing = self.server.pairing
        credential = pairing.authenticate(self.headers.get("Authorization", ""))
        if credential is None:
            self.reply(401, {"error": "Pairing required"})
            return

        endpoint = (method, url.path)
        get = lambda key: params.get(key, [""])[0]
        client = get("client_id")
        if endpoint == ("GET", "/api/songs/search"):
            term = get("query").strip()
            if not term or len(term) > 200 or "://" in term:
                self.reply(400, {"error": "Invalid search"})
                return
            upstream = {"query": term}
        elif endpoint == ("GET", "/api/url"):
            link = spotify_link(get("url"), {"track", "album", "playlist"})
            if not link:
                self.reply(400, {"error": "Invalid Spotify link"})
                return
            upstream = {"url": link}
        elif endpoint == ("GET", "/api/connect") and CLIENT_ID.fullmatch(client):
            upstream = {"client_id": client}
        elif endpoint == ("POST", "/api/download/url") and pairing.has_client(credential, client):
            link = spotify_link(get("url"), {"track"})
            if not link:
                self.reply(400, {"error": "Invalid track link"})
                return
            upstream = {"client_id": client, "url": link}
        elif endpoint == ("GET", "/api/download/file") and pairing.has_file(credential, client, get("file")):
            upstream = {"client_id": client, "file": get("file")}
        else:
            self.reply(404, {"error": "Request unavailable"})
            return
        self.forward(method, url.path, upstream, credential)

    def pair(self):
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 128:
                raise ValueError()
            code = json.loads(self.rfile.read(size))["code"]
            if not isinstance(code, str):
                raise ValueError()
        except (ValueError, KeyError, TypeError):
            self.reply(400, {"error": "Invalid pairing request"})
            return
        status, token = self.server.pairing.pair(self.client_address[0], code)
        self.reply(status, {"token": token} if token else {"error": "Pairing rejected"})

    def forward(self, method, path, values, credential):
        converting = path == "/api/download/url"
        connection = http.client.HTTPConnection("127.0.0.1", self.server.upstream_port, timeout=300)
        began_response = False
        if converting:
            self.server.conversions.acquire()
        try:
            connection.request(method, f"{path}?{urlencode(values)}",
                               headers={"Accept": "*/*", "Connection": "close"})
            response = connection.getresponse()
            if path == "/api/download/file" and response.status == 200:
                self.send_response(200)
                for header in ("Content-Type", "Content-Length", "Content-Disposition"):
                    if value := response.getheader(header):
                        self.send_header(header, value)
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                began_response = True
                while chunk := response.read(64 * 1024):
                    self.wfile.write(chunk)
                return

            if not 200 <= response.status < 300:
                self.reply(response.status, {"error": "spotDL could not complete this request"})
                return
            payload = response.read(16 * 1024 * 1024 + 1)
            if len(payload) > 16 * 1024 * 1024:
                self.reply(502, {"error": "Response too large"})
                return
            if path == "/api/connect":
                self.server.pairing.remember(credential, values["client_id"], None)
            if converting:
                file_path = json.loads(payload)
                if not isinstance(file_path, str) or not file_path:
                    self.reply(502, {"error": "spotDL did not produce audio"})
                    return
                self.server.pairing.remember(credential, values["client_id"], file_path)
            self.send_response(response.status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            began_response = True
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except (OSError, ValueError, http.client.HTTPException):
            if not began_response:
                self.reply(503, {"error": "spotDL is unavailable"})
        finally:
            connection.close()
            if converting:
                self.server.conversions.release()

    def reply(self, status, message):
        data = json.dumps(message).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


def addresses():
    def private_lan(address):
        valid_ranges = ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16")
        return any(ipaddress.ip_address(address) in ipaddress.ip_network(subnet) for subnet in valid_ranges)

    options = []
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        try:
            # This selects a local route without transmitting network data.
            probe.connect(("192.0.2.1", 80))
            options.append(probe.getsockname()[0])
        except OSError:
            pass
    try:
        options.extend(socket.gethostbyname_ex(socket.gethostname())[2])
    except OSError:
        pass
    return list(dict.fromkeys(address for address in options if private_lan(address)))


def launch():
    import tkinter as tk
    from tkinter import messagebox, ttk

    root = tk.Tk()
    root.title("Muuzy Companion")
    root.minsize(410, 280)
    frame = ttk.Frame(root, padding=23)
    frame.pack(fill="both", expand=True)
    found = addresses()
    bind_address = tk.StringVar(value=found[0] if found else "")
    public_address = tk.StringVar()
    pairing_code = tk.StringVar()
    status = tk.StringVar(value="Choose your Wi-Fi address and start the companion.")
    pairing = Pairing()
    server = None
    process = None

    def stop():
        nonlocal server, process
        if server:
            server.shutdown()
            server.server_close()
            server = None
        if process and process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        process = None
        pairing.revoke()
        public_address.set("")
        pairing_code.set("")
        status.set("Stopped")
        button.configure(text="Start")

    def start():
        nonlocal server, process
        if server:
            stop()
            return
        host = bind_address.get()
        if host not in addresses():
            messagebox.showerror("Muuzy Companion", "Choose a private PC network address.")
            return
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            upstream = sock.getsockname()[1]
        try:
            server = CompanionServer((host, PORT), upstream, pairing)
            STATE_DIR.mkdir(exist_ok=True)
            with LOG.open("w", encoding="utf-8") as log:
                # The upstream engine and all its endpoints stay bound to the PC.
                process = subprocess.Popen(
                    [sys.executable, "-c", "import webbrowser; webbrowser.open=lambda *a, **k: False;"
                     "from spotdl.console import console_entry_point; console_entry_point()",
                     "web", "--host", "127.0.0.1", "--port", str(upstream), "--keep-alive", "--format", "mp3",
                     "--threads", "3"],
                    stdout=log, stderr=subprocess.STDOUT,
                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                )
            threading.Thread(target=server.serve_forever, daemon=True).start()
        except OSError as error:
            if server:
                server.server_close()
                server = None
            messagebox.showerror("Muuzy Companion", str(error))
            return
        public_address.set(f"http://{host}:{PORT}")
        pairing_code.set(pairing.rotate())
        status.set("Starting spotDL")
        button.configure(text="Stop")

    def refresh():
        if process:
            if process.poll() is not None:
                status.set(f"spotDL stopped. See {LOG}")
            elif server:
                try:
                    health = http.client.HTTPConnection("127.0.0.1", server.upstream_port, timeout=0.25)
                    try:
                        health.request("GET", "/api/version")
                        ready = health.getresponse().status == 200
                    finally:
                        health.close()
                except (OSError, http.client.HTTPException):
                    ready = False
                if ready:
                    with pairing.lock:
                        active = pairing.token_hash is not None
                        expired = time.monotonic() >= pairing.expires
                    status.set("iPhone paired" if active else "Ready to pair")
                    if expired:
                        pairing_code.set("Use New Code")
        root.after(1000, refresh)

    def new_code():
        if server:
            pairing_code.set(pairing.rotate())

    def close():
        stop()
        root.destroy()

    ttk.Label(frame, text="Muuzy Companion", font=("Segoe UI", 19, "bold")).pack(anchor="w", pady=(0, 12))
    ttk.Combobox(frame, textvariable=bind_address, values=found, state="readonly").pack(fill="x")
    ttk.Label(frame, textvariable=public_address, font=("Segoe UI", 13)).pack(anchor="w", pady=(10, 4))
    ttk.Label(frame, textvariable=pairing_code, font=("Consolas", 24, "bold")).pack(anchor="w")
    ttk.Label(frame, textvariable=status, wraplength=380).pack(anchor="w", pady=(8, 12))
    actions = ttk.Frame(frame)
    actions.pack(fill="x")
    button = ttk.Button(actions, text="Start", command=start)
    button.pack(side="left")
    ttk.Button(actions, text="New Code", command=new_code).pack(side="left", padx=8)
    ttk.Button(actions, text="Unpair", command=lambda: pairing_code.set(pairing.revoke()) if server else None).pack(side="left")
    root.protocol("WM_DELETE_WINDOW", close)
    refresh()
    root.mainloop()


if __name__ == "__main__":
    launch()
