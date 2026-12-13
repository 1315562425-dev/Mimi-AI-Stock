"""我的持仓顾问与个人持仓自动驾驶页面（Page 14）。"""
from __future__ import annotations

import json

import pandas as pd
from PySide6.QtCore import Qt
from PySide6.QtWidgets import (
    QDoubleSpinBox,
    QFileDialog,
    QFrame,
    QHBoxLayout,
    QLabel,
    QLineEdit,
    QMessageBox,
    QPlainTextEdit,
    QProgressBar,
    QPushButton,
    QScrollArea,
    QSpinBox,
    QSplitter,
    QTableWidget,
    QTabWidget,
    QVBoxLayout,
    QWidget,
)

from strategies.autopilot import AutopilotEngine, evaluate_pre_buy_state
from strategies.indicators import add_indicators
from strategies.position_advisor import PositionAdvisor
from strategies.scoring_v2 import SCORE_VERSION, score_stock_v2
from ui.theme import COLOR_DOWN, COLOR_FLAT, COLOR_UP, COLOR_WARN
from ui.widgets import StatCard, fill_table, format_wan


class StockRecommendationPage(QWidget):
    """2. 股票推荐（100分7维度实验评分、卡片式终端布局、最多5只、不凑数）。"""

    def __init__(self, autopilot: AutopilotEngine, screener, trading, advisor: PositionAdvisor, run_bg,
                 sectors=None, open_all_cb=None):
        super().__init__()
        self.autopilot = autopilot
        self.screener = screener
        self.trading = trading
        self.advisor = advisor
        self.run_bg = run_bg
        self.sectors = sectors
        self.open_all_cb = open_all_cb
        self._picks: list[dict] = []

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 16, 14)
        lay.setSpacing(10)

        # 顶部：标题 + 按钮
        hdr = QHBoxLayout()
        t = QLabel("AI 选股 · 每日精选（≥80分正式精选 · 不足允许空仓）")
        t.setObjectName("PageTitle")
        hdr.addWidget(t)
        hdr.addStretch()

        btn_all = QPushButton("全部候选列表 →")
        if self.open_all_cb:
            btn_all.clicked.connect(self.open_all_cb)
        hdr.addWidget(btn_all)

        btn = QPushButton("刷新精选")
        btn.setObjectName("PrimaryBtn")
        btn.clicked.connect(self.refresh)
        hdr.addWidget(btn)
        lay.addLayout(hdr)

        # 顶部状态卡片条：市场环境 / 今日精选数量 / 数据更新时间 / 数据质量状态
        top_cards = QHBoxLayout()
        top_cards.setSpacing(10)
        self.c_mkt = StatCard("市场环境")
        self.c_cnt = StatCard("今日精选数量")
        self.c_time = StatCard("数据更新时间")
        self.c_qual = StatCard("数据质量状态")
        for c in (self.c_mkt, self.c_cnt, self.c_time, self.c_qual):
            top_cards.addWidget(c)
        lay.addLayout(top_cards)

        # 中间+下方使用可拖动 QSplitter，不再写死高度
        main_split = QSplitter(Qt.Orientation.Vertical)

        card_panel = QWidget()
        cp_lay = QVBoxLayout(card_panel)
        cp_lay.setContentsMargins(0, 4, 0, 0)
        cp_lay.setSpacing(6)
        self.lbl_formal_hdr = QLabel("★ 正式精选（≥80分 · 最多5只，不足不凑数）")
        self.lbl_formal_hdr.setStyleSheet("font-weight:bold; color:#60a5fa; padding:2px 0;")
        cp_lay.addWidget(self.lbl_formal_hdr)

        self.scroll = QScrollArea()
        self.scroll.setWidgetResizable(True)
        self.scroll.setMinimumHeight(230)
        self.scroll.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.scroll.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
        self.scroll.setFrameShape(QFrame.Shape.NoFrame)
        self.cards_container = QWidget()
        self.cards_layout = QHBoxLayout(self.cards_container)
        self.cards_layout.setContentsMargins(2, 2, 2, 2)
        self.cards_layout.setSpacing(12)
        self.scroll.setWidget(self.cards_container)
        cp_lay.addWidget(self.scroll, 1)

        self.lbl_backup_hdr = QLabel("◇ 候补观察区（75~79分 · 仅作备选参考，不冒充正式精选）")
        self.lbl_backup_hdr.setStyleSheet("font-weight:bold; color:#f59e0b; padding:2px 0;")
        cp_lay.addWidget(self.lbl_backup_hdr)
        self.tbl_backup = QTableWidget()
        self.tbl_backup.setMinimumHeight(85)
        self.tbl_backup.setMaximumHeight(165)
        self.tbl_backup.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        self.tbl_backup.currentCellChanged.connect(self._on_select_backup)
        cp_lay.addWidget(self.tbl_backup)

        main_split.addWidget(card_panel)

        # 下方：评分详细拆解 / 买卖条件与风险分析 / 历史推荐表现
        tabs = QTabWidget()
        self.txt_breakdown = QPlainTextEdit()
        self.txt_breakdown.setReadOnly(True)
        self.txt_risk = QPlainTextEdit()
        self.txt_risk.setReadOnly(True)
        self.tbl_hist_perf = QTableWidget()
        tabs.addTab(self.txt_breakdown, "评分详细拆解（7维度）")
        tabs.addTab(self.txt_risk, "买卖条件与风险分析")
        tabs.addTab(self.tbl_hist_perf, "历史推荐表现（T+1/3/5验证）")
        main_split.addWidget(tabs)
        main_split.setSizes([380, 240])
        lay.addWidget(main_split, 1)

    def refresh(self) -> None:
        def task():
            mkt = self.autopilot.assess_today_market()
            cand = self.screener.load_cached()
            sec_df = self.sectors.load_cached(kind="industry") if self.sectors else pd.DataFrame()
            hot_map = self.sectors.hot_sector_set(sec_df, top_n=20) if (self.sectors and not sec_df.empty) else {}
            ind_map = self.advisor.repo.industry_map() if self.advisor.db.query_one("SELECT 1 FROM stock_industry LIMIT 1") else {}

            formal_list = []
            backup_list = []
            if not cand.empty:
                pool = cand.head(25)  # 对初选前25只做真实日线100分7维度重算
                for _, r in pool.iterrows():
                    code = str(r["code"]).zfill(6)
                    hist = self.advisor.repo.get_hist(code, days=90)
                    if hist.empty or len(hist) < 25:
                        continue
                    ind = add_indicators(hist)
                    last = ind.iloc[-1].copy()
                    last["code"] = code
                    last["name"] = str(r["name"])
                    sec = str(r.get("sector") or ind_map.get(code, "") or "")
                    srank = hot_map.get(sec)
                    v2 = score_stock_v2(
                        last, sector_rank=srank, market_advice=mkt.get("advice"),
                        lhb_net_buy=None, sector_inflow_rank=srank,
                        data_status=mkt.get("status_label", "延迟"),
                        data_time=mkt.get("data_time", ""),
                    )
                    item = {
                        "code": code, "name": str(r["name"]), "sector": sec or "--",
                        "price": round(float(last["close"]), 2), "pct_chg": float(r.get("pct_chg") or 0),
                        "trade_date": str(last["date"]),
                        **v2,
                    }
                    if v2["tier"] == "formal":
                        formal_list.append(item)
                    elif v2["tier"] == "backup":
                        backup_list.append(item)

            formal_list.sort(key=lambda x: x["score"], reverse=True)
            backup_list.sort(key=lambda x: x["score"], reverse=True)
            final = formal_list[:5]
            for i, p in enumerate(final, 1):
                p["rank"] = i
            backups = backup_list[:8]
            for i, p in enumerate(backups, 1):
                p["rank"] = i

            # 留痕保存实验评分历史（不覆盖已有版本）
            with self.advisor.db.transaction() as c:
                for p in final:
                    exists = c.execute(
                        "SELECT 1 FROM signal_history WHERE trade_date=? AND code=? AND strategy_ver=?",
                        (p["trade_date"], p["code"], SCORE_VERSION),
                    ).fetchone()
                    if not exists:
                        c.execute(
                            "INSERT OR IGNORE INTO signal_history(trade_date,code,name,sector,rank,score,sub_scores,"
                            "price,entry_low,entry_high,stop_loss,take_profit,hold_days,reason,risk_hint,"
                            "strategy_ver,data_source,data_time,track_status) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                            (
                                p["trade_date"], p["code"], p["name"], p["sector"], p["rank"], p["score"],
                                json.dumps({k: v[0] for k, v in p["dims"].items()}, ensure_ascii=False),
                                p["price"], p["entry_low"], p["entry_high"], p["stop_loss"], p["tp1"], 5,
                                p["explain_line"], p["risk_hint"], SCORE_VERSION,
                                mkt.get("source", ""), p.get("data_time", ""), "pending",
                            ),
                        )

            # 为每日精选 3~5 只股票获取或调用真实大模型（优先复用缓存，Ollama 离线显示 AI暂不可用）
            if final and self.advisor and self.advisor.ai:
                cmp_list = self.advisor.ai.compare_quant_and_ai(
                    final,
                    market_regime=mkt.get("advice", "震荡"),
                    data_source=mkt.get("source", ""),
                    data_time=mkt.get("data_time", ""),
                    max_n=5,
                    strict_llm=True,
                )
                cmp_map = {c["code"]: c for c in cmp_list}
                for p in final:
                    p["ai_compare"] = cmp_map.get(p["code"])

            hist_df = self.advisor.db.query_df(
                "SELECT trade_date, rank, code, name, score, strategy_ver, ret_1d, ret_3d, ret_5d, track_status "
                "FROM signal_history ORDER BY trade_date DESC, rank LIMIT 60"
            )
            return mkt, final, len(formal_list), backups, hist_df

        def done(res):
            mkt, final, total_q, backups, hist_df = res
            self._picks = final
            self._backups = backups
            self.c_mkt.set_data(mkt["advice"], f"风险等级：{mkt['risk_level']}")
            self.c_cnt.set_data(f"正式 {len(final)}/5 · 候补 {len(backups)}", f"正式达标(≥80) {total_q} 只 · 不足不凑数")
            self.c_time.set_data(str(mkt.get("data_time") or "--"), f"来源：{mkt.get('source','--')}")
            st_lbl = mkt.get("status_label", "延迟")
            self.c_qual.set_data(st_lbl, "实时才确认买点" if st_lbl != "实时" else "行情实时有效",
                                 COLOR_UP if st_lbl == "实时" else "#d29922")

            self._render_cards(final, mkt)
            bdf = pd.DataFrame([{
                "rank": b["rank"], "code": b["code"], "name": b["name"], "score": b["score"],
                "grade": b["grade"], "price": b["price"],
                "entry_zone": f"{b['entry_low']}~{b['entry_high']}",
                "stop_loss": b["stop_loss"], "tp1": b["tp1"], "state": f"{b['state_code']}:{b['state_label']}",
            } for b in backups])
            fill_table(
                self.tbl_backup, bdf,
                [("rank", "候补#"), ("code", "代码"), ("name", "名称"), ("score", "评分"), ("grade", "等级"),
                 ("price", "现价(元)"), ("entry_zone", "参考区间"), ("stop_loss", "止损"), ("tp1", "止盈1"), ("state", "状态")],
            )
            fill_table(
                self.tbl_hist_perf, hist_df,
                [("trade_date", "推荐日"), ("rank", "排名"), ("code", "代码"), ("name", "名称"),
                 ("score", "评分"), ("strategy_ver", "评分版本"), ("ret_1d", "1日%"), ("ret_3d", "3日%"),
                 ("ret_5d", "5日%"), ("track_status", "状态")],
                color_cols={"ret_1d", "ret_3d", "ret_5d"},
            )
            if final:
                self._select_pick(0)
            else:
                self.txt_breakdown.setPlainText("当前无评分 ≥ 80 且完整达标的股票，今日保持空仓观察，严禁降标凑数。")
                self.txt_risk.setPlainText(f"市场环境：{mkt['advice']}（{mkt['reason']}）\n可点击右上角「查看全部候选股票 →」查看全市场初选列表。")

        self.run_bg(task, done, status_msg="正在计算 100 分 7 维度精选推荐...")

    def _render_cards(self, picks: list[dict], mkt: dict) -> None:
        while self.cards_layout.count():
            it = self.cards_layout.takeAt(0)
            if it.widget():
                it.widget().deleteLater()

        if not picks:
            empty_card = QFrame()
            empty_card.setObjectName("Card")
            el = QVBoxLayout(empty_card)
            lbl = QLabel("今日空仓观察\n\n当前市场环境或候选评分未达到 80 分精选门槛，系统不凑数推荐，保护本金优先。")
            lbl.setAlignment(Qt.AlignmentFlag.AlignCenter)
            lbl.setStyleSheet("font-size:15px; color:#d29922; padding:30px;")
            el.addWidget(lbl)
            self.cards_layout.addWidget(empty_card)
            return

        for idx, p in enumerate(picks):
            card = QFrame()
            card.setObjectName("CardElevated")
            card.setMinimumWidth(275)
            card.setMaximumWidth(350)
            cl = QVBoxLayout(card)
            cl.setContentsMargins(12, 10, 12, 10)
            cl.setSpacing(6)

            # 顶部：股票名称、代码、等级
            top = QHBoxLayout()
            title = QLabel(f"#{p['rank']} {p['name']} ({p['code']})")
            title.setStyleSheet("font-size:14px; font-weight:bold; color:#f8fafc;")
            grade_lbl = QLabel(f"{p['grade']} · {p.get('sector','--')}")
            gcol = COLOR_UP if p["score"] >= 90 else ("#60a5fa" if p["score"] >= 85 else COLOR_WARN)
            grade_lbl.setStyleSheet(f"color:{gcol}; font-weight:bold; font-size:12px;")
            top.addWidget(title)
            top.addStretch()
            top.addWidget(grade_lbl)
            cl.addLayout(top)

            # 现价、涨跌幅、量化评分
            sc_row = QHBoxLayout()
            p_col = COLOR_UP if p["pct_chg"] > 0 else (COLOR_DOWN if p["pct_chg"] < 0 else COLOR_FLAT)
            lbl_p = QLabel(f"{p['price']:.2f} 元  ({p['pct_chg']:+.2f}%)")
            lbl_p.setStyleSheet(f"color:{p_col}; font-weight:bold; font-size:14px;")
            lbl_s = QLabel(f"量化 {p['score']:.1f} 分")
            lbl_s.setStyleSheet("font-size:14px; font-weight:bold; color:#60a5fa;")
            sc_row.addWidget(lbl_p)
            sc_row.addStretch()
            sc_row.addWidget(lbl_s)
            cl.addLayout(sc_row)

            bar = QProgressBar()
            bar.setRange(0, 100)
            bar.setValue(int(p["score"]))
            cl.addWidget(bar)

            st_col = COLOR_UP if p["state_code"] == "C" else (COLOR_DOWN if p["state_code"] == "F" else COLOR_WARN)
            st_lbl = QLabel(f"状态：{p['state_code']}:{p['state_label']} · {p['hold_days']} · {p['conclusion'][:20]}")
            st_lbl.setStyleSheet(f"color:{st_col}; font-size:12px; font-weight:bold;")
            st_lbl.setWordWrap(True)
            cl.addWidget(st_lbl)

            # 交易计划 + 必须保留的风险提示
            risk_short = str(p.get("risk_hint") or "注意控制仓位与止损")
            prices = QLabel(
                f"买入区间：{p['entry_low']} ~ {p['entry_high']} 元\n"
                f"止损：{p['stop_loss']} 元  |  止盈1：{p['tp1']}  |  止盈2：{p['tp2']}\n"
                f"风险提示：{risk_short[:56]}"
            )
            prices.setStyleSheet("font-size:12px; color:#cbd5e1; background-color:#0b0f19; padding:7px; border-radius:6px;")
            prices.setWordWrap(True)
            cl.addWidget(prices)

            why = QLabel("加分依据：" + ("、".join(p["bonus_reasons"][:3]) or "综合达标"))
            why.setObjectName("Muted")
            why.setWordWrap(True)
            why.setVisible(False)
            cl.addWidget(why)

            # 独立「大模型分析」区域（默认折叠，点击展开查看模型名/时间/耗时/缓存/一致性）
            ai_cmp = p.get("ai_compare") or {}
            ai_avail = bool(ai_cmp.get("ai_available", False))
            if ai_avail:
                ai_dec = ai_cmp.get("ai_decision", "--")
                ai_align = ai_cmp.get("alignment", "--")
                ai_col = COLOR_UP if ai_dec == "买入" else (COLOR_UP if ai_cmp.get("major_risk") else COLOR_WARN)
                warn_tag = " · ⚠️重大风险" if ai_cmp.get("major_risk") else ""
                ai_badge_txt = f"AI独立判断：{ai_dec} | {ai_align}{warn_tag}"
                d = ai_cmp.get("ai_detail") or {}
                cache_tag = "命中缓存" if ai_cmp.get("cached") else "实时调用"
                div_note = f"\n分歧原因：{d.get('bull_and_risks', '')}" if "分歧" in ai_align else ""
                caution_note = "\n⚠️ AI意见偏谨慎，请勿盲目追高。" if ai_dec in ("观望", "回避") else ""
                ai_body_txt = (
                    f"量化：{p['score']:.1f}分({p['conclusion'][:16]})\n"
                    f"AI判断：{ai_dec} | 一致性：{ai_align}{div_note}{caution_note}\n"
                    f"主要风险：{ai_cmp.get('major_risk_note', '')}\n"
                    f"模型：{ai_cmp.get('model_name')} | 时间：{ai_cmp.get('generated_at')}\n"
                    f"耗时：{ai_cmp.get('elapsed_ms', 0)}ms | 缓存：{cache_tag}"
                )
            else:
                ai_col = COLOR_FLAT
                ai_badge_txt = "AI独立判断：AI暂不可用（保留量化推荐）"
                ai_body_txt = ai_cmp.get("major_risk_note") or "Ollama 未启动或调用失败，已保留原量化推荐。"

            lbl_ai_hdr = QLabel(ai_badge_txt)
            lbl_ai_hdr.setStyleSheet(f"color:{ai_col}; font-size:12px; font-weight:bold; padding-top:2px;")
            lbl_ai_hdr.setWordWrap(True)
            cl.addWidget(lbl_ai_hdr)

            lbl_ai_body = QLabel(ai_body_txt)
            lbl_ai_body.setObjectName("Muted")
            lbl_ai_body.setWordWrap(True)
            lbl_ai_body.setStyleSheet("font-size:11px; color:#cbd5e1; background-color:#0b0f19; padding:7px; border-radius:6px;")
            lbl_ai_body.setVisible(False)
            cl.addWidget(lbl_ai_body)

            btn_row = QHBoxLayout()
            btn_row.setSpacing(6)
            btn_exp = QPushButton("详情")
            btn_exp.clicked.connect(lambda _=False, w=why, b=btn_exp: (
                w.setVisible(not w.isVisible()),
                b.setText("收起" if w.isVisible() else "详情"),
            ))
            btn_ai_exp = QPushButton("展开AI分析")
            btn_ai_exp.clicked.connect(lambda _=False, w=lbl_ai_body, b=btn_ai_exp: (
                w.setVisible(not w.isVisible()),
                b.setText("收起AI分析" if w.isVisible() else "展开AI分析"),
            ))
            btn_det = QPushButton("7维度拆解")
            btn_det.clicked.connect(lambda _=False, i=idx: self._select_pick(i))
            btn_row.addWidget(btn_exp)
            btn_row.addWidget(btn_ai_exp)
            btn_row.addWidget(btn_det)
            cl.addLayout(btn_row)
            self.cards_layout.addWidget(card)

        self.cards_layout.addStretch()

    def _on_select_backup(self, row: int, *_args) -> None:
        if hasattr(self, "_backups") and 0 <= row < len(self._backups):
            self._show_pick_dict(self._backups[row])

    def _select_pick(self, idx: int) -> None:
        if idx < len(self._picks):
            self._show_pick_dict(self._picks[idx])

    def _show_pick_dict(self, p: dict) -> None:
        dims_lines = [f"- {k}：{v[0]:g} / {v[1]} 分" for k, v in p["dims"].items()]
        miss_txt = "、".join(p["missing_items"]) if p["missing_items"] else "无缺失"
        self.txt_breakdown.setPlainText(
            f"【#{p['rank']} {p['code']} {p['name']} · 100分实验评分拆解 (版本 {p['score_version']})】\n"
            f"综合评分：{p['score']:.1f} / 100（等级：{p['grade']}） | 数据完整度：{p['completeness_pct']}%（缺失：{miss_txt}）\n"
            f"汇总：{p['explain_line']}\n\n"
            + "\n".join(dims_lines)
            + f"\n\n加分原因：{'；'.join(p['bonus_reasons']) or '无'}\n"
            + f"扣分原因：{'；'.join(p['deduct_reasons']) or '无'}\n"
            + "注：评分仅用于候选排序，不代表上涨概率。"
        )
        self.txt_risk.setPlainText(
            f"【{p['code']} {p['name']} 买卖条件与风险分析】\n"
            f"- 行情时间与状态：{p['data_time']}（{p['data_status']}）\n"
            f"- 当前操作结论：{p['conclusion']}\n"
            f"- 理想买入区间：{p['entry_low']} ~ {p['entry_high']} 元\n"
            f"- 突破买入条件：{p['breakout_cond']}\n"
            f"- 回踩买入条件：{p['pullback_cond']}\n"
            f"- 止盈/止损：第一止盈 {p['tp1']} 元 | 第二止盈 {p['tp2']} 元 | 止损 {p['stop_loss']} 元 | 周期 {p['hold_days']}\n"
            f"- 风险因素：{p['risk_hint']}\n"
            f"- 买入条件失效条件：{p['invalid_cond']}\n"
            f"- 下一步操作：{p['next_step']}"
        )


