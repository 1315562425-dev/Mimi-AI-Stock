"""通用 UI 组件：后台线程 Worker、指标卡片、表格填充、收益曲线组件。"""
from __future__ import annotations

import traceback

import pandas as pd
import pyqtgraph as pg
from PySide6.QtCore import Qt, QThread, Signal
from PySide6.QtGui import QColor
from PySide6.QtWidgets import (
    QAbstractItemView,
    QFrame,
    QHeaderView,
    QLabel,
    QSizePolicy,
    QTableWidget,
    QTableWidgetItem,
    QVBoxLayout,
)

from ui.theme import COLOR_DOWN, COLOR_FLAT, COLOR_UP


class Worker(QThread):
    finished_ok = Signal(object)
    failed = Signal(str)
    progress = Signal(int, int, str)

    def __init__(self, fn, *args, **kwargs):
        super().__init__()
        self.fn = fn
        self.args = args
        self.kwargs = kwargs

    def run(self) -> None:
        try:
            res = self.fn(*self.args, **self.kwargs)
            self.finished_ok.emit(res)
        except Exception as e:  # noqa: BLE001
            self.failed.emit(f"{e}\n{traceback.format_exc(limit=3)}")


class StatCard(QFrame):
    def __init__(self, title: str, value: str = "--", sub: str = ""):
        super().__init__()
        self.setObjectName("Card")
        self.setMinimumWidth(100)
        self.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Preferred)
        lay = QVBoxLayout(self)
        lay.setContentsMargins(12, 9, 12, 9)
        lay.setSpacing(3)
        self.lbl_title = QLabel(title)
        self.lbl_title.setObjectName("Muted")
        self.lbl_val = QLabel(value)
        self.lbl_val.setStyleSheet("font-size: 17px; font-weight: bold; color: #f8fafc;")
        self.lbl_sub = QLabel(sub)
        self.lbl_sub.setObjectName("Muted")
        self.lbl_sub.setWordWrap(True)
        lay.addWidget(self.lbl_title)
        lay.addWidget(self.lbl_val)
        lay.addWidget(self.lbl_sub)

    def set_data(self, value: str, sub: str = "", color: str | None = None) -> None:
        self.lbl_val.setText(value)
        c = color or "#f8fafc"
        self.lbl_val.setStyleSheet(f"font-size: 17px; font-weight: bold; color: {c};")
        self.lbl_sub.setText(sub)


def format_wan(val: float | int | None, with_unit: bool = True, decimals: int = 2) -> str:
    """将元转换为万元显示（仅用于界面展示，底层数据库仍为元）。"""
    if val is None or pd.isna(val):
        return "--"
    w = float(val) / 10000.0
    txt = f"{w:,.{decimals}f}"
    return f"{txt} 万元" if with_unit else txt


def fill_table(table: QTableWidget, df: pd.DataFrame, columns: list[tuple[str, str]],
               color_cols: set[str] | None = None, wan_cols: set[str] | None = None) -> None:
    """columns: [(col_key, header_title), ...]。wan_cols 中的金额列自动以万元展示。"""
    color_cols = color_cols or set()
    wan_cols = wan_cols or set()
    table.setSortingEnabled(False)
    table.setAlternatingRowColors(True)
    table.verticalHeader().setVisible(False)
    table.verticalHeader().setDefaultSectionSize(28)
    table.clearContents()
    table.setColumnCount(len(columns))
    table.setHorizontalHeaderLabels([h for _, h in columns])
    if df is None or df.empty:
        table.setRowCount(0)
        return
    table.setRowCount(len(df))
    table.setWordWrap(False)
    for r_idx, (_, row) in enumerate(df.iterrows()):
        for c_idx, (key, _) in enumerate(columns):
            val = row.get(key, "")
            if pd.isna(val):
                text = "--"
            elif key == "code":
                # 股票代码必须按字符串保留前导零，如 002708
                s = str(val).strip()
                if s.endswith(".0"):
                    s = s[:-2]
                text = s.zfill(6) if s.isdigit() else s
            elif key in wan_cols:
                text = format_wan(val, with_unit=False, decimals=2)
            elif isinstance(val, float):
                text = f"{val:,.2f}"
            else:
                text = str(val)
            item = QTableWidgetItem(text)
            if key in color_cols and not pd.isna(val):
                try:
                    num = float(val)
                    if num > 0:
                        item.setForeground(QColor(COLOR_UP))
                    elif num < 0:
                        item.setForeground(QColor(COLOR_DOWN))
                    else:
                        item.setForeground(QColor(COLOR_FLAT))
                except (TypeError, ValueError):
                    pass
            table.setItem(r_idx, c_idx, item)
    table.setHorizontalScrollMode(QAbstractItemView.ScrollMode.ScrollPerPixel)
    table.setVerticalScrollMode(QAbstractItemView.ScrollMode.ScrollPerPixel)
    table.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
    table.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
    table.horizontalHeader().setMinimumSectionSize(68)
    table.resizeColumnsToContents()
    table.horizontalHeader().setSectionResizeMode(QHeaderView.ResizeMode.Interactive)
    table.horizontalHeader().setStretchLastSection(True)


class EquityChart(pg.PlotWidget):
    def __init__(self, title: str = "累计收益曲线 (%)"):
        super().__init__()
        self.setBackground("#0b0f19")
        self.showGrid(x=True, y=True, alpha=0.18)
        self.setTitle(title, color="#94a3b8", size="10pt")
        self.setLabel("left", "%", color="#94a3b8")
        self._dates: list[str] = []

    def plot_series(self, dates: list[str], values: list[float]) -> None:
        self.clear()
        self._dates = dates
        if not values:
            return
        x = list(range(len(values)))
        last_v = float(values[-1])
        line_color = COLOR_UP if last_v > 0 else (COLOR_DOWN if last_v < 0 else COLOR_FLAT)
        pen = pg.mkPen(color=line_color, width=2)
        self.plot(x, values, pen=pen, symbol="o", symbolSize=4, symbolBrush=line_color)
        self.addLine(y=0, pen=pg.mkPen(color="#334155", style=pg.QtCore.Qt.PenStyle.DashLine))
        if dates:
            step = max(1, len(dates) // 6)
            ticks = [(i, dates[i]) for i in range(0, len(dates), step)]
            self.getAxis("bottom").setTicks([ticks])
