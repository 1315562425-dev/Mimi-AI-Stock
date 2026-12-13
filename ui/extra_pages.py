"""双引擎与历史追踪新增页面：盘中实时监控、历史信号追踪、策略效果评估与优化建议。"""
from __future__ import annotations

import pandas as pd
from PySide6.QtCore import Qt
from PySide6.QtWidgets import (
    QApplication,
    QCheckBox,
    QComboBox,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMessageBox,
    QPlainTextEdit,
    QPushButton,
    QSplitter,
    QTableWidget,
    QTabWidget,
    QVBoxLayout,
    QWidget,
)

from datetime import datetime

from backtest.evaluator import StrategyEvaluator
from core.market_rules import market_status
from strategies.intraday_monitor import IntradayMonitor, intraday_phase
from strategies.lhb_analyzer import LHBAnalyzer
from strategies.optimizer import StrategyOptimizer
from strategies.signal_tracker import SignalTracker
from ui.theme import COLOR_DOWN, COLOR_UP
from ui.widgets import StatCard, fill_table, format_wan


def _c(v: float) -> str:
    return COLOR_UP if v > 0 else (COLOR_DOWN if v < 0 else "#f0f6fc")


class IntradayMonitorPage(QWidget):
    def __init__(self, monitor: IntradayMonitor, repo, sectors, run_bg):
        super().__init__()
        self.monitor = monitor
        self.repo = repo
        self.sectors = sectors
        self.run_bg = run_bg

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 16, 14)

        hdr = QHBoxLayout()
        t = QLabel("盘中实时监控引擎（异动提醒 ≠ 买入信号）")
        t.setObjectName("PageTitle")
        hdr.addWidget(t)
        hdr.addStretch()

        now = datetime.now()
        is_td = self.repo.is_trading_day(now)
        _, m_label, _, _ = market_status(now, is_trading_day=is_td)
        wday = "一二三四五六日"[now.weekday()]
        self.lbl_phase = QLabel(f"{now:%Y-%m-%d} 周{wday} | 状态：{m_label} | 来源：-- | 更新：--")
        self.lbl_phase.setObjectName("Muted")
        hdr.addWidget(self.lbl_phase)

        self.chk_sim_test = QCheckBox("模拟测试模式(不入库)")
        hdr.addWidget(self.chk_sim_test)

        self.chk_sound = QCheckBox("声音提醒")
        self.chk_sound.setChecked(True)
        hdr.addWidget(self.chk_sound)

        self.chk_auto = QCheckBox("盘中自动监控")
        hdr.addWidget(self.chk_auto)

        btn = QPushButton("立即扫描盘中异动")
        btn.setObjectName("PrimaryBtn")
        btn.clicked.connect(self.scan_now)
        hdr.addWidget(btn)
        lay.addLayout(hdr)

        warn = QLabel("风险提示：09:15~09:25 集合竞价数据单独标记；异动提醒不构成买入信号，严禁仅凭短时涨幅追高。")
        warn.setStyleSheet("color:#d29922; padding:4px 0;")
        lay.addWidget(warn)

        self.tbl = QTableWidget()
        lay.addWidget(self.tbl, 1)
        self.load_recent()

    def load_recent(self) -> None:
        df = self.monitor.recent_alerts(80)
        fill_table(
            self.tbl, df,
            [("ts", "时间"), ("phase", "时段"), ("code", "代码"), ("name", "名称"), ("price", "最新价"),
             ("pct_chg", "涨跌%"), ("turnover", "换手%"), ("sector", "行业"), ("alert_type", "异动类型"),
             ("score", "评分"), ("reason", "异动原因"), ("risk_hint", "风险提示"), ("data_status", "行情状态")],
            color_cols={"pct_chg"},
        )

    def scan_now(self) -> None:
        sim_mode = self.chk_sim_test.isChecked()

        def task():
            ind_map = self.repo.industry_map() if self.repo.db.query_one("SELECT 1 FROM stock_industry LIMIT 1") else {}
            sec_df = self.sectors.load_cached(kind="industry")
            sec_pct = dict(zip(sec_df["name"], sec_df["pct_chg"])) if not sec_df.empty else {}
            return self.monitor.scan(industry_map=ind_map, sector_pct_map=sec_pct, sim_test=sim_mode)

        def done(res):
            now = datetime.now()
            wday = "一二三四五六日"[now.weekday()]
            st_txt = res.get("phase_label") or res.get("status_label", "--")
            if res.get("sim_test"):
                st_txt += " [模拟测试]"
            self.lbl_phase.setText(
                f"{now:%Y-%m-%d} 周{wday} | 状态：{st_txt} | 来源：{res.get('source','--')} | 更新：{res.get('source_time') or '--'}"
            )
            if not res["ok"]:
                QMessageBox.information(self, "盘中监控状态", res["error"])
                return
            df = res["alerts"]
            if not df.empty:
                fill_table(
                    self.tbl, df,
                    [("ts", "时间"), ("phase", "时段"), ("code", "代码"), ("name", "名称"), ("price", "最新价"),
                     ("pct_chg", "涨跌%"), ("amount", "成交额(万元)"), ("turnover", "换手%"), ("sector", "行业"),
                     ("alert_type", "异动类型"), ("score", "评分"), ("reason", "异动原因"), ("risk_hint", "风险提示"),
                     ("data_status", "行情状态")],
                    color_cols={"pct_chg"}, wan_cols={"amount"},
                )
                if self.chk_sound.isChecked():
                    QApplication.beep()
            else:
                self.load_recent()

        self.run_bg(task, done, status_msg="正在扫描盘中实时异动...")