class AutopilotAdvisorPage(QWidget):
    def __init__(self, advisor: PositionAdvisor, run_bg):
        super().__init__()
        self.advisor = advisor
        self.run_bg = run_bg
        self._pending_parsed: list[dict] = []

        lay = QVBoxLayout(self)
        lay.setContentsMargins(16, 14, 16, 14)

        hdr = QHBoxLayout()
        t = QLabel("持仓分析 · 个人持仓管理与持仓顾问（7要素全解释）")
        t.setObjectName("PageTitle")
        hdr.addWidget(t)
        hdr.addStretch()
        btn_diag = QPushButton("刷新全部持仓诊断")
        btn_diag.setObjectName("PrimaryBtn")
        btn_diag.clicked.connect(self.refresh_holdings_diagnosis)
        hdr.addWidget(btn_diag)
        lay.addLayout(hdr)

        tabs = QTabWidget()
        tabs.addTab(self._build_holdings_tab(), "1. 个人持仓录入与自动驾驶")
        tabs.addTab(self._build_qa_tab(), "2. 我的持仓顾问（随时提问）")
        tabs.addTab(self._build_alerts_tab(), "3. 重要状态变化与提醒日志")
        lay.addWidget(tabs, 1)

        self.refresh_holdings_diagnosis()

    # ------------------------------------------------------------------ Tab 1: 持仓录入与诊断
    def _build_holdings_tab(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)

        # 手动录入栏（两行紧凑排版，适配窄窗口缩放）
        box = QFrame()
        box.setObjectName("Card")
        box_v = QVBoxLayout(box)
        box_v.setContentsMargins(10, 8, 10, 8)
        box_v.setSpacing(6)
        bl1 = QHBoxLayout()
        self.ed_code = QLineEdit()
        self.ed_code.setPlaceholderText("代码或名称如 光洋股份")
        self.ed_code.setMinimumWidth(120)
        self.sp_price = QDoubleSpinBox()
        self.sp_price.setRange(0.1, 9999.0)
        self.sp_price.setValue(21.48)
        self.sp_qty = QSpinBox()
        self.sp_qty.setRange(100, 1000000)
        self.sp_qty.setSingleStep(100)
        self.sp_qty.setValue(100)
        self.ed_date = QLineEdit(pd.Timestamp.now().strftime("%Y-%m-%d"))
        self.ed_date.setMaximumWidth(110)
        for lbl, wid in (("股票", self.ed_code), ("成本", self.sp_price), ("股数", self.sp_qty), ("买入日", self.ed_date)):
            bl1.addWidget(QLabel(lbl))
            bl1.addWidget(wid)
        bl1.addStretch()

        bl2 = QHBoxLayout()
        btn_add = QPushButton("手动录入持仓")
        btn_add.setObjectName("SuccessBtn")
        btn_add.clicked.connect(self._on_add_manual)
        btn_paste = QPushButton("粘贴文本识别")
        btn_paste.clicked.connect(self._on_paste_text)
        btn_img = QPushButton("上传持仓截图")
        btn_img.clicked.connect(self._on_upload_img)
        btn_act = QPushButton("记录后续操作(加/减/止盈/止损)")
        btn_act.clicked.connect(self._on_record_action)
        btn_del = QPushButton("标记选中已平仓")
        btn_del.setObjectName("DangerBtn")
        btn_del.clicked.connect(self._on_close_holding)
        for b in (btn_add, btn_paste, btn_img, btn_act, btn_del):
            bl2.addWidget(b)
        bl2.addStretch()
        box_v.addLayout(bl1)
        box_v.addLayout(bl2)
        lay.addWidget(box)

        split = QSplitter(Qt.Orientation.Vertical)
        self.tbl_holdings = QTableWidget()
        self.tbl_holdings.setSelectionBehavior(QTableWidget.SelectionBehavior.SelectRows)
        self.tbl_holdings.currentCellChanged.connect(self._on_select_holding)
        split.addWidget(self.tbl_holdings)

        self.txt_holding_detail = QPlainTextEdit()
        self.txt_holding_detail.setReadOnly(True)
        split.addWidget(self.txt_holding_detail)
        lay.addWidget(split, 1)
        return w

    def _on_add_manual(self) -> None:
        ok, msg, _ = self.advisor.add_holding(
            self.ed_code.text().strip(),
            self.sp_price.value(),
            self.sp_qty.value(),
            self.ed_date.text().strip(),
        )
        QMessageBox.information(self, "录入结果" if ok else "录入失败", msg)
        if ok:
            self.refresh_holdings_diagnosis()

    def _on_paste_text(self) -> None:
        from PySide6.QtWidgets import QInputDialog
        txt, ok = QInputDialog.getMultiLineText(
            self, "粘贴持仓文本",
            "请粘贴券商持仓行（每行包含 代码/名称 成本价 股数 [日期]）：\n示例：光洋股份 002708 21.48 1400 2026-12-10",
        )
        if not ok or not txt.strip():
            return
        items = self.advisor.parse_holding_text(txt)
        self._confirm_parsed_items(items, "文本中未识别到有效持仓（需包含股票名称/代码、成本价、股数）")

    def _on_upload_img(self) -> None:
        path, _ = QFileDialog.getOpenFileName(self, "选择持仓截图", "", "Images (*.png *.jpg *.jpeg *.webp)")
        if not path:
            return
        ok, items, msg = self.advisor.parse_holding_screenshot(path)
        if not ok:
            QMessageBox.information(self, "截图识别提示", msg)
            return
        self._confirm_parsed_items(items, msg)

    def _confirm_parsed_items(self, items: list[dict], empty_msg: str) -> None:
        if not items:
            QMessageBox.information(self, "识别结果", empty_msg)
            return
        preview = "\n".join(f"- {it['code']} {it['name']} | 成本 {it['buy_price']} | {it['qty']}股 | {it['buy_date']}" for it in items)
        if QMessageBox.question(self, "请确认识别结果", f"识别到以下 {len(items)} 条持仓，确认录入？\n\n{preview}") == QMessageBox.StandardButton.Yes:
            for it in items:
                self.advisor.add_holding(it["code"], it["buy_price"], it["qty"], it["buy_date"])
            self.refresh_holdings_diagnosis()

    def _on_record_action(self) -> None:
        from PySide6.QtWidgets import QInputDialog
        r = self.tbl_holdings.currentRow()
        if r < 0:
            QMessageBox.information(self, "提示", "请先在表格中选中一条持仓")
            return
        hid = int(self.tbl_holdings.item(r, 0).text())
        act_type, ok1 = QInputDialog.getItem(
            self, "选择操作类型", "操作类型：", ["reduce", "take_profit", "stop_loss", "sell", "add"], 0, False
        )
        if not ok1:
            return
        price, ok2 = QInputDialog.getDouble(self, "输入成交价格", "成交价格(元)：", 10.0, 0.01, 9999.0, 2)
        if not ok2:
            return
        qty, ok3 = QInputDialog.getInt(self, "输入成交股数", "成交股数(100整数倍)：", 100, 100, 1000000, 100)
        if not ok3:
            return
        ok, msg = self.advisor.record_holding_action(hid, act_type, price, qty, reason=f"用户记录:{act_type}")
        QMessageBox.information(self, "记录结果" if ok else "记录失败", msg)
        if ok:
            self.refresh_holdings_diagnosis()

    def _on_close_holding(self) -> None:
        r = self.tbl_holdings.currentRow()
        if r < 0:
            return
        hid = int(self.tbl_holdings.item(r, 0).text())
        self.advisor.close_holding(hid)
        self.refresh_holdings_diagnosis()

    def refresh_holdings_diagnosis(self) -> None:
        holdings = self.advisor.list_holdings("open")
        if not holdings:
            fill_table(self.tbl_holdings, pd.DataFrame(), [("id", "ID"), ("code", "代码"), ("name", "名称")])
            self.txt_holding_detail.setPlainText("当前暂无个人持仓记录，请在上方手动录入或粘贴持仓文本。")
            return

        def task():
            rows = []
            details = []
            for h in holdings:
                d = self.advisor.evaluate_holding(h)
                rows.append({
                    "id": h["id"], "code": d["code"], "name": d["name"],
                    "cost": h["cost_price"], "qty": h["qty"], "cur_price": d["cur_price"],
                    "pnl": d["pnl"], "pnl_pct": d["pnl_pct"], "hold_days": d["hold_days"],
                    "conclusion": d["conclusion"], "sl": d["sl"], "tp1": d["tp1"], "tp2": d["tp2"],
                    "data_status": d["data_status"],
                })
                details.append(d)
            return pd.DataFrame(rows), details

        def done(res):
            df, details = res
            self._holding_details = details
            fill_table(
                self.tbl_holdings, df,
                [("id", "ID"), ("code", "代码"), ("name", "名称"), ("cost", "成本(元)"), ("qty", "股数"),
                 ("cur_price", "现价(元)"), ("pnl", "浮盈(万元)"), ("pnl_pct", "盈亏%"), ("hold_days", "天数"),
                 ("conclusion", "自动驾驶建议"), ("sl", "止损"), ("tp1", "止盈1"), ("tp2", "止盈2"), ("data_status", "行情")],
                color_cols={"pnl", "pnl_pct"}, wan_cols={"pnl"},
            )
            if details:
                self._show_detail(0)

        self.run_bg(task, done, status_msg="正在诊断个人持仓...")

    def _on_select_holding(self, row: int, *_args) -> None:
        if row >= 0:
            self._show_detail(row)

    def _show_detail(self, idx: int) -> None:
        if not hasattr(self, "_holding_details") or idx >= len(self._holding_details):
            return
        d = self._holding_details[idx]
        txt = (
            f"【{d['code']} {d['name']} 自动驾驶操作报告】\n"
            f"行情来源：{d['data_source']}（{d['data_status']}） | 行情时间：{d['data_time']}\n"
            f"- 操作结论：{d['conclusion']}\n"
            f"- 操作价格：{d['op_price']}（第一止盈 {d['tp1']} | 第二止盈 {d['tp2']} | 移动保护 {d['trailing']} | 止损 {d['sl']} | 失效 {d['invalid_price']}）\n"
            f"- 判断理由：{d['reason']}\n"
            f"- 触发条件：{d['trigger_cond']}\n"
            f"- 反向条件：{d['reverse_cond']}\n"
            f"- 风险提示：{d['risk_hint']}\n"
            f"- 下一步：{d['next_step']}\n"
        )
        self.txt_holding_detail.setPlainText(txt)

    # ------------------------------------------------------------------ Tab 2: 随时提问
    def _build_qa_tab(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)

        top = QHBoxLayout()
        self.ed_question = QLineEdit()
        self.ed_question.setPlaceholderText("例如：我买入了光洋股份，成本21.48元，1400股，接下来怎么办？")
        btn_ask = QPushButton("询问顾问")
        btn_ask.setObjectName("PrimaryBtn")
        btn_ask.clicked.connect(self._on_ask)
        top.addWidget(self.ed_question, 1)
        top.addWidget(btn_ask)
        lay.addLayout(top)

        quick = QHBoxLayout()
        for qtxt in (
            "现在涨了3%，要不要卖？",
            "如果跌到支撑位怎么办？",
            "现在应该加仓吗？",
            "明天应该继续持有还是卖出？",
            "帮我分析未来1~5天的操作计划",
        ):
            b = QPushButton(qtxt)
            b.clicked.connect(lambda _=False, s=qtxt: self._quick_ask(s))
            quick.addWidget(b)
        lay.addLayout(quick)

        self.txt_qa = QPlainTextEdit()
        self.txt_qa.setReadOnly(True)
        lay.addWidget(self.txt_qa, 1)
        return w

    def _quick_ask(self, s: str) -> None:
        cur = self.ed_question.text().strip()
        if cur and s not in cur:
            self.ed_question.setText(f"{cur} {s}")
        else:
            self.ed_question.setText(s)
        self._on_ask()

    def _on_ask(self) -> None:
        q = self.ed_question.text().strip()
        if not q:
            return
        self.run_bg(lambda: self.advisor.ask_advisor(q),
                    lambda res: self.txt_qa.setPlainText(res["text"]),
                    status_msg="正在结合真实行情与持仓为您分析...")

    # ------------------------------------------------------------------ Tab 3: 状态提醒日志
    def _build_alerts_tab(self) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)
        hdr = QHBoxLayout()
        hdr.addWidget(QLabel("重要状态变更提醒（含触发与反向解释）"))
        hdr.addStretch()
        btn = QPushButton("刷新提醒")
        btn.clicked.connect(self._reload_alerts)
        hdr.addWidget(btn)
        lay.addLayout(hdr)
        self.tbl_alerts = QTableWidget()
        lay.addWidget(self.tbl_alerts, 1)
        self._reload_alerts()
        return w

    def _reload_alerts(self) -> None:
        df = self.advisor.db.query_df("SELECT * FROM autopilot_alerts ORDER BY id DESC LIMIT 100")
        fill_table(
            self.tbl_alerts, df,
            [("ts", "时间"), ("code", "代码"), ("name", "名称"), ("category", "类别"),
             ("state_to", "状态"), ("conclusion", "操作结论"), ("reason", "原因"),
             ("next_step", "下一步"), ("data_source", "数据源"), ("data_status", "行情")],
        )
