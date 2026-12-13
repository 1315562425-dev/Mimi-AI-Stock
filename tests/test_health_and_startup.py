"""启动健康检查、行情失效提示与重启恢复测试。"""
from __future__ import annotations

import os
from pathlib import Path

import pandas as pd

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

from PySide6.QtWidgets import QApplication

from ai.engine import AIAnalyzer
from ai.llm_client import LLMClient
from core.health_check import SystemHealthChecker
from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from reports.daily_review import DailyReviewGenerator
from trading.engine import PaperTradingEngine
from ui.main_window import MainWindow


class _HealthyProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def index_spot(self, is_trading_day=True):
        df = pd.DataFrame([
            {"code": "000001", "name": "上证指数", "price": 3629.1, "pct_chg": 0.5, "change": 18.0, "amount": 5e11},
        ])
        return DataResult(df=df, source="mock", dataset="idx", data_type="delayed")

    def market_activity(self):
        df = pd.DataFrame([{"up": 3000, "down": 1800, "flat": 100, "limit_up": 60, "limit_down": 5, "activity": 55.0, "stat_time": "2026-12-11"}])
        return DataResult(df=df, source="mock", dataset="act", data_type="snapshot")

    def stock_list(self):
        df = pd.DataFrame([{"code": "000001", "name": "平安银行"}, {"code": "600519", "name": "贵州茅台"}])
        return DataResult(df=df, source="mock", dataset="list", data_type="snapshot")


class _BrokenMarketProvider(_HealthyProvider):
    def index_spot(self, is_trading_day=True):
        return DataResult(df=pd.DataFrame(), source="mock", dataset="idx", data_type="delayed", ok=False, error="模拟接口超时")


def test_health_check_and_restart_persistence(tmp_path: Path):
    db_path = tmp_path / "health.db"
    db1 = Database(db_path)
    repo1 = MarketRepository(db1, provider=_HealthyProvider())
    tr1 = PaperTradingEngine(repo1, db1)
    ai1 = AIAnalyzer(db1, client=LLMClient({"provider": "rule"}))
    rev1 = DailyReviewGenerator(repo1, db1, tr1, ai1)

    # 先模拟一笔买入与生成复盘
    ok, msg = tr1.submit_buy(
        "000001", "平安银行", ref_price=12.0, stop_loss=11.4, take_profit=13.2,
        trade_date="2026-12-11", execute_now_price=12.0, prev_close=11.8,
    )
    assert ok, msg
    last_td = repo1.last_completed_trading_day()
    rev1.generate(last_td)
    db1.close()

    # 模拟关闭后重启：不得丢失账户、持仓与复盘
    db2 = Database(db_path)
    repo2 = MarketRepository(db2, provider=_HealthyProvider())
    tr2 = PaperTradingEngine(repo2, db2)
    ai2 = AIAnalyzer(db2, client=LLMClient({"provider": "rule"}))
    rev2 = DailyReviewGenerator(repo2, db2, tr2, ai2)
    checker = SystemHealthChecker(db2, repo2, tr2, ai2, rev2)

    rep = checker.run_all()
    assert rep["market"].ok and rep["market"].status == "正常"
    assert rep["account"].ok and rep["account"].status == "正常"
    assert "持仓 1 只" in rep["account"].detail
    assert rep["trading"].ok and rep["trading"].status == "正常"
    assert rep["review"].ok and rep["review"].status == "已完成"
    assert not rep["ai"].ok and rep["ai"].status == "未连接"  # 本地规则不假装连上云端大模型

    # 测试行情接口失效时的提示机制（不能编造行情）
    bad_repo = MarketRepository(db2, provider=_BrokenMarketProvider())
    bad_checker = SystemHealthChecker(db2, bad_repo, tr2, ai2, rev2)
    bad_mkt = bad_checker.check_market()
    assert not bad_mkt.ok
    assert bad_mkt.status == "异常"
    assert "模拟接口超时" in bad_mkt.detail

    # 验证首页状态栏 UI 更新
    app = QApplication.instance() or QApplication([])
    win = MainWindow(db2, repo2)
    win._apply_health_report(rep)
    assert "正常" in win._status_pills["market"].text()
    assert "已完成" in win._status_pills["review"].text()
    assert "未连接" in win._status_pills["ai"].text()
    win.close()
    db2.close()
    app.processEvents()
