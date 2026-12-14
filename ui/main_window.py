"""咪咪 AI 选股系统 V2.0 主窗口（精简 6 大核心导航 · 专业深色金融终端）。"""
from __future__ import annotations

from datetime import datetime

import pandas as pd
from PySide6.QtCore import Qt, QTimer
from PySide6.QtWidgets import (
    QCheckBox,
    QComboBox,
    QDoubleSpinBox,
    QFormLayout,
    QFrame,
    QGridLayout,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QListWidget,
    QMainWindow,
    QMessageBox,
    QPlainTextEdit,
    QProgressBar,
    QPushButton,
    QScrollArea,
    QSpinBox,
    QSplitter,
    QStackedWidget,
    QTableWidget,
    QTabWidget,
    QVBoxLayout,
    QWidget,
)

from ai.engine import AIAnalyzer
from ai.joint_research import JointResearchOrchestrator, MultiModelManager
from backtest.engine import BacktestEngine
from config.settings import APP_NAME, APP_VERSION, get_settings
from core.health_check import CheckItem, SystemHealthChecker
from core.logger import get_logger
from core.market_rules import market_status
from data.repository import MarketRepository
from database.db import Database
from reports.daily_review import DailyReviewGenerator
from strategies.intraday_monitor import IntradayMonitor
from strategies.lhb_analyzer import LHBAnalyzer
from strategies.position_advisor import PositionAdvisor
from strategies.screener import StrongStockScreener
from strategies.sectors import SectorAnalyzer
from strategies.signal_tracker import SignalTracker
from trading.engine import PaperTradingEngine
from ui.autopilot_page import AutopilotAdvisorPage, StockRecommendationPage
from ui.extra_pages import IntradayMonitorPage, SignalTrackerPage, StrategyEvalPage
from ui.joint_research_page import JointResearchCenterPage, SafeBuyAndStrategyPage, ThreeModelSettingsPage
from ui.theme import COLOR_DOWN, COLOR_FLAT, COLOR_UP, COLOR_WARN, DARK_QSS
from ui.widgets import EquityChart, StatCard, Worker, fill_table, format_wan

log = get_logger("ui.main")


def _pnl_color(v: float) -> str:
    return COLOR_UP if v > 0 else (COLOR_DOWN if v < 0 else COLOR_FLAT)


