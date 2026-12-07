"""Build the single-file x64 Windows Companion from a Windows Python environment."""
from importlib.metadata import requires
from pathlib import Path

import PyInstaller.__main__
from packaging.requirements import Requirement
from PIL import Image, ImageOps
import yt_dlp

ROOT = Path(__file__).resolve().parent
ICON = Path.cwd() / "build" / "Muuzy.ico"
ICON.parent.mkdir(exist_ok=True)
with Image.open(ROOT / "Muuzy.png") as image:
    square = ImageOps.pad(image.convert("RGB"), (256, 256), color="#141720")
    square.save(ICON, sizes=[(16, 16), (32, 32), (48, 48), (128, 128), (256, 256)])

# Follow spotDL's executable build for plugin discovery and its bundled web assets.
modules = {Requirement(dependency).name for dependency in requires("spotdl") or []}
modules -= {"beautifulsoup4", "python-slugify", "soundcloud-v2", "datastar-py", "yt-dlp"}
modules.update({"bs4", "slugify", "soundcloud", "datastar_py", "yt_dlp", "spotapi", "curl_cffi", "spotdl"})

PyInstaller.__main__.run([
    str(ROOT / "companion.py"),
    "--onefile",
    "--windowed",
    "--clean",
    "--noconfirm",
    "--name", "Muuzy-Companion",
    "--icon", str(ICON),
    "--add-data", f"{ROOT / 'Muuzy.png'}:.",
    "--additional-hooks-dir", str(Path(yt_dlp.__file__).parent / "__pyinstaller"),
    "--recursive-copy-metadata", "spotdl",
    *[f"--collect-all={module}" for module in sorted(modules)],
])
