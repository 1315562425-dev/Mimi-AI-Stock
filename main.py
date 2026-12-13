"""咪咪 AI 选股系统 V2.0 桌面软件入口（支持单实例保护与启动异常日志）。"""
from __future__ import annotations

import os
import sys
import traceback
from datetime import datetime

# pythonw.exe 无控制台时 sys.stdout/sys.stderr 为 None，会导致 tqdm 等库报 NoneType.write 错误
if sys.stdout is None:
    sys.stdout = open(os.devnull, "w", encoding="utf-8")
if sys.stderr is None:
    sys.stderr = open(os.devnull, "w", encoding="utf-8")

from PySide6.QtNetwork import QLocalServer, QLocalSocket
from PySide6.QtWidgets import QApplication, QMessageBox

from config.settings import APP_NAME, APP_VERSION, LOG_DIR, get_settings
from core.logger import get_logger, setup_logging
from data.repository import MarketRepository
from database.db import get_db
from ui.main_window import MainWindow

SINGLE_INSTANCE_KEY = "MimiAIStock_V2_SingleInstance"


def _install_excepthook() -> None:
    def _hook(exc_type, exc_value, exc_tb):
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        err_text = "".join(traceback.format_exception(exc_type, exc_value, exc_tb))
        try:
            get_logger("main").critical("未捕获异常:\n%s", err_text)
        except Exception:
            pass
        with (LOG_DIR / "startup_error.log").open("a", encoding="utf-8") as f:
            f.write(f"\n[{datetime.now():%Y-%m-%d %H:%M:%S}]\n{err_text}\n")
        if QApplication.instance():
            QMessageBox.critical(None, f"{APP_NAME} 启动/运行错误", f"发生异常，详情已记录至 logs/startup_error.log：\n{exc_value}")

    sys.excepthook = _hook


def _notify_existing_instance() -> bool:
    sock = QLocalSocket()
    sock.connectToServer(SINGLE_INSTANCE_KEY)
    if sock.waitForConnected(400):
        sock.write(b"ACTIVATE")
        sock.flush()
        sock.waitForBytesWritten(300)
        sock.disconnectFromServer()
        return True
    return False


def main() -> int:
    setup_logging()
    _install_excepthook()
    app = QApplication(sys.argv)
    app.setApplicationName(APP_NAME)
    app.setApplicationVersion(APP_VERSION)

    # 单实例检查：如果已运行则唤醒原窗口并退出
    if _notify_existing_instance():
        get_logger("main").info("检测到软件已在运行，已唤醒现有窗口并退出重复实例")
        return 0

    QLocalServer.removeServer(SINGLE_INSTANCE_KEY)
    server = QLocalServer()
    server.listen(SINGLE_INSTANCE_KEY)

    get_settings()
    db = get_db()
    repo = MarketRepository(db)
    win = MainWindow(db, repo)

    def _on_new_conn():
        conn = server.nextPendingConnection()
        if conn:
            conn.waitForReadyRead(200)
            conn.close()
        win.showNormal()
        win.raise_()
        win.activateWindow()

    server.newConnection.connect(_on_new_conn)
    win.show()
    rc = app.exec()
    server.close()
    db.close()
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
