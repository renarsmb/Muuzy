"""Paired LAN companion for Muuzy. spotDL runs on loopback behind this server."""
import hashlib
import hmac
import http.client
import ipaddress
import json
import multiprocessing
import re
import secrets
import socket
import sys
import threading
import time
from collections import defaultdict, deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlencode, urlsplit

from commit_status import CommitLog, TRANSFER_ID, Transfer, cover_url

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
        self.files = defaultdict(dict)
        self.attempts = defaultdict(deque)
        self.phone_attempts = defaultdict(deque)
        self.phone_requests = {}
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
            self.phone_requests.clear()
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
            return 200, self._issue_token()

    def _issue_token(self):
        self.expires = 0
        token = secrets.token_urlsafe(32)
        self.token_hash = hashlib.sha256(token.encode()).digest()
        self.clients.clear()
        self.files.clear()
        self.phone_requests.clear()
        return token

    def request_phone_code(self, ip):
        with self.lock:
            now = time.monotonic()
            attempts = self.phone_attempts[ip]
            while attempts and now - attempts[0] > 60:
                attempts.popleft()
            self.phone_requests = {key: request for key, request in self.phone_requests.items()
                                   if request["until"] > now}
            if len(attempts) >= 5 or len(self.phone_requests) >= 30:
                return None
            attempts.append(now)
            used = {request["code"] for request in self.phone_requests.values()}
            while True:
                code = f"{secrets.randbelow(1_000_000):06}"
                if code not in used:
                    break
            key = secrets.token_urlsafe(32)
            self.phone_requests[key] = {"code": code, "until": now + 180, "ip": ip, "token": None}
            return {"request_id": key, "code": code}

    def approve_phone(self, code):
        with self.lock:
            now = time.monotonic()
            for key, request in self.phone_requests.items():
                if request["until"] > now and request["token"] is None and hmac.compare_digest(code, request["code"]):
                    token = self._issue_token()
                    request["token"] = token
                    self.phone_requests[key] = request
                    return True
            return False

    def phone_status(self, ip, key):
        with self.lock:
            request = self.phone_requests.get(key)
            if request and request["ip"] == ip and time.monotonic() < request["until"]:
                return request["token"], True
            return None, False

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

    def transfer_for_file(self, credential, client, file_path):
        with self.lock:
            if self.token_hash == credential:
                return self.files.get(client, {}).get(file_path)
        return None

    def remember(self, credential, client, file_path, transfer_id=None):
        with self.lock:
            if self.token_hash == credential:
                self.clients.add(client)
                if file_path:
                    self.files[client][file_path] = transfer_id


class CompanionServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, address, upstream_port, pairing, commit_log=None):
        self.upstream_port = upstream_port
        self.pairing = pairing
        self.commit_log = commit_log if commit_log is not None else CommitLog()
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
        if method == "POST" and url.path == "/pair/request":
            request = pairing.request_phone_code(self.client_address[0])
            if request:
                self.reply(200, request)
            else:
                self.reply(429, {"error": "Too many pairing requests"})
            return
        if method == "GET" and url.path == "/pair/status":
            token, pending = pairing.phone_status(self.client_address[0], params.get("request_id", [""])[0])
            if pending:
                self.reply(200, {"token": token})
            else:
                self.reply(404, {"error": "Pairing request expired"})
            return
        credential = pairing.authenticate(self.headers.get("Authorization", ""))
        if credential is None:
            self.reply(401, {"error": "Pairing required"})
            return

        endpoint = (method, url.path)
        get = lambda key: params.get(key, [""])[0]
        client = get("client_id")
        transfer_id = None
        if endpoint == ("POST", "/transfers") and pairing.has_client(credential, client):
            self.register_transfers(client)
            return
        if endpoint == ("POST", "/transfers/receipt") and pairing.has_client(credential, client):
            transfer_id = get("transfer_id")
            row = self.server.commit_log.get(transfer_id)
            if row is None or row.client != client or get("result") not in {"installed", "failed"}:
                self.reply(404, {"error": "Transfer unavailable"})
            else:
                state = "Installed" if get("result") == "installed" else "Failed"
                if row.state in {"Sending", "Awaiting iPhone"} or state == "Failed":
                    self.server.commit_log.update(transfer_id, state)
                self.reply(200, {})
            return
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
            requested_id = get("transfer_id")
            transfer_id = requested_id if TRANSFER_ID.fullmatch(requested_id) else f"{client}_{link.rsplit('/', 1)[-1]}"
            row = self.server.commit_log.get(transfer_id)
            if row and row.client != client:
                self.reply(404, {"error": "Transfer unavailable"})
                return
            if row is None:
                self.server.commit_log.register([Transfer(transfer_id, client, "Spotify track")])
        elif endpoint == ("GET", "/api/download/file") and pairing.has_file(credential, client, get("file")):
            upstream = {"client_id": client, "file": get("file")}
            transfer_id = pairing.transfer_for_file(credential, client, get("file"))
        else:
            self.reply(404, {"error": "Request unavailable"})
            return
        self.forward(method, url.path, upstream, credential, transfer_id)

    def register_transfers(self, client):
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 1_000_000:
                raise ValueError()
            entries = json.loads(self.rfile.read(size))
            if not isinstance(entries, list) or not entries or len(entries) > 1000:
                raise ValueError()
            rows = []
            for entry in entries:
                identifier = entry["id"]
                title = entry["title"]
                artist = entry.get("artist", "")
                if (not isinstance(identifier, str) or not TRANSFER_ID.fullmatch(identifier)
                        or not isinstance(title, str) or not isinstance(artist, str)):
                    raise ValueError()
                rows.append(Transfer(identifier, client, title[:160], artist[:120], cover_url(entry.get("cover"))))
        except (ValueError, KeyError, TypeError, AttributeError):
            self.reply(400, {"error": "Invalid transfer list"})
            return
        self.server.commit_log.register(rows)
        self.reply(200, {})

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

    def forward(self, method, path, values, credential, transfer_id=None):
        converting = path == "/api/download/url"
        log = self.server.commit_log
        connection = http.client.HTTPConnection("127.0.0.1", self.server.upstream_port, timeout=300)
        began_response = False
        if converting:
            self.server.conversions.acquire()
            log.update(transfer_id, "Preparing")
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
                length = response.getheader("Content-Length", "")
                total = int(length) if length.isdigit() else 0
                sent = 0
                log.update(transfer_id, "Sending", progress=0.0 if total else None)
                while chunk := response.read(64 * 1024):
                    self.wfile.write(chunk)
                    sent += len(chunk)
                    if total:
                        log.update(transfer_id, "Sending", progress=min(sent / total, 1))
                if total and sent < total:
                    log.update(transfer_id, "Failed")
                else:
                    log.update(transfer_id, "Awaiting iPhone")
                return

            if not 200 <= response.status < 300:
                log.update(transfer_id, "Failed")
                self.reply(response.status, {"error": "spotDL could not complete this request"})
                return
            payload = response.read(16 * 1024 * 1024 + 1)
            if len(payload) > 16 * 1024 * 1024:
                log.update(transfer_id, "Failed")
                self.reply(502, {"error": "Response too large"})
                return
            if path == "/api/connect":
                self.server.pairing.remember(credential, values["client_id"], None)
            if converting:
                file_path = json.loads(payload)
                if not isinstance(file_path, str) or not file_path:
                    log.update(transfer_id, "Failed")
                    self.reply(502, {"error": "spotDL did not produce audio"})
                    return
                self.server.pairing.remember(credential, values["client_id"], file_path, transfer_id)
                row = log.get(transfer_id)
                name = Path(file_path.replace("\\", "/")).stem if row and row.title == "Spotify track" else None
                log.update(transfer_id, "Ready to send", title=name)
            self.send_response(response.status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            began_response = True
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError):
            log.update(transfer_id, "Failed")
        except (OSError, ValueError, http.client.HTTPException):
            log.update(transfer_id, "Failed")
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
    from dashboard import launch_dashboard
    launch_dashboard(CompanionServer, Pairing, addresses, PORT, STATE_DIR, LOG)


if __name__ == "__main__":
    multiprocessing.freeze_support()
    if sys.argv[1:2] == ["--spotdl-engine"]:
        from engine import run
        sys.exit(run(int(sys.argv[2]), sys.argv[3], sys.argv[4:]))
    launch()
