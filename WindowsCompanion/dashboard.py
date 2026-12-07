"""Native Windows interface for the Muuzy companion."""
import http.client
import io
import queue
import socket
import subprocess
import sys
import threading
import tkinter as tk
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tkinter import font, messagebox, ttk
from urllib.request import HTTPRedirectHandler, build_opener

from commit_status import CommitLog

try:
    from PIL import Image, ImageOps, ImageTk
except ImportError:
    Image = ImageOps = ImageTk = None

BACKGROUND = "#181b23"
SIDEBAR = "#141720"
PANEL = "#242938"
CARD = "#2b3245"
BORDER = "#41495e"
TEXT = "#f4f4fa"
MUTED = "#a9b0c5"
DIM = "#818aa2"
ACCENT = "#a9baff"
GREEN = "#9ce3bf"
RED = "#ffb0ac"
YELLOW = "#f5d399"
ACTIVE = {"Queued", "Preparing", "Ready to send", "Sending", "Awaiting iPhone"}


def rounded(canvas, x, y, width, height, radius, *, fill, outline=None):
    points = [
        x+radius, y, x+radius, y, x+width-radius, y, x+width-radius, y,
        x+width, y, x+width, y+radius, x+width, y+radius, x+width, y+height-radius,
        x+width, y+height-radius, x+width, y+height, x+width-radius, y+height,
        x+width-radius, y+height, x+radius, y+height, x+radius, y+height,
        x, y+height, x, y+height-radius, x, y+height-radius, x, y+radius,
        x, y+radius, x, y,
    ]
    return canvas.create_polygon(points, smooth=True, splinesteps=20, fill=fill, outline=outline)


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


class CoverImages:
    def __init__(self):
        self.items = {}
        self.pending = set()
        self.results = queue.Queue()
        self.executor = ThreadPoolExecutor(max_workers=3)

    def get(self, url):
        if not url or Image is None:
            return None
        if url not in self.items and url not in self.pending:
            self.pending.add(url)
            self.executor.submit(self.fetch, url)
        return self.items.get(url)

    def fetch(self, url):
        image = None
        try:
            with build_opener(NoRedirect).open(url, timeout=7) as response:
                data = response.read(2_000_001)
            if len(data) <= 2_000_000:
                with Image.open(io.BytesIO(data)) as decoded:
                    if decoded.width * decoded.height <= 9_000_000:
                        image = ImageOps.fit(decoded.convert("RGB"), (48, 48))
        except (OSError, ValueError):
            pass
        self.results.put((url, image))

    def receive(self):
        changed = False
        while not self.results.empty():
            url, image = self.results.get_nowait()
            self.pending.remove(url)
            self.items[url] = ImageTk.PhotoImage(image) if image is not None else None
            changed = True
        return changed

    def close(self):
        self.executor.shutdown(wait=False, cancel_futures=True)


