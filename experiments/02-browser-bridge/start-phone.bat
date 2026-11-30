@echo off
chcp 65001 >nul
cd /d "%~dp0"
python -m pip install --quiet websockets pyautogui cryptography
python bridge.py --phone
pause
