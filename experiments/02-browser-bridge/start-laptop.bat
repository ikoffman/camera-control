@echo off
chcp 65001 >nul
cd /d "%~dp0"
python -m pip install --quiet websockets pyautogui cryptography
start "" http://localhost:8765
python bridge.py
pause
