"""Start the loopback spotDL worker from source or the packaged executable."""
import sys
import webbrowser
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path


def command(port, log_path):
    entry = [] if getattr(sys, "frozen", False) else [str(Path(__file__).with_name("companion.py"))]
    return [sys.executable, *entry, "--spotdl-engine", str(port), str(log_path)]


def run(port, log_path, options=()):
    if not 0 < port <= 65535:
        raise ValueError("Invalid spotDL port")
    with Path(log_path).open("a", encoding="utf-8", buffering=1) as log:
        with redirect_stdout(log), redirect_stderr(log):
            try:
                from spotdl.console import console_entry_point
                from spotdl.utils.config import get_web_ui_path
                from spotdl.utils.console import generate_initial_config
                from spotdl.utils.ffmpeg import download_ffmpeg, is_ffmpeg_installed

                if not (get_web_ui_path() / "assets").is_dir():
                    raise RuntimeError("The spotDL web assets are missing.")
                if not options and not is_ffmpeg_installed():
                    log.write("Downloading FFmpeg for the first run.\n")
                    generate_initial_config()
                    download_ffmpeg()

                webbrowser.open = lambda *args, **kwargs: False
                sys.argv = [sys.argv[0], "web", "--host", "127.0.0.1", "--port", str(port),
                            "--keep-alive", "--format", "mp3", "--threads", "3", *options]
                console_entry_point()
            except Exception:
                import traceback
                traceback.print_exc(file=log)
                return 1
    return 0
