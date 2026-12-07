"""Track the last confirmed state of each transfer shown on the Commit page."""
import json
import re
import threading
from dataclasses import asdict, dataclass, replace
from pathlib import Path
from urllib.parse import urlsplit

TRANSFER_ID = re.compile(r"[A-Za-z0-9_-]{1,120}\Z")
FINAL_STATES = {"Installed", "Failed", "Interrupted"}


def cover_url(value):
    if not isinstance(value, str) or len(value) > 1024:
        return None
    try:
        parts = urlsplit(value)
        if parts.scheme == "https" and parts.netloc.lower() in {
            "i.scdn.co", "mosaic.scdn.co", "image-cdn-ak.spotifycdn.com", "image-cdn-fa.spotifycdn.com"
        }:
            return value
    except ValueError:
        pass
    return None


@dataclass(frozen=True)
class Transfer:
    id: str
    client: str
    title: str
    artist: str = ""
    cover: str | None = None
    state: str = "Queued"
    progress: float | None = None


class CommitLog:
    def __init__(self, path=None):
        self.path = Path(path) if path else None
        self.lock = threading.Lock()
        self.rows = {}
        if self.path:
            try:
                for item in json.loads(self.path.read_text(encoding="utf-8")):
                    row = Transfer(**item)
                    if row.state not in FINAL_STATES and row.state != "Awaiting iPhone":
                        row = replace(row, state="Interrupted", progress=None)
                    self.rows[row.id] = row
            except (OSError, ValueError, TypeError):
                self.rows = {}

    def snapshot(self):
        with self.lock:
            return list(reversed(self.rows.values()))

    def get(self, identifier):
        with self.lock:
            return self.rows.get(identifier)

    def register(self, rows):
        with self.lock:
            for row in rows:
                self.rows.setdefault(row.id, row)
            self._save()

    def update(self, identifier, state, *, progress=None, title=None):
        with self.lock:
            row = self.rows.get(identifier)
            if row is None or row.state in FINAL_STATES:
                return
            # The acknowledgement can arrive before the proxy finishes its final write.
            self.rows[identifier] = replace(row, state=state, progress=progress,
                                            title=title or row.title)
            if state != row.state:
                self._save()

    def interrupt(self):
        with self.lock:
            for key, row in self.rows.items():
                if row.state not in FINAL_STATES and row.state != "Awaiting iPhone":
                    self.rows[key] = replace(row, state="Interrupted", progress=None)
            self._save()

    def _save(self):
        if not self.path:
            return
        staged = self.path.with_suffix(".tmp")
        try:
            staged.parent.mkdir(parents=True, exist_ok=True)
            staged.write_text(json.dumps([asdict(row) for row in self.rows.values()], ensure_ascii=False),
                              encoding="utf-8")
            staged.replace(self.path)
        except OSError:
            # The live dashboard still works if the history folder is unavailable.
            pass