class Dashboard:
    def __init__(self, root, server_type, pairing_type, addresses, port, state_dir, log_path, *, preview=False):
        self.root = root
        self.server_type = server_type
        self.addresses = addresses
        self.port = port
        self.state_dir = state_dir
        self.log_path = log_path
        self.pairing = pairing_type()
        self.transfers = CommitLog(None if preview else state_dir / "transfers.json")
        self.covers = CoverImages()
        self.server = None
        self.process = None
        self.preview = preview
        self.section = "Commit"
        self.filter = "All"
        self.rows = []
        self.pending_draw = False
        found = addresses()
        self.bind_address = tk.StringVar(value=found[0] if found else "")
        self.public_address = tk.StringVar(value="Start the server to get an address")
        self.pairing_code = tk.StringVar(value="— — — — — —")
        self.server_status = tk.StringVar(value="Online" if preview else "Offline")
        self.connection_status = tk.StringVar(value="iPhone paired" if preview else "Server offline")
        self.commit_status = tk.StringVar(value="No transfers yet")
        self.nav_buttons = {}
        self.filter_buttons = {}
        self.addresses_found = found

        root.title("Muuzy Companion")
        root.geometry("1000x660")
        root.minsize(720, 470)
        root.configure(bg=BACKGROUND)
        root.protocol("WM_DELETE_WINDOW", self.close)

        self.title_font = font.Font(family="Segoe UI", size=22, weight="bold")
        self.song_font = font.Font(family="Segoe UI", size=11, weight="bold")
        self.artist_font = font.Font(family="Segoe UI", size=10)
        self.status_font = font.Font(family="Segoe UI", size=9, weight="bold")

        rail = tk.Frame(root, bg=SIDEBAR, width=184, highlightthickness=1,
                        highlightbackground="#232837", bd=0)
        rail.pack(side="left", fill="y")
        rail.pack_propagate(False)

        self.logo = self.read_logo()
        logo = tk.Label(rail, image=self.logo, text="Muuzy" if not self.logo else "",
                        bg=SIDEBAR, fg=TEXT, font=self.title_font)
        logo.pack(anchor="w", padx=23, pady=(23, 24))
        for page in ("Commit", "Pairing"):
            button = self.button(rail, page, lambda item=page: self.show(item), bg=SIDEBAR, anchor="w")
            button.pack(fill="x", padx=13, pady=3)
            self.nav_buttons[page] = button

        server_pill = tk.Frame(rail, bg=PANEL, highlightthickness=1, highlightbackground=BORDER)
        server_pill.pack(side="bottom", fill="x", padx=13, pady=18)
        self.power = self.button(server_pill, "⏻", self.server_action, bg="#394974", padx=10, pady=8)
        self.power.pack(side="left", padx=(7, 9), pady=8)
        copy = tk.Frame(server_pill, bg=PANEL)
        copy.pack(side="left", fill="x")
        tk.Label(copy, text="Server", bg=PANEL, fg=TEXT, font=self.song_font).pack(anchor="w")
        tk.Label(copy, textvariable=self.server_status, bg=PANEL, fg=MUTED,
                 font=self.artist_font).pack(anchor="w")

        self.body = tk.Frame(root, bg=BACKGROUND)
        self.body.pack(side="left", fill="both", expand=True)
        self.commit = tk.Frame(self.body, bg=BACKGROUND)
        self.pair = tk.Frame(self.body, bg=BACKGROUND)
        self.build_commit()
        self.build_pair()
        self.show("Commit")
        self.refresh()

    def read_logo(self):
        try:
            return tk.PhotoImage(file=Path(__file__).with_name("Muuzy.png"))
        except tk.TclError:
            return None

    def button(self, parent, text, action, *, bg=PANEL, fg=TEXT, padx=14, pady=8, anchor="center"):
        return tk.Button(parent, text=text, command=action, bg=bg, fg=fg, anchor=anchor,
                         activebackground="#455379", activeforeground=TEXT, cursor="hand2",
                         relief="flat", bd=0, highlightthickness=1, highlightbackground=bg,
                         highlightcolor=ACCENT, padx=padx, pady=pady, font=self.song_font)

    def build_commit(self):
        top = tk.Frame(self.commit, bg=BACKGROUND)
        top.pack(fill="x", padx=27, pady=(22, 14))
        left = tk.Frame(top, bg=BACKGROUND)
        left.pack(side="left", fill="x", expand=True)
        tk.Label(left, text="Commit", bg=BACKGROUND, fg=TEXT, font=self.title_font).pack(anchor="w")
        tk.Label(left, textvariable=self.commit_status, bg=BACKGROUND, fg=MUTED,
                 font=self.artist_font).pack(anchor="w", pady=(1, 0))

        summary = tk.Frame(top, bg=PANEL, highlightthickness=1, highlightbackground=BORDER)
        summary.pack(side="right", padx=(10, 0), pady=(2, 0))
        self.connection_dot = tk.Label(summary, text="●", bg=PANEL, fg=DIM, font=self.status_font)
        self.connection_dot.pack(side="left", padx=(11, 6), pady=8)
        connection = self.button(summary, "", lambda: self.show("Pairing"), padx=0, pady=0)
        connection.configure(textvariable=self.connection_status, font=self.artist_font)
        connection.pack(side="left", padx=(0, 12), pady=8)

        filters = tk.Frame(self.commit, bg=BACKGROUND)
        filters.pack(fill="x", padx=27, pady=(1, 13))
        for label in ("All", "In progress", "Installed", "Needs attention"):
            button = self.button(filters, label, lambda value=label: self.choose_filter(value),
                                 bg=PANEL, padx=12, pady=6)
            button.pack(side="left", padx=(0, 7))
            self.filter_buttons[label] = button

        viewport = tk.Frame(self.commit, bg=BACKGROUND)
        viewport.pack(fill="both", expand=True, padx=(27, 15), pady=(0, 14))
        self.cards = tk.Canvas(viewport, bg=BACKGROUND, highlightthickness=0, bd=0)
        scrollbar = ttk.Scrollbar(viewport, orient="vertical", command=self.cards.yview)
        scrollbar.pack(side="right", fill="y")
        self.cards.pack(side="left", fill="both", expand=True)
        self.cards.configure(yscrollcommand=scrollbar.set)
        self.cards.bind("<Configure>", lambda _: self.request_draw())
        self.cards.bind("<MouseWheel>", lambda event: self.cards.yview_scroll(
            -max(1, abs(event.delta) // 120) if event.delta > 0 else max(1, abs(event.delta) // 120), "units"))
        for button, amount in ((4, -1), (5, 1)):
            self.cards.bind(f"<Button-{button}>", lambda _, value=amount: self.cards.yview_scroll(value, "units"))
        self.choose_filter("All")

    def build_pair(self):
        form = tk.Frame(self.pair, bg=BACKGROUND)
        form.pack(fill="both", expand=True, padx=27, pady=22)
        tk.Label(form, text="Pairing", bg=BACKGROUND, fg=TEXT, font=self.title_font).pack(anchor="w")
        tk.Label(form, text="Connect your iPhone on the same Wi-Fi network.", bg=BACKGROUND, fg=MUTED,
                 font=self.artist_font).pack(anchor="w", pady=(4, 19))
        group = tk.Frame(form, bg=PANEL, highlightthickness=1, highlightbackground=BORDER, padx=19, pady=17)
        group.pack(fill="x")
        tk.Label(group, text="PC network address", bg=PANEL, fg=MUTED, font=self.artist_font).pack(anchor="w")
        self.network_choice = ttk.Combobox(group, textvariable=self.bind_address, state="readonly",
                                           values=self.addresses_found, width=23)
        self.network_choice.pack(anchor="w", pady=(5, 16))
        tk.Label(group, textvariable=self.public_address, bg=PANEL, fg=TEXT, font=self.song_font).pack(anchor="w")
        tk.Label(group, textvariable=self.pairing_code, bg=PANEL, fg=ACCENT,
                 font=("Consolas", 23, "bold")).pack(anchor="w", pady=(8, 12))
        actions = tk.Frame(group, bg=PANEL)
        actions.pack(fill="x")
        self.start_button = self.button(actions, "Start Server", self.start_or_stop, bg="#3d4d77")
        self.start_button.pack(side="left", padx=(0, 8))
        self.new_code_button = self.button(actions, "New Code", self.new_code, bg=CARD)
        self.new_code_button.pack(side="left", padx=(0, 8))
        self.unpair_button = self.button(actions, "Unpair", self.unpair, bg=CARD)
        self.unpair_button.pack(side="left")
        tk.Label(form, textvariable=self.connection_status, bg=BACKGROUND, fg=MUTED,
                 font=self.artist_font, wraplength=480, justify="left").pack(anchor="w", pady=(13, 0))

    def show(self, section):
        self.section = section
        for button_name, button in self.nav_buttons.items():
            bg = "#313952" if button_name == section else SIDEBAR
            button.configure(bg=bg, highlightbackground=bg,
                             fg=TEXT if button_name == section else MUTED)
        self.commit.pack_forget()
        self.pair.pack_forget()
        (self.commit if section == "Commit" else self.pair).pack(fill="both", expand=True)
        if section == "Commit":
            self.request_draw()

    def choose_filter(self, value):
        self.filter = value
        for label, button in self.filter_buttons.items():
            button.configure(bg="#3a4771" if label == value else PANEL,
                             fg=TEXT if label == value else MUTED)
        self.cards.yview_moveto(0)
        self.request_draw()

    def request_draw(self):
        if not self.pending_draw:
            self.pending_draw = True
            self.root.after_idle(self.draw)

    def fit(self, value, text_font, width):
        if text_font.measure(value) <= width:
            return value
        while value and text_font.measure(value + "…") > width:
            value = value[:-1]
        return value + "…"

    def draw(self):
        self.pending_draw = False
        if self.section != "Commit":
            return
        cards = self.cards
        cards.delete("all")
        rows = [row for row in self.rows if self.filter == "All"
                or (self.filter == "In progress" and row.state in ACTIVE)
                or (self.filter == "Installed" and row.state == "Installed")
                or (self.filter == "Needs attention" and row.state in {"Failed", "Interrupted"})]
        if not rows:
            cards.create_text(0, 19, text="No songs in this view" if self.rows else "No transfers yet",
                              anchor="w", font=self.song_font, fill=TEXT)
            if not self.rows:
                cards.create_text(0, 45, text="Downloads started on your paired iPhone appear here.",
                                  anchor="w", font=self.artist_font, fill=MUTED)
            cards.configure(scrollregion=(0, 0, cards.winfo_width(), cards.winfo_height()))
            return

        width = max(cards.winfo_width() - 9, 300)
        gap = 12
        columns = max(1, width // 168)
        card_width = (width - gap * (columns - 1)) // columns
        card_height = 143
        for index, row in enumerate(rows):
            x = 1 + (index % columns) * (card_width + gap)
            y = 2 + (index // columns) * (card_height + gap)
            self.song_card(cards, row, x, y, card_width, card_height)
        depth = ((len(rows) + columns - 1) // columns) * (card_height + gap)
        cards.configure(scrollregion=(0, 0, width + 5, max(depth, cards.winfo_height())))

    def song_card(self, canvas, row, x, y, width, height):
        rounded(canvas, x, y, width, height, 20, fill=CARD, outline=BORDER)
        art = self.covers.get(row.cover)
        if art:
            canvas.create_image(x+14, y+12, image=art, anchor="nw")
        else:
            rounded(canvas, x+14, y+12, 48, 48, 12, fill="#445275")
            canvas.create_text(x+38, y+35, text="♫", font=("Segoe UI", 21), fill=ACCENT)
        canvas.create_text(x+14, y+70, anchor="nw", text=self.fit(row.title, self.song_font, width-28),
                           font=self.song_font, fill=TEXT)
        canvas.create_text(x+14, y+91, anchor="nw", text=self.fit(row.artist or "—", self.artist_font, width-28),
                           font=self.artist_font, fill=MUTED)
        color = (GREEN if row.state == "Installed" else RED if row.state == "Failed" else
                 YELLOW if row.state in {"Interrupted", "Awaiting iPhone"} else ACCENT)
        status = row.state if row.progress is None else f"{row.state} {row.progress:.0%}"
        badge_width = min(width-28, self.status_font.measure(status) + 22)
        rounded(canvas, x+14, y+115, badge_width, 19, 9, fill="#1e2434")
        canvas.create_text(x+24, y+124, anchor="w", text=status, font=self.status_font, fill=color)

    def server_action(self):
        if self.server:
            self.stop()
        else:
            self.show("Pairing")

    def start_or_stop(self):
        if self.server:
            self.stop()
            return
        host = self.bind_address.get()
        if host not in self.addresses():
            messagebox.showerror("Muuzy Companion", "Choose a private PC network address.")
            return
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            upstream = sock.getsockname()[1]
        try:
            self.server = self.server_type((host, self.port), upstream, self.pairing, self.transfers)
            self.state_dir.mkdir(exist_ok=True)
            with self.log_path.open("w", encoding="utf-8") as log:
                self.process = subprocess.Popen(
                    [sys.executable, "-c", "import webbrowser; webbrowser.open=lambda *a, **k: False;"
                     "from spotdl.console import console_entry_point; console_entry_point()",
                     "web", "--host", "127.0.0.1", "--port", str(upstream), "--keep-alive", "--format", "mp3",
                     "--threads", "3"],
                    stdout=log, stderr=subprocess.STDOUT,
                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                )
            threading.Thread(target=self.server.serve_forever, daemon=True).start()
        except OSError as error:
            if self.server:
                self.server.server_close()
                self.server = None
            messagebox.showerror("Muuzy Companion", str(error))
            return
        self.public_address.set(f"http://{host}:{self.port}")
        self.pairing_code.set(self.pairing.rotate())
        self.connection_status.set("Starting spotDL")
        self.server_status.set("Starting")
        self.start_button.configure(text="Stop Server")
        self.network_choice.configure(state="disabled")

    def stop(self):
        if self.server:
            self.server.shutdown()
            self.server.server_close()
            self.server = None
        if self.process and self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        self.process = None
        self.transfers.interrupt()
        self.pairing.revoke()
        self.public_address.set("Start the server to get an address")
        self.pairing_code.set("— — — — — —")
        self.connection_status.set("Server offline")
        self.server_status.set("Offline")
        self.start_button.configure(text="Start Server")
        self.network_choice.configure(state="readonly")

    def new_code(self):
        if self.server:
            self.pairing_code.set(self.pairing.rotate())

    def unpair(self):
        if self.server:
            self.transfers.interrupt()
            self.pairing_code.set(self.pairing.revoke())

    def refresh_connection(self):
        if self.process is None or self.server is None:
            return
        if self.process.poll() is not None:
            self.transfers.interrupt()
            self.connection_status.set("spotDL stopped")
            self.server_status.set("Offline")
            return
        try:
            health = http.client.HTTPConnection("127.0.0.1", self.server.upstream_port, timeout=0.25)
            try:
                health.request("GET", "/api/version")
                ready = health.getresponse().status == 200
            finally:
                health.close()
        except (OSError, http.client.HTTPException):
            ready = False
        if ready:
            import time
            with self.pairing.lock:
                paired = self.pairing.token_hash is not None
                expired = time.monotonic() >= self.pairing.expires
            self.server_status.set("Online")
            self.connection_status.set("iPhone paired" if paired else "Ready to pair")
            if expired:
                self.pairing_code.set("Use New Code")
        else:
            self.server_status.set("Starting")
            self.connection_status.set("Starting spotDL")

    def refresh(self):
        if not self.preview:
            self.refresh_connection()
        online = self.server_status.get() == "Online"
        self.connection_dot.configure(fg=GREEN if online else DIM)
        button_state = "normal" if self.server else "disabled"
        for button in (self.new_code_button, self.unpair_button):
            button.configure(state=button_state, disabledforeground=DIM)
        rows = self.transfers.snapshot()
        images_changed = self.covers.receive()
        if rows != self.rows or images_changed:
            self.rows = rows
            active = sum(row.state in ACTIVE for row in rows)
            installed = sum(row.state == "Installed" for row in rows)
            attention = len(rows) - active - installed
            subtitle = f"{active} in progress  ·  {installed} installed"
            if attention:
                subtitle += f"  ·  {attention} need attention"
            self.commit_status.set(subtitle if rows else "No transfers yet")
            self.request_draw()
        self.root.after(500, self.refresh)

    def close(self):
        self.stop()
        self.covers.close()
        self.root.destroy()


def launch_dashboard(server_type, pairing_type, addresses, port, state_dir, log_path):
    root = tk.Tk()
    Dashboard(root, server_type, pairing_type, addresses, port, state_dir, log_path)
    root.mainloop()
