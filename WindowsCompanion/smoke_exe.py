import ctypes
import os
import subprocess
import time
from pathlib import Path

app = Path("dist/Muuzy-Companion.exe").resolve()
log = Path(os.environ["RUNNER_TEMP"]) / "muuzy-engine-check.log"

try:
    code = subprocess.run([str(app), "--spotdl-engine", "18800", str(log), "--help"], timeout=100)
    output = log.read_text(encoding="utf-8", errors="replace")
    if code.returncode or "--keep-alive" not in output or "Traceback" in output:
        print(f"::error::{output[-3500:].replace(chr(10), ' ')}")
        raise SystemExit("Packaged spotDL failed to start.")
    print("Bundled spotDL started and loaded its assets.")
except subprocess.TimeoutExpired:
    raise SystemExit("The packaged spotDL check timed out.")

user32 = ctypes.windll.user32
user32.FindWindowW.restype = ctypes.c_void_p
user32.FindWindowW.argtypes = [ctypes.c_wchar_p, ctypes.c_wchar_p]
user32.PostMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p]
process = subprocess.Popen([str(app)])
try:
    for _ in range(120):
        handle = user32.FindWindowW(None, "Muuzy Companion")
        if handle:
            break
        if process.poll() is not None:
            raise RuntimeError(f"Launcher exited with {process.returncode}")
        time.sleep(0.5)
    else:
        raise RuntimeError("The Commit window never opened.")
    user32.PostMessageW(handle, 0x0010, None, None)
    if process.wait(timeout=20):
        raise RuntimeError("The Companion did not close cleanly.")
    print("The Windows Commit window opened and closed normally.")
finally:
    if process.poll() is None:
        process.terminate()
        process.wait(timeout=10)
