"""PySide6 主窗口冒烟与布局测试：9页导航、多分辨率缩放、折叠导航、代码前导零、完整日期与万元格式。"""
from __future__ import annotations

import os

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")

import pandas as pd
from PySide6.QtWidgets import QApplication, QScrollArea, QTableWidget

from data.provider import DataResult
from data.repository import MarketRepository
from database.db import Database
from ui.main_window import MainWindow
from ui.widgets import fill_table


class _UiMockProvider:
    def trade_calendar(self):
        dates = pd.date_range("2026-01-01", "2026-12-31", freq="B").strftime("%Y-%m-%d").tolist()
        return DataResult(df=pd.DataFrame({"date": dates}), source="mock", dataset="cal", data_type="history")

    def index_spot(self, is_trading_day=True):
        df = pd.DataFrame([{"code": "000001", "name": "上证指数", "price": 3629.0, "pct_chg": 0.5, "change": 18.0, "amount": 5e11}])
        return DataResult(df=df, source="mock", dataset="idx", data_type="delayed", status_label="延迟")

    def market_activity(self):
        df = pd.DataFrame([{"up": 3000, "down": 1800, "flat": 100, "limit_up": 60, "limit_down": 5}])
        return DataResult(df=df, source="mock", dataset="act", data_type="snapshot")


def test_main_window_9_pages_and_responsive():
    app = QApplication.instance() or QApplication([])
    db = Database(":memory:")
    repo = MarketRepository(db, provider=_UiMockProvider())
    win = MainWindow(db, repo)
    win.show()

    expected_nav = [
        "1. 首页", "2. AI选股", "3. 我的持仓", "4. 模拟交易", "5. 策略评估", "6. 系统设置",
    ]
    assert win.stack.count() == 6
    assert [win.nav.item(i).text() for i in range(6)] == expected_nav

    # 验证精简合并标签页完整性
    assert win.tab_recommend.count() == 3
    assert win.tab_holdings.count() == 3
    assert win.tab_trades.count() == 3
    assert win.tab_eval.count() == 4

    # 验证后台量化引擎（板块/龙虎榜/盘中监控）完整保留
    assert hasattr(win, "sectors") and hasattr(win, "lhb") and hasattr(win, "intraday")

    # 验证 860x560, 1024x768, 1366x768, 1920x1080 窗口缩放
    for w, h in ((860, 560), (1024, 768), (1366, 768), (1920, 1080)):
        win.resize(w, h)
        assert win.width() == w and win.height() == h

    # 验证左侧导航栏折叠与展开
    assert win.nav.isVisible()
    win.toggle_sidebar()
    assert not win.nav.isVisible() and win.left_panel.width() == 48
    win.toggle_sidebar()
    assert win.nav.isVisible() and win.left_panel.width() == 180

    # 验证 6 个页面均可切换且包裹 QScrollArea，顶部标题同步更新
    for i in range(6):
        win.nav.setCurrentRow(i)
        assert win.stack.currentIndex() == i
        assert isinstance(win.stack.currentWidget(), QScrollArea)
        assert win.lbl_top_title.text() == win._page_titles[i]

    win.close()
    db.close()
    app.processEvents()


def test_table_leading_zero_full_date_and_wan():
    app = QApplication.instance() or QApplication([])
    tbl = QTableWidget()
    df = pd.DataFrame([
        {"code": 2708, "name": "光洋股份", "trade_date": "2026-12-13", "amount": 1250000.0},
        {"code": "000001", "name": "平安银行", "trade_date": "2026-12-11", "amount": 50000.0},
    ])
    fill_table(
        tbl, df,
        [("code", "代码"), ("name", "名称"), ("trade_date", "日期"), ("amount", "成交额(万元)")],
        wan_cols={"amount"},
    )
    assert tbl.item(0, 0).text() == "002708"
    assert tbl.item(1, 0).text() == "000001"
    assert tbl.item(0, 2).text() == "2026-12-13"
    assert tbl.item(0, 3).text() == "125.00"
    assert tbl.item(1, 3).text() == "5.00"


def test_ashare_color_convention():
    from ui.theme import COLOR_DOWN, COLOR_FLAT, COLOR_UP, COLOR_WARN
    assert COLOR_UP == "#ef4444"    # 红色：上涨/正收益/盈利
    assert COLOR_DOWN == "#22c55e"  # 绿色：下跌/负收益/亏损
    assert COLOR_FLAT == "#9ca3af"  # 灰色：持平
    assert COLOR_WARN == "#f59e0b"  # 橙黄色：警告/等待

    app = QApplication.instance() or QApplication([])
    tbl = QTableWidget()
    df = pd.DataFrame([
        {"code": "600001", "pct_chg": 3.5},
        {"code": "600002", "pct_chg": -2.1},
        {"code": "600003", "pct_chg": 0.0},
    ])
    fill_table(tbl, df, [("code", "代码"), ("pct_chg", "涨跌%")], color_cols={"pct_chg"})
    assert tbl.item(0, 1).foreground().color().name().lower() == COLOR_UP
    assert tbl.item(1, 1).foreground().color().name().lower() == COLOR_DOWN
    assert tbl.item(2, 1).foreground().color().name().lower() == COLOR_FLAT