class SignalTrackerPage(QWidget):
    def __init__(self, tracker: SignalTracker, run_bg, advisor=None):
        super().__init__()
        self.tracker = tracker
        self.run_bg = run_bg
        self.advisor = advisor
        self.evaluator = StrategyEvaluator(tracker.db)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 16, 14)
        hdr = QHBoxLayout()
        t = QLabel("历史信号追踪与实际交易记录（三类记录严格分离）")
        t.setObjectName("PageTitle")
        hdr.addWidget(t)
        hdr.addStretch()

        self.cmb_days = QComboBox()
        self.cmb_days.addItems(["全部历史", "最近7天", "最近30天", "最近90天"])
        self.cmb_days.currentIndexChanged.connect(self.reload)
        hdr.addWidget(self.cmb_days)

        btn = QPushButton("立即追踪更新系统信号")
        btn.setObjectName("PrimaryBtn")
        btn.clicked.connect(self.track_now)
        hdr.addWidget(btn)
        lay.addLayout(hdr)

        # 三类独立统计卡片
        cards = QHBoxLayout()
        self.c_sys = StatCard("1. 系统推荐胜率(非实际交易)")
        self.c_usr = StatCard("2. 我的实际买入盈亏")
        self.c_sim = StatCard("3. 我的模拟交易盈亏")
        for c in (self.c_sys, self.c_usr, self.c_sim):
            cards.addWidget(c)
        lay.addLayout(cards)

        tabs = QTabWidget()
        self.tbl = QTableWidget()
        self.tbl_user_actual = QTableWidget()
        self.tbl_sim_trades = QTableWidget()
        tabs.addTab(self.tbl, "系统推荐记录（仅评估推荐表现）")
        tabs.addTab(self.tbl_user_actual, "我的实际买入（个人实盘档案）")
        tabs.addTab(self.tbl_sim_trades, "我的模拟交易（10000元模拟账户）")
        lay.addWidget(tabs, 1)
        self.reload()

    def reload(self) -> None:
        if self.advisor:
            self.advisor.sync_existing_holdings_actions()
        days_map = {0: None, 1: 7, 2: 30, 3: 90}
        df = self.tracker.query_history(days=days_map[self.cmb_days.currentIndex()])
        fill_table(
            self.tbl, df,
            [("trade_date", "选股日"), ("rank", "排名"), ("code", "代码"), ("name", "名称"), ("sector", "行业"),
             ("score", "评分"), ("price", "信号价"), ("ret_1d", "1日%"), ("ret_3d", "3日%"), ("ret_5d", "5日%"),
             ("max_gain_5d", "最高%"), ("max_dd_5d", "回撤%"), ("hit_tp", "止盈"), ("hit_sl", "止损"),
             ("entry_valid", "区间有效"), ("track_status", "追踪状态"), ("data_source", "数据源")],
            color_cols={"ret_1d", "ret_3d", "ret_5d", "max_gain_5d", "max_dd_5d"},
        )

        # 我的实际买入（个人实盘档案动作记录）
        u_df = self.tracker.db.query_df("SELECT * FROM user_trade_actions ORDER BY id DESC LIMIT 200")
        fill_table(
            self.tbl_user_actual, u_df,
            [("id", "流水"), ("holding_id", "档案ID"), ("trade_date", "日期"), ("code", "代码"), ("name", "名称"),
             ("action_type", "操作"), ("price", "价格(元)"), ("qty", "股数"), ("fees", "费用(万元)"),
             ("realized_pnl", "实际盈亏(万元)"), ("realized_pnl_pct", "盈亏%"), ("reason", "理由")],
            color_cols={"realized_pnl", "realized_pnl_pct"}, wan_cols={"fees", "realized_pnl"},
        )

        # 我的模拟交易（10000元模拟账户真实模拟成交）
        s_df = self.tracker.db.query_df("SELECT * FROM trades ORDER BY id DESC LIMIT 200")
        fill_table(
            self.tbl_sim_trades, s_df,
            [("id", "单号"), ("code", "代码"), ("name", "名称"), ("status", "状态"),
             ("buy_date", "买入日"), ("buy_price", "买价(元)"), ("qty", "股数"),
             ("sell_date", "卖出日"), ("sell_price", "卖价(元)"), ("pnl", "模拟盈亏(万元)"), ("pnl_pct", "盈亏%"),
             ("buy_reason", "买入理由"), ("sell_reason", "卖出理由")],
            color_cols={"pnl", "pnl_pct"}, wan_cols={"pnl"},
        )

        # 更新三类独立统计
        sep = self.evaluator.separate_performance_summary()
        ss, ua, pt = sep["system_signals"], sep["user_actual"], sep["paper_trading"]
        self.c_sys.set_data(
            f"上涨 {ss['up_ratio']:.1f}% | 均 {ss['avg_ret']:+.2f}%",
            f"推荐 {ss['total']} 条(已追踪 {ss['tracked']}) · 未买不计入实盘盈亏",
            _c(ss["avg_ret"]),
        )
        self.c_usr.set_data(
            f"{format_wan(ua['total_pnl'])} | 胜率 {ua['win_rate']:.1f}%",
            f"记录 {ua['total_records']} 笔(平仓 {ua['closed_count']}) · 均盈 {format_wan(ua['avg_win'])} / 均亏 {format_wan(ua['avg_loss'])} / 回撤 {format_wan(ua['max_drawdown_amt'])}",
            _c(ua["total_pnl"]),
        )
        self.c_sim.set_data(
            f"{format_wan(pt['total_pnl'])} | 胜率 {pt['win_rate']:.1f}%",
            f"成交 {pt['total_records']} 笔(平仓 {pt['closed_count']}) · 均盈 {format_wan(pt['avg_win'])} / 均亏 {format_wan(pt['avg_loss'])} / 回撤 {pt['max_drawdown_pct']:.2f}%",
            _c(pt["total_pnl"]),
        )

    def track_now(self) -> None:
        def done(res):
            self.reload()
            QMessageBox.information(
                self, "信号追踪完成",
                f"检查 {res['checked']} 条待追踪信号：更新 {res['updated']} 条，数据缺失 {res['missing']} 条。",
            )

        self.run_bg(self.tracker.track_pending_signals, done, status_msg="正在用真实日线追踪历史信号...")


