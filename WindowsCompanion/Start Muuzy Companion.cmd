@echo off
cd /d "%~dp0"
if exist ".venv\Scripts\python.exe" goto install
py -3.12 -m venv .venv
if errorlevel 1 python -m venv .venv
if errorlevel 1 goto failed
:install
if exist ".venv\.commit-v1-ready" goto launch
".venv\Scripts\python.exe" -m pip install "spotdl==4.6.0" "Pillow>=11,<13"
if errorlevel 1 goto failed
".venv\Scripts\python.exe" -m spotdl --download-ffmpeg
if errorlevel 1 goto failed
type nul > ".venv\.commit-v1-ready"
:launch
start "" ".venv\Scripts\pythonw.exe" companion.py
exit /b
:failed
echo Setup failed. Install Python 3.12 for Windows, then run this file again.
pause
exit /b 1