class MainWindow(QMainWindow):
    def __init__(self, db: Database, repo: MarketRepository):
        super().__init__()
        self.db = db
        self.repo = repo
        # 后台引擎全部完整保留（含板块、龙虎榜、盘中监控等量化依赖）
        self.sectors = SectorAnalyzer(repo, db)
        self.screener = StrongStockScreener(repo, db)
        self.intraday = IntradayMonitor(repo, db)
        self.tracker = SignalTracker(repo, db)
        self.lhb = LHBAnalyzer(repo, db)
        self.ai = AIAnalyzer(db)
        self.multi_ai = MultiModelManager(db)
        self.joint_research = JointResearchOrchestrator(db, self.multi_ai)
        self.advisor = PositionAdvisor(repo, db, self.ai)
        self.backtest = BacktestEngine(repo, db)
        self.trading = PaperTradingEngine(repo, db)
        self.review = DailyReviewGenerator(repo, db, self.trading, self.ai)
        self.health = SystemHealthChecker(db, repo, self.trading, self.ai, self.review)
        self._health_report: dict[str, CheckItem] = {}
        self._workers: list[Worker] = []

        self.setWindowTitle(f"{APP_NAME} V{APP_VERSION} · AI短线决策终端（纯模拟）")
        self.setMinimumSize(860, 560)
        self.resize(1340, 800)
        self.setStyleSheet(DARK_QSS)

        self._build_ui()
        self._setup_timers()
        self.refresh_account_views()
        self._load_cached_home()
        QTimer.singleShot(150, self.run_health_check)

    # ------------------------------------------------------------------ 框架搭建
    def _build_ui(self) -> None:
        root = QWidget()
        self.setCentralWidget(root)
        hbox = QHBoxLayout(root)
        hbox.setContentsMargins(0, 0, 0, 0)
        hbox.setSpacing(0)

        # 左侧可折叠导航栏
        self.left_panel = QFrame()
        self.left_panel.setObjectName("Sidebar")
        self.left_panel.setFixedWidth(180)
        lv = QVBoxLayout(self.left_panel)
        lv.setContentsMargins(0, 10, 0, 10)
        lv.setSpacing(6)

        top_nav = QHBoxLayout()
        top_nav.setContentsMargins(10, 0, 8, 4)
        self.lbl_brand = QLabel(f"{APP_NAME}\nV{APP_VERSION} · 量化终端")
        self.lbl_brand.setStyleSheet("font-size:13px; font-weight:bold; color:#60a5fa;")
        self.btn_toggle_nav = QPushButton("◀")
        self.btn_toggle_nav.setFixedWidth(28)
        self.btn_toggle_nav.setToolTip("折叠/展开导航栏")
        self.btn_toggle_nav.clicked.connect(self.toggle_sidebar)
        top_nav.addWidget(self.lbl_brand, 1)
        top_nav.addWidget(self.btn_toggle_nav)
        lv.addLayout(top_nav)

        self.nav = QListWidget()
        self.nav.setObjectName("NavList")
        self._page_titles = [
            "首页 · 市场环境与决策总览",
            "AI选股 · 短线量化与双模型分析",
            "我的持仓 · 诊断、止损与风险提醒",
            "模拟交易 · 委托下单与成交账本",
            "策略评估 · 回测、信号追踪与复盘",
            "系统设置 · 模型、风控与诊断备份",
        ]
        pages = [
            "1. 首页",
            "2. AI选股",
            "3. 我的持仓",
            "4. 模拟交易",
            "5. 策略评估",
            "6. 系统设置",
        ]
        self.nav.addItems(pages)
        self.nav.setCurrentRow(0)
        lv.addWidget(self.nav, 1)

        # 导航栏底部状态
        self.side_status_box = QFrame()
        self.side_status_box.setObjectName("Card")
        ss_lay = QVBoxLayout(self.side_status_box)
        ss_lay.setContentsMargins(10, 8, 10, 8)
        ss_lay.setSpacing(4)
        self.lbl_side_mkt = QLabel("行情：检测中...")
        self.lbl_side_mkt.setObjectName("Muted")
        self.lbl_side_ai = QLabel("AI：检测中...")
        self.lbl_side_ai.setObjectName("Muted")
        auto_on = bool(get_settings().get("auto_trade", "enabled", False))
        self.lbl_auto_badge = QLabel(f"自动交易：{'运行中' if auto_on else '已暂停'}")
        self.lbl_auto_badge.setStyleSheet(f"color:{'#60a5fa' if auto_on else COLOR_FLAT}; font-size:12px;")
        ss_lay.addWidget(self.lbl_side_mkt)
        ss_lay.addWidget(self.lbl_side_ai)
        ss_lay.addWidget(self.lbl_auto_badge)
        lv.addWidget(self.side_status_box)
        hbox.addWidget(self.left_panel)

        # 右侧主区域（统一顶部栏 + 页面栈）
        right_col = QWidget()
        rv = QVBoxLayout(right_col)
        rv.setContentsMargins(0, 0, 0, 0)
        rv.setSpacing(0)

        # 统一顶部状态栏
        top_bar = QFrame()
        top_bar.setObjectName("TopBar")
        tb = QHBoxLayout(top_bar)
        tb.setContentsMargins(16, 8, 16, 8)
        tb.setSpacing(12)
        self.lbl_top_title = QLabel(self._page_titles[0])
        self.lbl_top_title.setObjectName("PageTitle")
        tb.addWidget(self.lbl_top_title)
        tb.addStretch()

        now = datetime.now()
        wday = "一二三四五六日"[now.weekday()]
        self.lbl_top_date = QLabel(f"{now:%Y-%m-%d} 周{wday}")
        self.lbl_top_date.setObjectName("Muted")
        self.lbl_top_source = QLabel("数据源：本地缓存")
        self.lbl_top_source.setObjectName("Muted")
        self.lbl_top_ai = QLabel("AI：检测中")
        self.lbl_top_ai.setStyleSheet("padding:2px 8px; border-radius:4px; background-color:#1e293b; color:#94a3b8; font-size:12px;")
        self.btn_top_refresh = QPushButton("刷新")
        self.btn_top_refresh.setObjectName("PrimaryBtn")
        self.btn_top_refresh.clicked.connect(self._on_top_refresh)

        for w in (self.lbl_top_date, self.lbl_top_source, self.lbl_top_ai, self.btn_top_refresh):
            tb.addWidget(w)
        rv.addWidget(top_bar)

        self.stack = QStackedWidget()
        rv.addWidget(self.stack, 1)
        hbox.addWidget(right_col, 1)

        # 子页面实例化
        self.page_recommend = StockRecommendationPage(
            self.advisor.autopilot, self.screener, self.trading, self.advisor, self._run_bg,
            sectors=self.sectors, open_all_cb=lambda: (self.nav.setCurrentRow(1), self.tab_recommend.setCurrentIndex(1)),
        )
        self.page_advisor = AutopilotAdvisorPage(self.advisor, self._run_bg)
        self.page_intraday = IntradayMonitorPage(self.intraday, self.repo, self.sectors, self._run_bg)
        self.page_tracker = SignalTrackerPage(self.tracker, self._run_bg, advisor=self.advisor)
        self.page_eval = StrategyEvalPage(self.db, self._run_bg)
        self.page_safe_buy = SafeBuyAndStrategyPage(self.db)
        self.page_joint_research = JointResearchCenterPage(self.db, self.repo, self.multi_ai, self.joint_research, self._run_bg)
        self.page_three_models = ThreeModelSettingsPage(self.multi_ai, self._run_bg)

        # 2. AI选股（今日精选卡片 + 全部候选列表 + 安心买入与六策略 + 三大模型联合投研 + 个股AI深度分析）
        self.tab_recommend = self._make_tabs([
            ("今日精选卡片", self.page_recommend),
            ("全部候选列表", self._build_screener_page()),
            ("安心买入与六策略", self.page_safe_buy),
            ("三大模型联合投研", self.page_joint_research),
            ("个股 AI 深度分析", self._build_ai_page()),
        ])
        # 3. 我的持仓（持仓诊断与顾问 + 模拟账户持仓 + 盘中监控与风险提醒）
        self.tab_holdings = self._make_tabs([
            ("持仓诊断与顾问", self.page_advisor),
            ("模拟账户持仓 (T+1)", self._build_positions_page()),
            ("盘中监控与风险提醒", self.page_intraday),
        ])
        # 4. 模拟交易（模拟委托与自动交易 + 历史成交记录 + 资金流水账本）
        self.tab_trades = self._make_tabs([
            ("模拟委托与自动交易", self._build_trading_page()),
            ("历史成交记录", self._build_trades_page()),
            ("资金流水账本", self._build_ledger_page()),
        ])
        # 5. 策略评估（历史回测 + AI实战评估中心 + 历史信号追踪 + 每日收盘复盘）
        self.tab_eval = self._make_tabs([
            ("历史回测 (A/B/C对比)", self._build_backtest_page()),
            ("AI实战评估与优化", self.page_eval),
            ("历史信号追踪 (T+1/3/5)", self.page_tracker),
            ("每日收盘复盘", self._build_review_page()),
        ])

        self.stack.addWidget(self._wrap_scroll(self._build_home_page()))       # 0: 首页
        self.stack.addWidget(self._wrap_scroll(self.tab_recommend))            # 1: AI选股
        self.stack.addWidget(self._wrap_scroll(self.tab_holdings))             # 2: 我的持仓
        self.stack.addWidget(self._wrap_scroll(self.tab_trades))               # 3: 模拟交易
        self.stack.addWidget(self._wrap_scroll(self.tab_eval))                 # 4: 策略评估
        self.stack.addWidget(self._wrap_scroll(self._build_settings_page()))   # 5: 系统设置

        self.nav.currentRowChanged.connect(self._on_page_changed)
        self.statusBar().showMessage("就绪 · 仅支持模拟交易，禁止连接真实券商 · 金额单位：万元")

    @staticmethod
    def _make_tabs(items: list[tuple[str, QWidget]]) -> QTabWidget:
        t = QTabWidget()
        for title, w in items:
            t.addTab(w, title)
        return t

    @staticmethod
    def _wrap_scroll(widget: QWidget) -> QScrollArea:
        sa = QScrollArea()
        sa.setWidgetResizable(True)
        sa.setFrameShape(QFrame.Shape.NoFrame)
        sa.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        sa.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        sa.setWidget(widget)
        return sa

    def toggle_sidebar(self) -> None:
        collapsed = self.nav.isVisible()
        self.nav.setVisible(not collapsed)
        self.lbl_brand.setVisible(not collapsed)
        self.side_status_box.setVisible(not collapsed)
        self.left_panel.setFixedWidth(48 if collapsed else 180)
        self.btn_toggle_nav.setText("▶" if collapsed else "◀")

    def closeEvent(self, event) -> None:
        for w in list(self._workers):
            if w.isRunning():
                w.wait(2000)
        super().closeEvent(event)

    def _on_top_refresh(self) -> None:
        idx = self.stack.currentIndex()
        if idx == 0:
            self.refresh_home_market()
            self.run_health_check()
        elif idx == 1:
            self.page_recommend.refresh()
        elif idx == 2:
            self.page_advisor.refresh_holdings_diagnosis()
            self.refresh_account_views()
        elif idx == 3:
            self.refresh_account_views()
        elif idx == 4:
            self.page_eval.refresh_eval()
            self.page_tracker.reload()
        elif idx == 5:
            self._refresh_data_log()

    def _on_page_changed(self, idx: int) -> None:
        self.stack.setCurrentIndex(idx)
        if 0 <= idx < len(self._page_titles):
            self.lbl_top_title.setText(self._page_titles[idx])
        if idx in (0, 2, 3):
            self.refresh_account_views()
        if idx == 1:
            self.page_recommend.refresh()
        elif idx == 2:
            self.page_advisor.refresh_holdings_diagnosis()
        elif idx == 4:
            self.page_eval.refresh_eval()
            self.page_tracker.reload()

    def _run_bg(self, fn, on_ok, on_err=None, status_msg: str = "后台处理中...") -> Worker:
        self.statusBar().showMessage(status_msg)
        w = Worker(fn)
        self._workers.append(w)

        def _done(res):
            self._workers.remove(w) if w in self._workers else None
            on_ok(res)

        def _fail(err):
            self._workers.remove(w) if w in self._workers else None
            self.statusBar().showMessage("操作失败")
            if on_err:
                on_err(err)
            else:
                QMessageBox.warning(self, "执行失败", err)

        w.finished_ok.connect(_done)
        w.failed.connect(_fail)
        w.start()
        return w

    # ------------------------------------------------------------------ 1. 首页（一屏决策仪表盘）
    def _build_home_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(16, 12, 16, 12)
        lay.setSpacing(10)

        # 第一行：上证、深证、创业板、市场环境（4卡均分）
        row1 = QHBoxLayout()
        row1.setSpacing(10)
        self.card_sh = StatCard("上证指数")
        self.card_sz = StatCard("深证成指")
        self.card_cyb = StatCard("创业板指")
        self.card_mkt_env = StatCard("市场环境与开仓建议")
        for c in (self.card_sh, self.card_sz, self.card_cyb, self.card_mkt_env):
            row1.addWidget(c)
        lay.addLayout(row1)

        # 第二行：今日精选数量、市场风险等级、模拟账户资产、当前持仓盈亏（4卡均分）
        row2 = QHBoxLayout()
        row2.setSpacing(10)
        self.card_picks_cnt = StatCard("今日精选数量")
        self.card_risk_level = StatCard("市场风险与涨跌家数")
        self.card_total = StatCard("模拟账户总资产")
        self.card_ret = StatCard("当前账户盈亏")
        for c in (self.card_picks_cnt, self.card_risk_level, self.card_total, self.card_ret):
            row2.addWidget(c)
        lay.addLayout(row2)

        # 第三行：左（今日精选简要列表 + 收益曲线）| 右（AI决策摘要 + 系统运行状态与风控提醒）
        split = QSplitter(Qt.Orientation.Horizontal)

        left_box = QWidget()
        ll = QVBoxLayout(left_box)
        ll.setContentsMargins(0, 0, 4, 0)
        ll.setSpacing(8)
        cand_hdr = QHBoxLayout()
        lbl_c = QLabel("今日精选观察名单（≥80分正式精选 / 候补）")
        lbl_c.setObjectName("SectionTitle")
        btn_go_pick = QPushButton("进入 AI 选股 →")
        btn_go_pick.clicked.connect(lambda: self.nav.setCurrentRow(1))
        cand_hdr.addWidget(lbl_c)
        cand_hdr.addStretch()
        cand_hdr.addWidget(btn_go_pick)
        ll.addLayout(cand_hdr)

        self.tbl_home_cand = QTableWidget()
        self.tbl_home_cand.setMinimumHeight(180)
        ll.addWidget(self.tbl_home_cand, 3)

        self.home_chart = EquityChart("模拟账户累计收益曲线 (%)")
        self.home_chart.setMinimumHeight(160)
        ll.addWidget(self.home_chart, 2)
        split.addWidget(left_box)

        right_box = QWidget()
        rl = QVBoxLayout(right_box)
        rl.setContentsMargins(4, 0, 0, 0)
        rl.setSpacing(8)

        # 今日AI与市场环境决策摘要卡
        ai_card = QFrame()
        ai_card.setObjectName("CardElevated")
        al = QVBoxLayout(ai_card)
        al.setContentsMargins(12, 10, 12, 10)
        al.setSpacing(6)
        lbl_ai_t = QLabel("今日市场环境与 AI 决策摘要")
        lbl_ai_t.setObjectName("SectionTitle")
        al.addWidget(lbl_ai_t)
        self.lbl_autopilot_bar = QLabel("正在评估今日市场环境、短线情绪与开仓建议...")
        self.lbl_autopilot_bar.setStyleSheet("color:#e2e8f0; font-size:13px;")
        self.lbl_autopilot_bar.setWordWrap(True)
        al.addWidget(self.lbl_autopilot_bar)
        self.lbl_home_ai_summary = QLabel("AI 引擎：检测中...")
        self.lbl_home_ai_summary.setObjectName("Muted")
        self.lbl_home_ai_summary.setWordWrap(True)
        al.addWidget(self.lbl_home_ai_summary)
        rl.addWidget(ai_card)

        # 系统运行状态与盘中提醒卡
        sys_card = QFrame()
        sys_card.setObjectName("Card")
        sl = QVBoxLayout(sys_card)
        sl.setContentsMargins(12, 10, 12, 10)
        sl.setSpacing(8)
        shdr = QHBoxLayout()
        lbl_st = QLabel("系统运行状态（5项核心自检）")
        lbl_st.setObjectName("SectionTitle")
        btn_recheck = QPushButton("自检")
        btn_recheck.clicked.connect(self.run_health_check)
        btn_detail = QPushButton("详情")
        btn_detail.clicked.connect(self._show_health_detail)
        shdr.addWidget(lbl_st)
        shdr.addStretch()
        shdr.addWidget(btn_recheck)
        shdr.addWidget(btn_detail)
        sl.addLayout(shdr)

        pills_grid = QGridLayout()
        pills_grid.setSpacing(6)
        self._status_pills: dict[str, QLabel] = {}
        self.lbl_market_phase = QLabel("市场：检测中")
        self.lbl_market_phase.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#1e293b; color:#60a5fa; font-weight:bold;")
        pills_grid.addWidget(self.lbl_market_phase, 0, 0)
        pill_keys = [
            ("market", "行情数据"),
            ("ai", "AI连接"),
            ("account", "模拟账户"),
            ("trading", "交易引擎"),
            ("review", "每日复盘"),
        ]
        for idx_p, (key, title) in enumerate(pill_keys, 1):
            lbl = QLabel(f"{title}：检查中")
            lbl.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#1e293b; color:#94a3b8;")
            self._status_pills[key] = lbl
            pills_grid.addWidget(lbl, idx_p // 3, idx_p % 3)
        sl.addLayout(pills_grid)

        self.lbl_home_alerts = QLabel("最新风控提醒：暂无异常")
        self.lbl_home_alerts.setObjectName("Muted")
        self.lbl_home_alerts.setWordWrap(True)
        sl.addWidget(self.lbl_home_alerts)
        rl.addWidget(sys_card, 1)

        split.addWidget(right_box)
        split.setSizes([640, 440])
        lay.addWidget(split, 1)
        return page

    def _load_cached_home(self) -> None:
        cand = self.screener.load_cached()
        if not cand.empty:
            picks = cand[cand["signal"] == 1].head(5)
            formal_n = int((cand["score"] >= 80).sum()) if "score" in cand.columns else len(picks)
            self.card_picks_cnt.set_data(f"{len(picks)} 只精选", f"评分≥80分 {formal_n} 只 | 候选池 {len(cand)} 只")
            fill_table(
                self.tbl_home_cand, picks,
                [("rank", "排名"), ("code", "代码"), ("name", "名称"), ("score", "评分"),
                 ("close", "现价"), ("pct_chg", "涨跌%"), ("stop_loss", "止损"), ("take_profit", "止盈")],
                color_cols={"pct_chg"},
            )
        else:
            self.card_picks_cnt.set_data("0 只", "点击「刷新」或进入 AI 选股扫描")

    def refresh_home_market(self) -> None:
        def task():
            idx = self.repo.index_spot()
            act = self.repo.market_activity()
            return idx, act

        def done(res):
            idx, act = res
            if idx.ok and not idx.empty:
                m = idx.df.set_index("code").to_dict("index")
                for code, card in (("000001", self.card_sh), ("399001", self.card_sz), ("399006", self.card_cyb)):
                    r = m.get(code)
                    if r:
                        pct = float(r.get("pct_chg") or 0)
                        card.set_data(f"{float(r['price']):,.2f}", f"{pct:+.2f}%", _pnl_color(pct))
                self.lbl_top_source.setText(f"源：{idx.source}({idx.data_type}) · {idx.fetched_at}")
            if act.ok and not act.empty:
                a = act.df.iloc[0]
                self.card_risk_level.set_data(
                    f"涨{int(a['up'])} / 跌{int(a['down'])}",
                    f"涨停 {int(a['limit_up'])} · 跌停 {int(a['limit_down'])} · 活跃 {a.get('activity','--')}%",
                )
            self.statusBar().showMessage("首页大盘数据已刷新")

        self._run_bg(task, done, status_msg="正在获取指数与市场涨跌家数...")

    def run_health_check(self) -> None:
        for k, lbl in self._status_pills.items():
            title = {"market": "行情数据", "ai": "AI连接", "account": "模拟账户", "trading": "交易引擎", "review": "每日复盘"}[k]
            lbl.setText(f"{title}：检查中")
            lbl.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#1e293b; color:#94a3b8;")

        def task():
            rep = self.health.run_all()
            idx = self.repo.index_spot(ttl=20)
            act = self.repo.market_activity(ttl=60)
            return rep, idx, act

        def done(res):
            rep, idx, act = res
            self._apply_health_report(rep)
            now = datetime.now()
            wday = "一二三四五六日"[now.weekday()]
            is_td = self.repo.is_trading_day(now)
            mcode, mlabel, _, _ = market_status(now, is_trading_day=is_td)
            self.lbl_top_date.setText(f"{now:%Y-%m-%d} 周{wday} ({'交易日' if is_td else '休市日'})")
            self.lbl_market_phase.setText(f"市场：{mlabel}")
            self.lbl_side_mkt.setText(f"市场：{mlabel}")
            if mcode == "trading":
                self.lbl_market_phase.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#122b1d; color:#22c55e; font-weight:bold;")
            else:
                self.lbl_market_phase.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#2b2111; color:#f59e0b; font-weight:bold;")

            if idx.ok and not idx.empty:
                m = idx.df.set_index("code").to_dict("index")
                for code, card in (("000001", self.card_sh), ("399001", self.card_sz), ("399006", self.card_cyb)):
                    r = m.get(code)
                    if r:
                        pct = float(r.get("pct_chg") or 0)
                        card.set_data(f"{float(r['price']):,.2f}", f"{pct:+.2f}%", _pnl_color(pct))
                self.lbl_top_source.setText(f"源：{idx.source}({idx.status_label}) · {idx.fetched_at}")
            else:
                self.lbl_top_source.setText("行情源：离线/缓存模式")

            if act.ok and not act.empty:
                a = act.df.iloc[0]
                self.card_risk_level.set_data(
                    f"涨{int(a['up'])} / 跌{int(a['down'])}",
                    f"涨停 {int(a['limit_up'])} · 跌停 {int(a['limit_down'])}",
                )
            self.refresh_account_views()
            self._reload_report_list()
            self._refresh_autopilot_banner()
            mkt = rep.get("market")
            if mkt and not mkt.ok:
                self.statusBar().showMessage(f"自检完成：行情数据异常 - {mkt.detail}")
            else:
                self.statusBar().showMessage("启动自检完成 · 仅支持模拟交易，禁止连接真实券商")

        self._run_bg(task, done, status_msg="正在执行启动自动健康检查...")

    def _apply_health_report(self, rep: dict[str, CheckItem]) -> None:
        self._health_report = rep
        for key, item in rep.items():
            lbl = self._status_pills.get(key)
            if not lbl:
                continue
            lbl.setText(f"{item.label}：{item.status}")
            lbl.setToolTip(item.detail)
            if item.ok:
                lbl.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#122b1d; color:#22c55e; font-weight:bold;")
            elif item.status in ("未连接", "待生成"):
                lbl.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#2b2111; color:#f59e0b; font-weight:bold;")
            else:
                lbl.setStyleSheet("padding:4px 8px; border-radius:4px; background-color:#2d1215; color:#ef4444; font-weight:bold;")
        ai_item = rep.get("ai")
        if ai_item:
            ai_txt = f"AI：{ai_item.status}"
            self.lbl_side_ai.setText(ai_txt)
            self.lbl_top_ai.setText(ai_txt)
            if ai_item.ok:
                self.lbl_top_ai.setStyleSheet("padding:2px 8px; border-radius:4px; background-color:#122b1d; color:#22c55e; font-size:12px;")
            else:
                self.lbl_top_ai.setStyleSheet("padding:2px 8px; border-radius:4px; background-color:#2b2111; color:#f59e0b; font-size:12px;")

    def _show_health_detail(self) -> None:
        if not self._health_report:
            QMessageBox.information(self, "系统自检详情", "正在执行自检，请稍候。")
            return
        lines = []
        for k in ("market", "account", "trading", "review", "ai"):
            it = self._health_report.get(k)
            if it:
                lines.append(f"【{it.label}：{it.status}】\n{it.detail}\n")
        QMessageBox.information(self, "系统健康检查报告", "\n".join(lines))

    def _refresh_autopilot_banner(self) -> None:
        mkt = self.advisor.autopilot.assess_today_market()
        cand = self.screener.load_cached()
        acc = self.trading.account_summary()
        watch, wmsg = self.advisor.autopilot.build_tomorrow_watchlist(cand, mkt, acc["total"], acc["cash"])
        h_cnt = len(self.advisor.list_holdings("open"))

        adv = mkt.get("advice", "观望")
        r_lvl = mkt.get("risk_level", "中")
        adv_col = COLOR_UP if "进攻" in adv else (COLOR_DOWN if "空仓" in adv or "防守" in adv else COLOR_WARN)
        self.card_mkt_env.set_data(adv, f"风险：{r_lvl} · {mkt.get('reason','')[:24]}", adv_col)
        if self.card_risk_level.lbl_val.text() == "--":
            self.card_risk_level.set_data(f"风险等级：{r_lvl}", mkt.get("status_label", "本地缓存"))

        reason_full = str(mkt.get("reason", "--"))
        reason_short = reason_full if len(reason_full) <= 80 else reason_full[:77] + "..."
        self.lbl_autopilot_bar.setText(
            f"市场建议：【{adv}】 | 风险等级：{r_lvl}\n"
            f"判断依据：{reason_short}\n"
            f"观察名单：{wmsg} | 个人持仓：{h_cnt} 只"
        )
        self.lbl_autopilot_bar.setToolTip(reason_full)
        # 最近一条 AI 分析摘要
        last_ai = self.db.query_one("SELECT code, name, ai_model, ai_decision, created_at FROM ai_signal_eval ORDER BY id DESC LIMIT 1")
        if last_ai:
            self.lbl_home_ai_summary.setText(
                f"最近AI记录：{last_ai['code']} {last_ai['name']} → {last_ai['ai_decision']} ({last_ai['ai_model']} · {last_ai['created_at']})"
            )
        else:
            self.lbl_home_ai_summary.setText("AI 引擎：Ollama qwen3:8b 主力 + DeepSeek 可选第二意见")

        # 最近盘中/持仓风险提醒
        last_alert = self.db.query_one("SELECT ts, code, name, alert_type, risk_hint FROM intraday_alerts ORDER BY id DESC LIMIT 1")
        if last_alert:
            self.lbl_home_alerts.setText(
                f"最新提醒：[{last_alert['ts']}] {last_alert['code']} {last_alert['name']} {last_alert['alert_type']} · {last_alert['risk_hint']}"
            )

        if not watch.empty:
            self.card_picks_cnt.set_data(f"{len(watch)} 只观察", f"个人持仓 {h_cnt} 只 · 模拟持仓 {acc['position_count']} 只")
            fill_table(
                self.tbl_home_cand, watch,
                [("code", "代码"), ("name", "名称"), ("score", "评分"), ("price", "现价"),
                 ("entry_zone", "买入区间"), ("stop_loss", "止损"), ("take_profit", "止盈"), ("state", "状态")],
            )

    # ------------------------------------------------------------------ 2. 全市场选股
    def _build_screener_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        lay.setSpacing(8)

        hdr = QHBoxLayout()
        t = QLabel("全市场强势股筛选（量化评分 + 板块联动）")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        self.lbl_scr_info = QLabel("尚未扫描")
        self.lbl_scr_info.setObjectName("Muted")
        hdr.addWidget(self.lbl_scr_info)
        self.btn_scan = QPushButton("全市场扫描")
        self.btn_scan.setObjectName("PrimaryBtn")
        self.btn_scan.clicked.connect(self.run_screener)
        hdr.addWidget(self.btn_scan)

        btn_ai = QPushButton("AI 分析选中股")
        btn_ai.clicked.connect(self._screener_to_ai)
        hdr.addWidget(btn_ai)
        btn_buy = QPushButton("模拟买入选中股")
        btn_buy.setObjectName("SuccessBtn")
        btn_buy.clicked.connect(self._screener_buy)
        hdr.addWidget(btn_buy)
        lay.addLayout(hdr)

        self.scr_progress = QProgressBar()
        self.scr_progress.setVisible(False)
        lay.addWidget(self.scr_progress)

        split = QSplitter(Qt.Orientation.Vertical)
        self.tbl_screener = QTableWidget()
        self.tbl_screener.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        split.addWidget(self.tbl_screener)

        # 量化引擎 + AI 独立意见对照分栏面板
        cmp_box = QFrame()
        cmp_box.setObjectName("Card")
        cmp_lay = QVBoxLayout(cmp_box)
        cmp_lay.setContentsMargins(10, 8, 10, 8)

        cmp_hdr = QHBoxLayout()
        lbl_cmp = QLabel("量化引擎 + AI 独立意见对照（评分不代表上涨概率）")
        lbl_cmp.setStyleSheet("font-weight:bold; color:#60a5fa;")
        cmp_hdr.addWidget(lbl_cmp)
        cmp_hdr.addStretch()
        self.btn_cmp_deepseek = QPushButton("DeepSeek 第二意见复核")
        self.btn_cmp_deepseek.clicked.connect(self._compare_deepseek_second_opinion)
        cmp_hdr.addWidget(self.btn_cmp_deepseek)
        cmp_lay.addLayout(cmp_hdr)

        cmp_split = QSplitter(Qt.Orientation.Horizontal)
        self.tbl_quant_ai_compare = QTableWidget()
        self.tbl_quant_ai_compare.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        self.tbl_quant_ai_compare.itemSelectionChanged.connect(self._on_compare_row_selected)
        cmp_split.addWidget(self.tbl_quant_ai_compare)

        self.txt_compare_detail = QPlainTextEdit()
        self.txt_compare_detail.setReadOnly(True)
        self.txt_compare_detail.setPlaceholderText("扫描完成后将在此展示候选股的 AI 7 项独立意见与重大风险提示...")
        cmp_split.addWidget(self.txt_compare_detail)
        cmp_split.setSizes([560, 440])
        cmp_lay.addWidget(cmp_split, 1)

        split.addWidget(cmp_box)
        split.setSizes([340, 260])
        lay.addWidget(split, 1)

        self._last_compare_list: list[dict] = []
        cached = self.screener.load_cached()
        if not cached.empty:
            self._show_screener_df(cached)
        return page

    def _show_screener_df(self, df: pd.DataFrame) -> None:
        self._last_screener_df = df
        fill_table(
            self.tbl_screener, df,
            [("rank", "排名"), ("code", "代码"), ("name", "名称"), ("score", "评分"), ("signal", "信号"),
             ("close", "现价"), ("pct_chg", "涨跌%"), ("turnover", "换手%"), ("sector", "行业"),
             ("entry_low", "买入下沿"), ("entry_high", "买入上沿"), ("stop_loss", "止损"), ("take_profit", "止盈"),
             ("reasons", "入选依据")],
            color_cols={"pct_chg"},
        )

    def run_screener(self) -> None:
        self.btn_scan.setEnabled(False)
        self.scr_progress.setVisible(True)
        self.scr_progress.setValue(0)

        def task():
            sec_out = self.sectors.analyze()
            hot = self.sectors.hot_sector_set(sec_out["industry"], top_n=10)
            ind_map = self.repo.industry_map()
            lhb_map = {}
            if not sec_out["lhb"].empty and "net_buy" in sec_out["lhb"].columns:
                lhb_map = dict(zip(sec_out["lhb"]["code"], sec_out["lhb"]["net_buy"].fillna(0.0)))
            out = self.screener.scan(hot_sectors=hot, industry_map=ind_map, lhb_map=lhb_map)
            if not out.candidates.empty:
                self.tracker.save_daily_signals(out.candidates, strategy_ver="v2.0", top_n=20)
                pick_df = out.final_picks if (out.final_picks is not None and not out.final_picks.empty) else out.candidates.head(5)
                idx_res = self.repo.index_spot(ttl=20)
                mkt_regime = self.ai.analyze_market(
                    idx_res.df if idx_res.ok else pd.DataFrame(), {}, sec_out["industry"]
                ).get("regime", "震荡")
                cmp_list = self.ai.compare_quant_and_ai(
                    pick_df.to_dict("records"),
                    market_regime=mkt_regime,
                    data_source=out.source,
                    data_time=out.trade_date,
                    max_n=5,
                )
            else:
                cmp_list = []
            return out, cmp_list

        def done(res):
            out, cmp_list = res
            self.btn_scan.setEnabled(True)
            self.scr_progress.setVisible(False)
            if out.error and out.candidates.empty:
                QMessageBox.information(self, "选股提示", out.error)
                return
            self._show_screener_df(out.candidates)
            self._show_compare_list(cmp_list)
            self.lbl_scr_info.setText(
                f"日期 {out.trade_date} | 初筛 {out.stage1_count}/{out.scanned_count} | 精选 {len(out.candidates)} | 源:{out.source}({out.data_type})"
            )
            self._load_cached_home()
            self.statusBar().showMessage(f"选股与 AI 对照完成，共 {len(out.candidates)} 只候选股")

        def err(msg):
            self.btn_scan.setEnabled(True)
            self.scr_progress.setVisible(False)
            QMessageBox.warning(self, "选股失败", msg)

        self._run_bg(task, done, err, "正在执行全市场强势股扫描...")

    def _show_compare_list(self, cmp_list: list[dict]) -> None:
        self._last_compare_list = cmp_list or []
        if not self._last_compare_list:
            self.tbl_quant_ai_compare.setRowCount(0)
            self.txt_compare_detail.setPlainText("本次暂无候选股对照结果。")
            return
        rows = [
            {
                "code": c["code"],
                "name": c["name"],
                "quant_score": c["quant_score"],
                "quant_opinion": c["quant_opinion"],
                "ai_decision": c["ai_decision"],
                "alignment": c["alignment"],
                "keep_watching": c["keep_watching"],
                "major_risk_flag": "⚠️ 重大风险" if c["major_risk"] else "正常",
                "model_name": c["model_name"] + ("(缓存)" if c.get("cached") else ""),
                "data_time": c["data_time"],
            }
            for c in self._last_compare_list
        ]
        fill_table(
            self.tbl_quant_ai_compare, pd.DataFrame(rows),
            [("code", "代码"), ("name", "名称"), ("quant_score", "量化评分"), ("quant_opinion", "量化意见"),
             ("ai_decision", "AI独立意见"), ("alignment", "一致性"), ("keep_watching", "观察建议"),
             ("major_risk_flag", "重大风险"), ("model_name", "模型"), ("data_time", "数据时间")],
        )
        self.tbl_quant_ai_compare.selectRow(0)
        self._on_compare_row_selected()

    def _on_compare_row_selected(self) -> None:
        r = self.tbl_quant_ai_compare.currentRow()
        if r < 0 or r >= len(getattr(self, "_last_compare_list", [])):
            return
        c = self._last_compare_list[r]
        d = c["ai_detail"]
        risk_banner = f"⚠️ 【重大风险警示】{c['major_risk_note']}\n" if c["major_risk"] else f"风险提示：{c['major_risk_note']}\n"
        txt = (
            f"【{c['code']} {c['name']}】一致性：{c['alignment']}\n"
            f"量化栏：评分 {c['quant_score']} | {c['quant_opinion']} | 区间 {c['entry_zone']} | 止损 {c['stop_loss']} | 止盈 {c['take_profit']}\n"
            f"AI 栏：{c['ai_decision']} | 风险 {c['ai_risk_level']} | {c['keep_watching']}\n"
            f"{risk_banner}"
            f"{'-' * 42}\n"
            f"1. 市场环境判断：{d['market_env']}\n"
            f"2. 板块持续性分析：{d['sector_continuity']}\n"
            f"3. 量价和趋势解释：{d['volume_price_trend']}\n"
            f"4. 潜在利好与风险：{d['bull_and_risks']}\n"
            f"5. 不适合追高的情况：{d['no_chase_condition']}\n"
            f"6. 是否建议继续观察：{c['keep_watching']}\n"
            f"7. 结论依据与时间：{d['evidence_and_time']}\n"
            f"{'-' * 42}\n"
            f"模型：{c['model_name']} | 生成：{c['generated_at']} | 来源：{c['data_source']}\n"
            f"输入摘要：{c['input_summary']}"
        )
        self.txt_compare_detail.setPlainText(txt)

    def _compare_deepseek_second_opinion(self) -> None:
        r = self.tbl_quant_ai_compare.currentRow()
        if r < 0 or r >= len(getattr(self, "_last_compare_list", [])):
            QMessageBox.information(self, "提示", "请先在对照表中选中一只候选股")
            return
        facts = self._last_compare_list[r]["facts"]

        def task():
            return self.ai.second_opinion_stock(facts, is_manual=True)

        def done(res):
            prev = self.txt_compare_detail.toPlainText()
            self.txt_compare_detail.setPlainText(f"{prev}\n\n{'=' * 40}\n{res['text']}")
            self._refresh_ai_budget_label()
            self.statusBar().showMessage("DeepSeek 第二意见复核完成")

        self._run_bg(task, done, status_msg="正在请求 DeepSeek 第二意见复核...")

    def _selected_screener_row(self):
        r = self.tbl_screener.currentRow()
        if r < 0 or not hasattr(self, "_last_screener_df") or self._last_screener_df.empty:
            QMessageBox.information(self, "提示", "请先在表格中选中一只股票")
            return None
        return self._last_screener_df.iloc[r]

    def _screener_to_ai(self) -> None:
        row = self._selected_screener_row()
        if row is None:
            return
        self.ed_ai_code.setText(str(row["code"]))
        self.nav.setCurrentRow(1)
        self.tab_recommend.setCurrentIndex(2)
        self.run_ai_stock()

    def _screener_buy(self) -> None:
        row = self._selected_screener_row()
        if row is None:
            return
        ok, msg = self.trading.submit_buy(
            code=str(row["code"]), name=str(row["name"]), ref_price=float(row["close"]),
            stop_loss=float(row["stop_loss"]), take_profit=float(row["take_profit"]),
            reason=f"选股买入(评分{row['score']}): {str(row.get('reasons',''))[:60]}",
            execute_now_price=float(row["close"]),
        )
        self.refresh_account_views()
        QMessageBox.information(self, "模拟买入结果" if ok else "买入未执行", msg)

    # ------------------------------------------------------------------ 个股 AI 深度分析
    def _build_ai_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        lay.setSpacing(10)

        hdr = QHBoxLayout()
        t = QLabel("个股 AI 深度分析（本地 Ollama + DeepSeek 第二意见）")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        self.ed_ai_code = QLineEdit()
        self.ed_ai_code.setPlaceholderText("输入6位股票代码，如 000001")
        self.ed_ai_code.setMaximumWidth(200)
        hdr.addWidget(self.ed_ai_code)
        btn = QPushButton("生成 AI 分析")
        btn.setObjectName("PrimaryBtn")
        btn.clicked.connect(self.run_ai_stock)
        hdr.addWidget(btn)
        self.btn_ds_second = QPushButton("DeepSeek 第二意见复核")
        self.btn_ds_second.clicked.connect(self.run_deepseek_second_opinion)
        hdr.addWidget(self.btn_ds_second)
        lay.addLayout(hdr)

        cards = QHBoxLayout()
        cards.setSpacing(10)
        self.ai_card_dec = StatCard("AI 结论")
        self.ai_card_score = StatCard("量化评分")
        self.ai_card_entry = StatCard("建议买入区间")
        self.ai_card_sl = StatCard("止损价")
        self.ai_card_tp = StatCard("止盈目标")
        for c in (self.ai_card_dec, self.ai_card_score, self.ai_card_entry, self.ai_card_sl, self.ai_card_tp):
            cards.addWidget(c)
        lay.addLayout(cards)

        self.txt_ai_report = QPlainTextEdit()
        self.txt_ai_report.setReadOnly(True)
        lay.addWidget(self.txt_ai_report, 1)
        return page

    def run_ai_stock(self) -> None:
        code = self.ed_ai_code.text().strip().zfill(6)
        if not code.isdigit() or len(code) != 6:
            QMessageBox.information(self, "提示", "请输入正确的 6 位股票代码")
            return

        def task():
            names = self.repo.stock_names()
            name = names.get(code, code)
            hist = self.repo.get_hist(code, days=120)
            min5_res = self.repo.get_intraday_hist(code, period="5", ttl=120)
            min5_df = min5_res.df if min5_res.ok else None
            ind_map = self.repo.industry_map() if self.db.query_one("SELECT 1 FROM stock_industry LIMIT 1") else {}
            sec = ind_map.get(code, "")
            sec_df = self.sectors.load_cached(kind="industry")
            hot = self.sectors.hot_sector_set(sec_df, top_n=15)
            return self.ai.analyze_stock(code, name, hist, sector=sec, sector_rank=hot.get(sec), min5_df=min5_df)

        def done(res):
            self._last_ai_facts = res.get("facts") or {}
            dec = res["decision"]
            color = COLOR_UP if dec == "买入" else (COLOR_DOWN if dec == "回避" else COLOR_WARN)
            self.ai_card_dec.set_data(dec, f"引擎：{res['provider']}", color)
            self.ai_card_score.set_data(f"{res['score']} / 100", res.get("trade_date", ""))
            p = res.get("plan") or {}
            if p:
                self.ai_card_entry.set_data(f"{p['entry_low']} ~ {p['entry_high']}", f"参考收盘 {p['ref_close']}")
                self.ai_card_sl.set_data(f"{p['stop_loss']}", f"-{p['stop_pct']}%", COLOR_DOWN)
                self.ai_card_tp.set_data(f"{p['take_profit']}", f"盈亏比 {p['reward_risk']}:1", COLOR_UP)
            self.txt_ai_report.setPlainText(res["ai_text"])
            self.statusBar().showMessage(f"{code} AI 分析完成")

        self._run_bg(task, done, status_msg=f"正在分析 {code} ...")

    def run_deepseek_second_opinion(self) -> None:
        facts = getattr(self, "_last_ai_facts", None)
        if not facts:
            QMessageBox.information(self, "提示", "请先点击「生成 AI 分析」获取真实量化数据。")
            return

        def task():
            return self.ai.second_opinion_stock(facts, is_manual=True)

        def done(res):
            prev = self.txt_ai_report.toPlainText()
            self.txt_ai_report.setPlainText(f"{prev}\n\n{'=' * 40}\n{res['text']}")
            self._refresh_ai_budget_label()
            self.statusBar().showMessage("DeepSeek 第二意见复核完成")

        self._run_bg(task, done, status_msg="正在请求 DeepSeek 第二意见复核...")

    # ------------------------------------------------------------------ 4. 模拟交易
    def _build_trading_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        lay.setSpacing(10)

        hdr = QHBoxLayout()
        t = QLabel("模拟委托与自动交易中心（10000元模拟账户）")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        self.chk_auto = QCheckBox("开启盘中自动模拟交易")
        self.chk_auto.setChecked(bool(get_settings().get("auto_trade", "enabled", False)))
        self.chk_auto.toggled.connect(self._toggle_auto_trade)
        hdr.addWidget(self.chk_auto)
        btn_once = QPushButton("立即巡检（盯市+信号）")
        btn_once.setObjectName("PrimaryBtn")
        btn_once.clicked.connect(self._run_auto_once)
        hdr.addWidget(btn_once)
        lay.addLayout(hdr)

        # 手动模拟下单条
        box = QFrame()
        box.setObjectName("Card")
        bl = QHBoxLayout(box)
        bl.setContentsMargins(10, 8, 10, 8)
        self.ed_tr_code = QLineEdit()
        self.ed_tr_code.setPlaceholderText("代码如 000001")
        self.ed_tr_code.setMaximumWidth(110)
        self.sp_tr_price = QDoubleSpinBox()
        self.sp_tr_price.setRange(0.1, 9999.0)
        self.sp_tr_price.setValue(10.0)
        self.sp_tr_sl = QDoubleSpinBox()
        self.sp_tr_sl.setRange(0.1, 9999.0)
        self.sp_tr_sl.setValue(9.5)
        self.sp_tr_tp = QDoubleSpinBox()
        self.sp_tr_tp.setRange(0.1, 9999.0)
        self.sp_tr_tp.setValue(11.0)
        btn_buy = QPushButton("模拟买入（2%风险算手数）")
        btn_buy.setObjectName("SuccessBtn")
        btn_buy.clicked.connect(self._manual_buy)
        for lbl, w in (("代码", self.ed_tr_code), ("参考价", self.sp_tr_price), ("止损", self.sp_tr_sl), ("止盈", self.sp_tr_tp)):
            bl.addWidget(QLabel(lbl))
            bl.addWidget(w)
        bl.addWidget(btn_buy)
        bl.addStretch()
        lay.addWidget(box)

        split = QSplitter(Qt.Orientation.Vertical)
        ord_w = QWidget()
        ol = QVBoxLayout(ord_w)
        ol.setContentsMargins(0, 0, 0, 0)
        oh = QHBoxLayout()
        oh.addWidget(QLabel("模拟委托单（Pending / Filled / Cancelled）"))
        oh.addStretch()
        btn_cancel = QPushButton("撤回选中挂单")
        btn_cancel.setObjectName("DangerBtn")
        btn_cancel.clicked.connect(self._cancel_selected_order)
        oh.addWidget(btn_cancel)
        ol.addLayout(oh)
        self.tbl_orders = QTableWidget()
        self.tbl_orders.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        ol.addWidget(self.tbl_orders)
        split.addWidget(ord_w)

        ev_w = QWidget()
        el = QVBoxLayout(ev_w)
        el.setContentsMargins(0, 0, 0, 0)
        el.addWidget(QLabel("风控与交易事件摘要"))
        self.txt_events = QPlainTextEdit()
        self.txt_events.setReadOnly(True)
        el.addWidget(self.txt_events)
        split.addWidget(ev_w)
        split.setSizes([320, 180])
        lay.addWidget(split, 1)
        return page

    def _toggle_auto_trade(self, checked: bool) -> None:
        s = get_settings()
        s.set("auto_trade", "enabled", checked)
        s.save()
        self.lbl_auto_badge.setText(f"自动交易：{'运行中' if checked else '已暂停'}")
        self.lbl_auto_badge.setStyleSheet(f"color:{'#60a5fa' if checked else COLOR_FLAT}; font-size:12px;")

    def _run_auto_once(self) -> None:
        def task():
            cand = self.screener.load_cached()
            return self.trading.run_auto_cycle(cand, ignore_session=True)

        def done(events):
            self.refresh_account_views()
            QMessageBox.information(self, "自动巡检完成", "\n".join(events) if events else "当前无触发动作，持仓已更新。")

        self._run_bg(task, done, status_msg="正在执行模拟盯市与信号巡检...")

    def _manual_buy(self) -> None:
        code = self.ed_tr_code.text().strip().zfill(6)
        if not code.isdigit() or len(code) != 6:
            QMessageBox.information(self, "提示", "请输入 6 位股票代码")
            return
        names = self.repo.stock_names() if self.db.query_one("SELECT 1 FROM stock_list LIMIT 1") else {}
        ok, msg = self.trading.submit_buy(
            code=code, name=names.get(code, code),
            ref_price=self.sp_tr_price.value(),
            stop_loss=self.sp_tr_sl.value(),
            take_profit=self.sp_tr_tp.value(),
            reason="模拟交易页面手动下单",
            execute_now_price=self.sp_tr_price.value(),
        )
        self.refresh_account_views()
        QMessageBox.information(self, "下单结果" if ok else "下单未通过", msg)

    def _cancel_selected_order(self) -> None:
        r = self.tbl_orders.currentRow()
        if r < 0:
            return
        oid = int(self.tbl_orders.item(r, 0).text())
        _, msg = self.trading.cancel_order(oid)
        self.refresh_account_views()
        self.statusBar().showMessage(msg)

    # ------------------------------------------------------------------ 3.2 模拟持仓
    def _build_positions_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        hdr = QHBoxLayout()
        t = QLabel("模拟账户持仓（严格 T+1）")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        btn_mtm = QPushButton("刷新最新市值")
        btn_mtm.setObjectName("PrimaryBtn")
        btn_mtm.clicked.connect(self._mtm_positions)
        hdr.addWidget(btn_mtm)
        btn_sell = QPushButton("模拟卖出选中持仓")
        btn_sell.setObjectName("DangerBtn")
        btn_sell.clicked.connect(self._sell_selected_pos)
        hdr.addWidget(btn_sell)
        lay.addLayout(hdr)

        self.tbl_positions = QTableWidget()
        self.tbl_positions.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        lay.addWidget(self.tbl_positions, 1)
        return page

    def _mtm_positions(self) -> None:
        def task():
            sp = self.repo.spot(ttl=5)
            if sp.ok:
                return self.trading.mark_to_market(sp.df)
            return [sp.error]

        def done(events):
            self.refresh_account_views()
            self.statusBar().showMessage("持仓市值已刷新" + (f" ({len(events)}条事件)" if events else ""))

        self._run_bg(task, done, status_msg="正在刷新实时行情盯市...")

    def _sell_selected_pos(self) -> None:
        r = self.tbl_positions.currentRow()
        if r < 0:
            QMessageBox.information(self, "提示", "请先选中一条持仓")
            return
        code = self.tbl_positions.item(r, 0).text()
        price = float(self.tbl_positions.item(r, 5).text().replace(",", ""))
        ok, msg = self.trading.submit_sell(code, price, reason="持仓页手动模拟卖出")
        self.refresh_account_views()
        QMessageBox.information(self, "卖出结果" if ok else "卖出受限", msg)

    # ------------------------------------------------------------------ 4.2/4.3 历史成交与资金流水
    def _build_trades_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        t = QLabel("历史成交记录（可追溯每笔盈亏）")
        t.setObjectName("SectionTitle")
        lay.addWidget(t)
        self.tbl_trades = QTableWidget()
        lay.addWidget(self.tbl_trades, 1)
        return page

    def _build_ledger_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        t = QLabel("资金流水账本（可用/冻结资金变动）")
        t.setObjectName("SectionTitle")
        lay.addWidget(t)
        self.tbl_ledger = QTableWidget()
        lay.addWidget(self.tbl_ledger, 1)
        return page

    # ------------------------------------------------------------------ 5.1 历史回测
    def _build_backtest_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)
        lay.setSpacing(8)

        hdr = QHBoxLayout()
        t = QLabel("历史回测（默认最近一年 · 无未来函数）")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        self.lbl_bt_range = QLabel("回测区间：默认最近一年")
        self.lbl_bt_range.setObjectName("Muted")
        hdr.addWidget(self.lbl_bt_range)
        lay.addLayout(hdr)

        ctrl = QHBoxLayout()
        self.cmb_bt_pool = QComboBox()
        self.cmb_bt_pool.addItems(["沪深300前40只样本", "自定义股票代码"])
        self.ed_bt_codes = QLineEdit("000001,600519,300750,002594,600036,000858")
        self.ed_bt_codes.setMinimumWidth(180)
        self.sp_bt_cap = QDoubleSpinBox()
        self.sp_bt_cap.setRange(1000, 1e8)
        self.sp_bt_cap.setValue(10000.0)
        btn_bt = QPushButton("运行回测")
        btn_bt.setObjectName("PrimaryBtn")
        btn_bt.clicked.connect(self.run_backtest)
        btn_abc = QPushButton("对比 A/B/C 三套策略")
        btn_abc.clicked.connect(self.run_compare_abc)
        ctrl.addWidget(self.cmb_bt_pool)
        ctrl.addWidget(self.ed_bt_codes, 1)
        ctrl.addWidget(QLabel("初始资金(元)"))
        ctrl.addWidget(self.sp_bt_cap)
        ctrl.addWidget(btn_bt)
        ctrl.addWidget(btn_abc)
        lay.addLayout(ctrl)

        cards = QHBoxLayout()
        cards.setSpacing(10)
        self.bt_ret = StatCard("回测总收益")
        self.bt_win = StatCard("胜率")
        self.bt_pf = StatCard("盈亏比")
        self.bt_dd = StatCard("最大回撤")
        self.bt_cnt = StatCard("交易次数")
        for c in (self.bt_ret, self.bt_win, self.bt_pf, self.bt_dd, self.bt_cnt):
            cards.addWidget(c)
        lay.addLayout(cards)

        split = QSplitter(Qt.Orientation.Vertical)
        self.bt_chart = EquityChart("回测累计收益率 (%)")
        split.addWidget(self.bt_chart)
        self.tbl_bt_trades = QTableWidget()
        split.addWidget(self.tbl_bt_trades)
        split.setSizes([240, 260])
        lay.addWidget(split, 1)
        return page

    def run_backtest(self) -> None:
        pool_idx = self.cmb_bt_pool.currentIndex()
        custom_txt = self.ed_bt_codes.text()
        cap = self.sp_bt_cap.value()

        def task():
            names = self.repo.stock_names()
            if pool_idx == 0:
                cons = self.repo.index_constituents("000300")
                if cons.ok and not cons.empty:
                    codes = cons.df["code"].head(40).tolist()
                else:
                    codes = [c.strip() for c in custom_txt.split(",") if c.strip()]
            else:
                codes = [c.strip().zfill(6) for c in custom_txt.replace("，", ",").split(",") if c.strip()]
            return self.backtest.run(codes, names=names, initial_capital=cap)

        def done(res):
            m = res.metrics
            self.lbl_bt_range.setText(
                f"实际区间：{m.get('actual_start')} ~ {m.get('actual_end')}（{m.get('trading_days',0)} 交易日）| "
                f"完整度：{m.get('valid_codes',0)}/{m.get('requested_codes',0)} ({m.get('completeness_pct',0)}%)"
            )
            self.bt_ret.set_data(f"{m['total_return']:+.2f}%", f"净盈亏 {format_wan(m['net_pnl'])}", _pnl_color(m["total_return"]))
            self.bt_win.set_data(f"{m['win_rate']:.1f}%", f"均盈 {format_wan(m['avg_win'])}")
            self.bt_pf.set_data(f"{m['profit_factor']:.2f}", f"均亏 {format_wan(m['avg_loss'])} · 期望 {m.get('expected_return_pct',0):+.2f}%")
            self.bt_dd.set_data(f"{m['max_drawdown']:.2f}%", f"连亏最多 {m.get('max_consec_losses',0)} 次", COLOR_DOWN)
            self.bt_cnt.set_data(str(m["trade_count"]), f"均持 {m.get('avg_hold_days',0)} 日 · Run #{res.run_id}")
            if not res.equity_df.empty:
                self.bt_chart.plot_series(res.equity_df["date"].tolist(), res.equity_df["cum_return"].tolist())
            fill_table(
                self.tbl_bt_trades, res.trades_df,
                [("code", "代码"), ("name", "名称"), ("buy_date", "买入日"), ("buy_price", "买价(元)"), ("qty", "股数"),
                 ("sell_date", "卖出日"), ("sell_price", "卖价(元)"), ("fees", "税费(万元)"), ("pnl", "盈亏(万元)"),
                 ("pnl_pct", "盈亏%"), ("exit_reason", "卖出理由")],
                color_cols={"pnl", "pnl_pct"}, wan_cols={"fees", "pnl"},
            )
            self.statusBar().showMessage(f"回测完成，共 {m['trade_count']} 笔交易")

        self._run_bg(task, done, status_msg="正在加载近一年历史日线并运行回测...")

    def run_compare_abc(self) -> None:
        pool_idx = self.cmb_bt_pool.currentIndex()
        custom_txt = self.ed_bt_codes.text()
        cap = self.sp_bt_cap.value()

        def task():
            names = self.repo.stock_names()
            if pool_idx == 0:
                cons = self.repo.index_constituents("000300")
                codes = cons.df["code"].head(40).tolist() if (cons.ok and not cons.empty) else [c.strip() for c in custom_txt.split(",") if c.strip()]
            else:
                codes = [c.strip().zfill(6) for c in custom_txt.replace("，", ",").split(",") if c.strip()]
            return self.backtest.compare_strategies(codes, names=names, initial_capital=cap)

        def done(out):
            fill_table(
                self.tbl_bt_trades, out["table"],
                [("strategy", "策略"), ("total_return", "一年收益%"), ("net_pnl", "净盈亏(万元)"),
                 ("win_rate", "胜率%"), ("profit_factor", "盈亏比"), ("max_drawdown", "最大回撤%"),
                 ("trade_count", "次数"), ("avg_hold_days", "均持天数"), ("max_consec_losses", "连亏"),
                 ("expected_return_pct", "扣费期望%")],
                color_cols={"total_return", "net_pnl", "expected_return_pct"}, wan_cols={"net_pnl"},
            )
            QMessageBox.information(self, "A/B/C 三套策略近一年对照结果", out["summary"])

        self._run_bg(task, done, status_msg="正在公平对照回测 A/B/C 三套策略...")

    # ------------------------------------------------------------------ 5.4 每日复盘
    def _build_review_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(14, 12, 14, 12)

        hdr = QHBoxLayout()
        t = QLabel("每日收盘复盘报告（12 项完整复盘）")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        btn = QPushButton("生成今日复盘报告")
        btn.setObjectName("PrimaryBtn")
        btn.clicked.connect(self.run_daily_review)
        hdr.addWidget(btn)
        lay.addLayout(hdr)

        split = QSplitter(Qt.Orientation.Horizontal)
        self.lst_reports = QListWidget()
        self.lst_reports.setMaximumWidth(200)
        self.lst_reports.currentTextChanged.connect(self._load_report_text)
        split.addWidget(self.lst_reports)

        self.txt_report = QPlainTextEdit()
        self.txt_report.setReadOnly(True)
        split.addWidget(self.txt_report)
        lay.addWidget(split, 1)
        self._reload_report_list()
        return page

    def _reload_report_list(self) -> None:
        self.lst_reports.clear()
        for r in self.db.query("SELECT trade_date FROM reports ORDER BY trade_date DESC LIMIT 60"):
            self.lst_reports.addItem(r["trade_date"])

    def _load_report_text(self, td: str) -> None:
        if not td:
            return
        row = self.db.query_one("SELECT content FROM reports WHERE trade_date=?", (td,))
        if row:
            self.txt_report.setPlainText(row["content"])

    def run_daily_review(self) -> None:
        def done(res):
            self._reload_report_list()
            self.txt_report.setPlainText(res["content"])
            self.statusBar().showMessage(f"复盘报告已生成并导出: {res['file']}")

        self._run_bg(self.review.generate, done, status_msg="正在生成每日复盘报告...")

    # ------------------------------------------------------------------ 6. 系统设置（分组标签页，不堆砌长页面）
    def _build_settings_page(self) -> QWidget:
        page = QWidget()
        lay = QVBoxLayout(page)
        lay.setContentsMargins(16, 12, 16, 12)
        lay.setSpacing(10)

        hdr = QHBoxLayout()
        t = QLabel("系统设置 · 分组配置与诊断")
        t.setObjectName("SectionTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        btn_save = QPushButton("保存配置")
        btn_save.setObjectName("PrimaryBtn")
        btn_save.clicked.connect(self._save_settings)
        hdr.addWidget(btn_save)
        lay.addLayout(hdr)

        s = get_settings()
        tabs = QTabWidget()
        tabs.addTab(self.page_three_models, "三大模型管理 (GPT/Gemini/DS Pro)")

        # Tab 1: AI 模型与双模型配置
        tab_ai = QWidget()
        ai_lay = QVBoxLayout(tab_ai)
        ai_box = QFrame()
        ai_box.setObjectName("Card")
        fl_ai = QFormLayout(ai_box)
        self.cmb_ai_prov = QComboBox()
        self.cmb_ai_prov.addItems(["dual", "rule", "ollama", "openai"])
        self.cmb_ai_prov.setCurrentText(str(s.get("ai", "provider", "dual")))
        self.ed_ol_url = QLineEdit(str(s.get("ai", "ollama_url", "http://127.0.0.1:11434")))
        self.ed_ol_model = QLineEdit(str(s.get("ai", "ollama_model", "qwen3:8b")))
        self.ed_ai_url = QLineEdit(str(s.get("ai", "base_url", "https://api.deepseek.com/v1")))
        key_state = "已通过环境变量 DEEPSEEK_API_KEY 配置" if self.ai.client.has_deepseek_key() else "未检测到环境变量 DEEPSEEK_API_KEY（严禁写入配置文件）"
        self.lbl_ai_key_status = QLabel(key_state)
        self.lbl_ai_key_status.setObjectName("Muted")
        self.ed_ai_model = QLineEdit(str(s.get("ai", "model", "deepseek-flash")))
        self.chk_ds_enabled = QCheckBox("启用 DeepSeek 自动调用（默认关闭，仅公告/新闻/复核）")
        self.chk_ds_enabled.setChecked(bool(s.get("ai", "deepseek_enabled", False)))
        self.sp_ds_limit = QSpinBox()
        self.sp_ds_limit.setRange(0, 100)
        self.sp_ds_limit.setValue(int(s.get("ai", "deepseek_daily_auto_limit", 5)))
        self.sp_ds_budget = QDoubleSpinBox()
        self.sp_ds_budget.setRange(0.0, 50.0)
        self.sp_ds_budget.setSingleStep(0.1)
        self.sp_ds_budget.setValue(float(s.get("ai", "deepseek_daily_budget_rmb", 0.50)))
        self.lbl_ai_budget = QLabel("")
        self.lbl_ai_budget.setObjectName("Muted")
        self._refresh_ai_budget_label()
        btn_test_ai = QPushButton("测试 AI 接口连接")
        btn_test_ai.clicked.connect(self._test_ai_conn)

        fl_ai.addRow("AI 引擎模式 (dual/rule/ollama/openai)", self.cmb_ai_prov)
        fl_ai.addRow("Ollama 本地地址", self.ed_ol_url)
        fl_ai.addRow("Ollama 主力模型", self.ed_ol_model)
        fl_ai.addRow("DeepSeek Base URL", self.ed_ai_url)
        fl_ai.addRow("DeepSeek Key 状态", self.lbl_ai_key_status)
        fl_ai.addRow("DeepSeek 模型名称", self.ed_ai_model)
        fl_ai.addRow("", self.chk_ds_enabled)
        fl_ai.addRow("DeepSeek 每日自动上限(次)", self.sp_ds_limit)
        fl_ai.addRow("DeepSeek 每日费用上限(元)", self.sp_ds_budget)
        fl_ai.addRow("今日模型用量", self.lbl_ai_budget)
        fl_ai.addRow("", btn_test_ai)
        ai_lay.addWidget(ai_box)
        ai_lay.addStretch()
        tabs.addTab(tab_ai, "AI 与双模型配置")

        # Tab 2: 风险参数与模拟账户
        tab_risk = QWidget()
        r_lay = QVBoxLayout(tab_risk)
        r_box = QFrame()
        r_box.setObjectName("Card")
        fl_r = QFormLayout(r_box)
        self.sp_risk = QDoubleSpinBox()
        self.sp_risk.setRange(0.5, 10.0)
        self.sp_risk.setValue(float(s.get("account", "risk_per_trade", 0.02)) * 100)
        self.sp_max_pos = QSpinBox()
        self.sp_max_pos.setRange(1, 10)
        self.sp_max_pos.setValue(int(s.get("account", "max_positions", 3)))
        self.sp_hold = QSpinBox()
        self.sp_hold.setRange(1, 20)
        self.sp_hold.setValue(int(s.get("account", "max_hold_days", 5)))
        fl_r.addRow("单笔计划风险 (%)", self.sp_risk)
        fl_r.addRow("最大同时持仓只数", self.sp_max_pos)
        fl_r.addRow("最长持仓交易日", self.sp_hold)
        r_lay.addWidget(r_box)

        acc_box = QFrame()
        acc_box.setObjectName("Card")
        al = QHBoxLayout(acc_box)
        al.addWidget(QLabel("模拟账户管理（重置前将自动备份数据库）"))
        al.addStretch()
        btn_reset = QPushButton("重置模拟账户 (10000元)")
        btn_reset.setObjectName("DangerBtn")
        btn_reset.clicked.connect(self._reset_sim_account)
        al.addWidget(btn_reset)
        r_lay.addWidget(acc_box)
        r_lay.addStretch()
        tabs.addTab(tab_risk, "风控与模拟账户")

        # Tab 3: 行情监控与系统诊断
        tab_diag = QWidget()
        d_lay = QVBoxLayout(tab_diag)
        d_hdr = QHBoxLayout()
        self.lbl_telemetry = QLabel("行情监控指标：等待首次请求...")
        self.lbl_telemetry.setObjectName("Muted")
        self.lbl_telemetry.setWordWrap(True)
        btn_hc = QPushButton("运行系统自检")
        btn_hc.clicked.connect(self.run_health_check)
        d_hdr.addWidget(self.lbl_telemetry, 1)
        d_hdr.addWidget(btn_hc)
        d_lay.addLayout(d_hdr)
        self.tbl_data_log = QTableWidget()
        d_lay.addWidget(self.tbl_data_log, 1)
        tabs.addTab(tab_diag, "行情与系统诊断")

        # Tab 4: 数据库备份
        tab_bak = QWidget()
        b_lay = QVBoxLayout(tab_bak)
        b_card = QFrame()
        b_card.setObjectName("Card")
        bl = QVBoxLayout(b_card)
        bl.addWidget(QLabel("数据库备份与保护（database/mimi.db）"))
        info = QLabel("包含所有历史信号、模拟账户、持仓、成交记录与 AI 实战评估记录，任何升级不会清空数据。")
        info.setObjectName("Muted")
        info.setWordWrap(True)
        bl.addWidget(info)
        btn_bak = QPushButton("立即备份数据库")
        btn_bak.setObjectName("PrimaryBtn")
        btn_bak.clicked.connect(self._backup_db)
        bl.addWidget(btn_bak, 0, Qt.AlignmentFlag.AlignLeft)
        b_lay.addWidget(b_card)
        b_lay.addStretch()
        tabs.addTab(tab_bak, "数据库备份")

        lay.addWidget(tabs, 1)
        self._refresh_data_log()
        return page

    def _refresh_ai_budget_label(self) -> None:
        if hasattr(self, "lbl_ai_budget"):
            u = self.ai.router.get_today_usage()
            self.lbl_ai_budget.setText(
                f"自动 {u.get('auto_calls', 0)} 次 | 手动 {u.get('manual_calls', 0)} 次 | 估算费用 ¥{u.get('cost_rmb', 0.0):.4f}"
            )

    def _save_settings(self) -> None:
        s = get_settings()
        s.set("account", "risk_per_trade", round(self.sp_risk.value() / 100, 4))
        s.set("account", "max_positions", self.sp_max_pos.value())
        s.set("account", "max_hold_days", self.sp_hold.value())
        s.set("ai", "provider", self.cmb_ai_prov.currentText())
        s.set("ai", "base_url", self.ed_ai_url.text().strip())
        s.set("ai", "api_key", "")  # 严禁将密钥写入 settings.json
        s.set("ai", "model", self.ed_ai_model.text().strip())
        s.set("ai", "deepseek_enabled", self.chk_ds_enabled.isChecked())
        s.set("ai", "deepseek_daily_auto_limit", self.sp_ds_limit.value())
        s.set("ai", "deepseek_daily_budget_rmb", round(self.sp_ds_budget.value(), 2))
        s.set("ai", "ollama_url", self.ed_ol_url.text().strip())
        s.set("ai", "ollama_model", self.ed_ol_model.text().strip())
        s.save()
        self.ai.reload_client()
        self._refresh_ai_budget_label()
        QMessageBox.information(self, "保存成功", "系统参数已保存。")

    def _test_ai_conn(self) -> None:
        self._save_settings()
        ok, msg = self.ai.client.test_connection()
        QMessageBox.information(self, "AI 连接测试" if ok else "连接失败", msg)

    def _backup_db(self) -> None:
        p = self.db.backup("manual")
        QMessageBox.information(self, "备份成功", f"数据库已备份至：\n{p}")

    def _reset_sim_account(self) -> None:
        if QMessageBox.question(self, "确认重置", "确定重置模拟账户为 10000 元？原数据将自动备份。") == QMessageBox.StandardButton.Yes:
            self.trading.reset_account(10000.0)
            self.refresh_account_views()

    def _refresh_data_log(self) -> None:
        t = self.repo.telemetry_summary()
        if hasattr(self, "lbl_telemetry"):
            lat = f"{t['last_latency_sec']}s" if t.get("last_latency_sec") is not None else "--"
            blk = ",".join(t.get("blocked_sources", {}).keys()) or "无"
            self.lbl_telemetry.setText(
                f"行情监控：状态={t.get('last_status')} | 源={t.get('last_source') or '--'} | "
                f"延迟={lat} | 响应={t.get('last_resp_ms',0)}ms | 成功率={t.get('success_rate',100)}% | 冷却源={blk}"
            )
        df = self.repo.data_logs(100)
        fill_table(self.tbl_data_log, df,
                   [("fetched_at", "时间"), ("source", "数据源"), ("dataset", "数据集"),
                    ("data_type", "类型"), ("rows", "行数"), ("status", "状态"), ("message", "详情")])

    # ------------------------------------------------------------------ 统一刷新账户与持仓视图
    def refresh_account_views(self) -> None:
        s = self.trading.account_summary()
        self.card_total.set_data(
            format_wan(s["total"]),
            f"可用 {format_wan(s['cash'])} · 持仓 {s['position_count']}只 ({format_wan(s['market_value'])})",
        )
        self.card_ret.set_data(
            f"{s['cum_return']:+.2f}%",
            f"浮盈 {format_wan(s['floating_pnl'])} | 已实现 {format_wan(s['realized_pnl'])} | 回撤 {s['max_drawdown']:.2f}%",
            _pnl_color(s["cum_return"]),
        )

        eq = self.db.query_df("SELECT date, cum_return FROM equity_curve ORDER BY date")
        if not eq.empty:
            self.home_chart.plot_series(eq["date"].tolist(), eq["cum_return"].tolist())

        pos = self.db.query_df("SELECT * FROM positions ORDER BY buy_date, code")
        if not pos.empty:
            pos["float_pnl"] = (pos["last_price"].fillna(pos["buy_price"]) - pos["cost_price"]) * pos["qty"]
        fill_table(
            self.tbl_positions, pos,
            [("code", "代码"), ("name", "名称"), ("qty", "持仓"), ("avail_qty", "可卖(T+1)"),
             ("cost_price", "成本价(元)"), ("last_price", "现价(元)"), ("float_pnl", "浮动盈亏(万元)"),
             ("stop_loss", "止损(元)"), ("take_profit", "止盈(元)"), ("buy_date", "买入日"), ("hold_days", "天数")],
            color_cols={"float_pnl"}, wan_cols={"float_pnl"},
        )

        orders = self.db.query_df("SELECT * FROM orders ORDER BY id DESC LIMIT 100")
        fill_table(self.tbl_orders, orders,
                   [("id", "单号"), ("created_at", "时间"), ("code", "代码"), ("name", "名称"), ("side", "方向"),
                    ("qty", "股数"), ("limit_price", "委托价(元)"), ("frozen_amount", "冻结(万元)"), ("status", "状态"), ("note", "备注")],
                   wan_cols={"frozen_amount"})

        trades = self.db.query_df("SELECT * FROM trades ORDER BY id DESC LIMIT 200")
        fill_table(
            self.tbl_trades, trades,
            [("id", "编号"), ("code", "代码"), ("name", "名称"), ("status", "状态"),
             ("buy_time", "买入时间"), ("buy_price", "买价(元)"), ("qty", "股数"),
             ("sell_time", "卖出时间"), ("sell_price", "卖价(元)"), ("buy_fee", "买费(万元)"),
             ("sell_fee", "卖费(万元)"), ("sell_tax", "印花税(万元)"), ("pnl", "净盈亏(万元)"), ("pnl_pct", "盈亏%"),
             ("buy_reason", "买入理由"), ("sell_reason", "卖出理由")],
            color_cols={"pnl", "pnl_pct"}, wan_cols={"buy_fee", "sell_fee", "sell_tax", "pnl"},
        )

        ledger = self.db.query_df("SELECT * FROM cash_ledger ORDER BY id DESC LIMIT 200")
        fill_table(self.tbl_ledger, ledger,
                   [("id", "流水号"), ("ts", "时间"), ("ref_type", "类型"), ("change", "可用变动(万元)"),
                    ("frozen_change", "冻结变动(万元)"), ("cash_after", "可用余额(万元)"), ("frozen_after", "冻结余额(万元)"), ("note", "说明")],
                   color_cols={"change"}, wan_cols={"change", "frozen_change", "cash_after", "frozen_after"})

        evs = self.db.query("SELECT ts, level, message FROM events ORDER BY id DESC LIMIT 50")
        self.txt_events.setPlainText("\n".join(f"[{e['ts']}] {e['message']}" for e in evs))
        self._refresh_data_log()

    # ------------------------------------------------------------------ 定时巡检与盘后自动复盘
    def _setup_timers(self) -> None:
        self._timer = QTimer(self)
        self._timer.setInterval(int(get_settings().get("auto_trade", "interval_seconds", 60)) * 1000)
        self._timer.timeout.connect(self._on_tick)
        self._timer.start()

    def _on_tick(self) -> None:
        now = datetime.now()
        today = now.strftime("%Y-%m-%d")
        if get_settings().get("auto_trade", "enabled", False):
            cand = self.screener.load_cached()
            self._run_bg(lambda: self.trading.run_auto_cycle(cand, ignore_session=False),
                         lambda _: self.refresh_account_views(), status_msg="自动模拟交易巡检完成")
        post_t = str(get_settings().get("auto_trade", "post_close_time", "15:10"))
        if now.strftime("%H:%M") >= post_t and self.repo.is_trading_day(today):
            exists = self.db.query_one("SELECT 1 FROM reports WHERE trade_date=?", (today,))
            if not exists:
                self._run_bg(lambda: self.review.generate(today), lambda _: self._reload_report_list(),
                             status_msg="已自动生成今日收盘复盘报告")