class StrategyEvalPage(QWidget):
    def __init__(self, db, run_bg):
        super().__init__()
        self.evaluator = StrategyEvaluator(db)
        self.optimizer = StrategyOptimizer(db)
        self.run_bg = run_bg

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 16, 14)

        hdr = QHBoxLayout()
        t = QLabel("策略效果评估与优化建议（严格区分三类收益）")
        t.setObjectName("PageTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        self.cmb_days = QComboBox()
        self.cmb_days.addItems(["最近30天", "最近7天", "最近90天", "全部历史"])
        self.cmb_days.currentIndexChanged.connect(self.refresh_eval)
        hdr.addWidget(self.cmb_days)
        btn = QPushButton("刷新评估与优化建议")
        btn.setObjectName("PrimaryBtn")
        btn.clicked.connect(self.refresh_eval)
        hdr.addWidget(btn)
        lay.addLayout(hdr)

        cards = QHBoxLayout()
        self.c_theo = StatCard("1. 理论选股表现")
        self.c_plan = StatCard("2. 参考买价模拟")
        self.c_real = StatCard("3. 模拟账户实盘")
        self.c_ext = StatCard("极值 (最大涨/回撤)")
        for c in (self.c_theo, self.c_plan, self.c_real, self.c_ext):
            cards.addWidget(c)
        lay.addLayout(cards)

        tabs = QTabWidget()
        self.tab_eval = tabs
        tabs.addTab(self._build_ai_eval_tab(), "AI实战评估中心")
        self.tbl_bucket = QTableWidget()
        self.tbl_sector = QTableWidget()
        self.txt_opt = QPlainTextEdit()
        self.txt_opt.setReadOnly(True)
        self.tbl_ver = QTableWidget()
        tabs.addTab(self.tbl_bucket, "分评分区间表现")
        tabs.addTab(self.tbl_sector, "分板块表现")
        tabs.addTab(self.txt_opt, "策略优化建议（仅建议不自动改参）")
        tabs.addTab(self.tbl_ver, "策略版本记录")
        lay.addWidget(tabs, 1)
        self.refresh_eval()

    def _build_ai_eval_tab(self) -> QWidget:
        w = QWidget()
        v = QVBoxLayout(w)
        v.setContentsMargins(8, 8, 8, 8)
        v.setSpacing(8)

        row = QHBoxLayout()
        self.c_ai_quant = StatCard("纯量化组")
        self.c_ai_assist = StatCard("AI辅助组(无重大风险)")
        self.c_ai_div = StatCard("AI与量化分歧组")
        self.c_ai_agree = StatCard("AI与量化一致率")
        for c in (self.c_ai_quant, self.c_ai_assist, self.c_ai_div, self.c_ai_agree):
            row.addWidget(c)
        v.addLayout(row)

        self.lbl_ai_eval_warn = QLabel("说明：两组采用完全相同的交易成本(0.25%)、日期与成交约束；样本 < 20 笔时仅供参考；无AI历史记录不事后补造。")
        self.lbl_ai_eval_warn.setObjectName("Muted")
        v.addWidget(self.lbl_ai_eval_warn)

        self.tbl_ai_eval = QTableWidget()
        v.addWidget(self.tbl_ai_eval, 1)
        return w

    def refresh_eval(self) -> None:
        days_map = {0: 30, 1: 7, 2: 90, 3: None}
        days = days_map[self.cmb_days.currentIndex()]
        ev = self.evaluator.evaluate(days=days)
        th, pl, ac = ev["theoretical"], ev["planned_sim"], ev["actual_paper"]

        self.c_theo.set_data(
            f"均收益 {th['avg_ret']:+.2f}%",
            f"样本 {th['tracked']}/{th['total']} | 涨 {th['up_ratio']:.1f}%",
            _c(th["avg_ret"]),
        )
        self.c_plan.set_data(
            f"净均 {pl['avg_net_ret']:+.2f}%",
            f"可买样本 {pl['eligible']} | 胜率 {pl['win_rate']:.1f}%",
            _c(pl["avg_net_ret"]),
        )
        self.c_real.set_data(
            f"{format_wan(ac['total_pnl'])}",
            f"实盘 {ac['trades']} 笔 | 胜率 {ac['win_rate']:.1f}%",
            _c(ac["total_pnl"]),
        )
        self.c_ext.set_data(
            f"{th['max_gain']:+.1f}% / {th['max_dd']:+.1f}%",
            f"均盈 {th['avg_win']:+.2f}% | 均亏 {th['avg_loss']:+.2f}%",
        )

        fill_table(self.tbl_bucket, ev["by_score_bucket"],
                   [("bucket", "评分区间"), ("count", "样本数"), ("avg_ret", "平均收益%"), ("win_rate", "上涨比例%")],
                   color_cols={"avg_ret"})
        fill_table(self.tbl_sector, ev["by_sector"],
                   [("sector", "板块"), ("count", "样本数"), ("avg_ret", "平均收益%"), ("win_rate", "上涨比例%")],
                   color_cols={"avg_ret"})
        self.txt_opt.setPlainText(self.optimizer.generate_suggestions(days=days))
        fill_table(self.tbl_ver, self.optimizer.list_versions(),
                   [("id", "ID"), ("version", "版本"), ("created_at", "时间"), ("reason", "调整原因"), ("note", "备注")])

        # 刷新 AI 实战评估中心
        aev = self.evaluator.evaluate_ai_vs_quant(days=days)
        qa, aa, ad = aev["quant_all"], aev["ai_assisted"], aev["ai_divergent"]

        def _fmt_g(g: dict) -> tuple[str, str]:
            warn = f" · {g['sample_warning']}" if g.get("sample_warning") else ""
            top = f"胜率 {g['win_rate']:.1f}% | 净均 {g['avg_net_ret']:+.2f}%"
            sub = (
                f"样本 {g['count']} | 盈亏比 {g['profit_factor']:.2f} | 回撤 {g['max_dd']:.1f}% | "
                f"T1/3/5: {g['avg_ret_1d']:+.1f}/{g['avg_ret_3d']:+.1f}/{g['avg_ret_5d']:+.1f}%{warn}"
            )
            return top, sub

        qt, qs = _fmt_g(qa)
        at, asub = _fmt_g(aa)
        dt, ds = _fmt_g(ad)
        self.c_ai_quant.set_data(qt, qs, _c(qa["avg_net_ret"]))
        self.c_ai_assist.set_data(at, asub, _c(aa["avg_net_ret"]))
        self.c_ai_div.set_data(dt, ds, _c(ad["avg_net_ret"]))
        self.c_ai_agree.set_data(
            f"{aev['ai_agreement_rate']:.1f}%",
            f"有AI记录可买样本 {aev['ai_recorded_count']} 笔",
            "#58a6ff",
        )

        fill_table(
            self.tbl_ai_eval, aev["details"],
            [("trade_date", "日期"), ("code", "代码"), ("name", "名称"), ("score", "量化分"),
             ("price", "推荐价"), ("ai_decision_disp", "AI意见"), ("ai_model_disp", "模型"),
             ("ai_alignment_disp", "一致性"), ("ret_1d", "T+1%"), ("ret_3d", "T+3%"), ("ret_5d", "T+5%"),
             ("max_gain_5d", "最大有利%"), ("max_dd_5d", "最大不利%"), ("net_ret", "扣费模拟%"),
             ("track_status", "追踪状态")],
            color_cols={"ret_1d", "ret_3d", "ret_5d", "max_gain_5d", "max_dd_5d", "net_ret"},
        )


class LHBPage(QWidget):
    """9. 龙虎榜（真实数据、前五席位分析、历史追踪，金额统一万元）。"""

    def __init__(self, lhb: LHBAnalyzer, run_bg):
        super().__init__()
        self.lhb = lhb
        self.run_bg = run_bg
        self._cur_df = pd.DataFrame()

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 16, 14)

        hdr = QHBoxLayout()
        t = QLabel("龙虎榜 · 席位深度分析与历史追踪（金额单位：万元）")
        t.setObjectName("PageTitle")
        hdr.addWidget(t)
        hdr.addStretch()

        self.ed_code = QLineEdit()
        self.ed_code.setPlaceholderText("代码/名称")
        self.ed_code.setFixedWidth(110)
        self.ed_reason = QLineEdit()
        self.ed_reason.setPlaceholderText("上榜原因关键词")
        self.ed_reason.setFixedWidth(130)
        btn_q = QPushButton("查询历史")
        btn_q.clicked.connect(self.reload)
        btn_fetch = QPushButton("拉取最新龙虎榜")
        btn_fetch.setObjectName("PrimaryBtn")
        btn_fetch.clicked.connect(self.fetch_latest)
        btn_track = QPushButton("追踪上榜后收益")
        btn_track.clicked.connect(self.track_latest)

        for w in (self.ed_code, self.ed_reason, btn_q, btn_fetch, btn_track):
            hdr.addWidget(w)
        lay.addLayout(hdr)

        self.lbl_meta = QLabel("提示：点击任意龙虎榜记录，即可加载真实买入/卖出前五席位与机构动向分析。")
        self.lbl_meta.setObjectName("Muted")
        lay.addWidget(self.lbl_meta)

        split = QSplitter(Qt.Orientation.Vertical)
        self.tbl = QTableWidget()
        self.tbl.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        self.tbl.currentCellChanged.connect(self._on_select)
        split.addWidget(self.tbl)

        bot = QSplitter(Qt.Orientation.Horizontal)
        self.tbl_buy_seats = QTableWidget()
        self.tbl_sell_seats = QTableWidget()
        self.txt_analysis = QPlainTextEdit()
        self.txt_analysis.setReadOnly(True)
        bot.addWidget(self.tbl_buy_seats)
        bot.addWidget(self.tbl_sell_seats)
        bot.addWidget(self.txt_analysis)
        split.addWidget(bot)
        lay.addWidget(split, 1)

        self.reload()

    def reload(self) -> None:
        df = self.lhb.query_history(code=self.ed_code.text().strip(), reason=self.ed_reason.text().strip())
        self._cur_df = df
        fill_table(
            self.tbl, df,
            [("trade_date", "上榜日"), ("code", "代码"), ("name", "名称"), ("close", "收盘(元)"),
             ("pct_chg", "涨跌%"), ("amount", "成交额(万元)"), ("buy_amt", "总买(万元)"),
             ("sell_amt", "总卖(万元)"), ("net_buy", "净买(万元)"), ("inst_net", "机构净买(万元)"),
             ("conclusion", "分析结论"), ("ret_1d", "1日%"), ("ret_3d", "3日%"), ("ret_5d", "5日%"),
             ("reason", "上榜原因"), ("data_source", "数据源")],
            color_cols={"pct_chg", "net_buy", "inst_net", "ret_1d", "ret_3d", "ret_5d"},
            wan_cols={"amount", "buy_amt", "sell_amt", "net_buy", "inst_net"},
        )

    def fetch_latest(self) -> None:
        def done(res):
            if not res["ok"]:
                QMessageBox.information(self, "龙虎榜提示", res["error"])
                return
            self.lbl_meta.setText(f"数据源：{res['source']} | 日期：{res['trade_date']} | 更新时间：{res['fetched_at']} | 共 {len(res['df'])} 条")
            self.reload()

        self.run_bg(self.lhb.fetch_and_save, done, status_msg="正在拉取最新真实龙虎榜数据...")

    def track_latest(self) -> None:
        def done(res):
            self.reload()
            QMessageBox.information(self, "追踪完成", f"检查 {res['checked']} 条，更新 {res['updated']} 条后续收益。")

        self.run_bg(self.lhb.track_history, done, status_msg="正在追踪龙虎榜上榜后 1/3/5 日表现...")

    def _on_select(self, row: int, *_args) -> None:
        if row < 0 or self._cur_df.empty or row >= len(self._cur_df):
            return
        r = self._cur_df.iloc[row]
        code, td, name = str(r["code"]), str(r["trade_date"]), str(r.get("name", ""))

        def done(res):
            if not res["ok"]:
                self.txt_analysis.setPlainText(res["error"])
                return
            fill_table(
                self.tbl_buy_seats, res["buy_seats"],
                [("rank", "买席"), ("seat_name", "买入营业部"), ("buy_amt", "买入(万元)"), ("sell_amt", "卖出(万元)"), ("net_amt", "净额(万元)")],
                color_cols={"net_amt"}, wan_cols={"buy_amt", "sell_amt", "net_amt"},
            )
            fill_table(
                self.tbl_sell_seats, res["sell_seats"],
                [("rank", "卖席"), ("seat_name", "卖出营业部"), ("buy_amt", "买入(万元)"), ("sell_amt", "卖出(万元)"), ("net_amt", "净额(万元)")],
                color_cols={"net_amt"}, wan_cols={"buy_amt", "sell_amt", "net_amt"},
            )
            self.txt_analysis.setPlainText(res["analysis_text"])
            self.reload()

        self.run_bg(lambda: self.lhb.analyze_stock_seats(code, td, name), done, status_msg=f"正在获取 {code} 龙虎榜前五席位...")
