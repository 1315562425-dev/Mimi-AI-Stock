@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist "logs" mkdir logs

if not exist ".venv\Scripts\pythonw.exe" (
    echo [%date% %time%] 未找到虚拟环境 .venv\Scripts\pythonw.exe >> logs\startup_error.log
    echo 未找到虚拟环境 .venv，请先配置依赖！
    pause
    exit /b 1
)

start "" ".venv\Scripts\pythonw.exe" main.py
if errorlevel 1 (
    echo [%date% %time%] 启动 main.py 失败 >> logs\startup_error.log
    ".venv\Scripts\python.exe" main.py 2>> logs\startup_error.log
    pause
)
