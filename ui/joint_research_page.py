"""咪咪 AI 选股系统 2.0 Windows 端：安心买入与六策略中心 + 三大模型联合投研 + 模型管理页面。"""
from __future__ import annotations

import json
from typing import Any, Callable

import pandas as pd

from PySide6.QtCore import Qt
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
    QMessageBox,
    QPlainTextEdit,
    QPushButton,
    QSpinBox,
    QTableWidget,
    QVBoxLayout,
    QWidget,
)

from ai.joint_research import DEFAULT_PROVIDER_CONFIGS, JointResearchOrchestrator, MultiModelManager
from database.db import Database
from strategies.quant_v2_pipeline import SixStrategyEngine
from ui.widgets import fill_table


class ThreeModelSettingsPage(QWidget):
    """三大模型（OpenAI GPT / Google Gemini / DeepSeek Pro）独立配置与开关管理页。"""

    def __init__(self, manager: MultiModelManager, run_bg: Callable, parent: QWidget | None = None):
        super().__init__(parent)
        self.manager = manager
        self.run_bg = run_bg
        self._widgets: dict[str, dict[str, Any]] = {}
        self._build_ui()
        self.refresh_state()

    def _build_ui(self) -> None:
        lay = QVBoxLayout(self)
        lay.setSpacing(12)

        top = QFrame()
        top.setObjectName("Card")
        tl = QVBoxLayout(top)
        title = QLabel("三大模型联合投研配置（GPT / Gemini / DeepSeek Pro）")
        title.setObjectName("SectionTitle")
        tl.addWidget(title)
        note = QLabel(
            "说明：三个模型独立配置与开关。当前默认仅启用 DeepSeek（默认 deepseek-v4-pro，绝不自动降级为 Flash）；"
            "GPT 与 Gemini 默认关闭并保留完整接口，未来填入 API Key 并打开开关即可自动参与联合投研。"
        )
        note.setWordWrap(True)
        note.setObjectName("Muted")
        tl.addWidget(note)

        budget_row = QHBoxLayout()
        self.sp_call_limit = QSpinBox()
        self.sp_call_limit.setRange(1, 500)
        self.sp_budget_usd = QDoubleSpinBox()
        self.sp_budget_usd.setRange(0.1, 100.0)
        self.sp_budget_usd.setSingleStep(0.5)
        self.chk_degrade = QCheckBox("单模型失败时允许降级为剩余可用模型（明确标注实际模式）")
        self.cmb_two_judge = QComboBox()
        self.cmb_two_judge.addItems(["openai", "gemini", "deepseek"])
        budget_row.addWidget(QLabel("每日调用上限:"))
        budget_row.addWidget(self.sp_call_limit)
        budget_row.addWidget(QLabel("每日费用上限($):"))
        budget_row.addWidget(self.sp_budget_usd)
        budget_row.addWidget(QLabel("双模型主裁决:"))
        budget_row.addWidget(self.cmb_two_judge)
        tl.addLayout(budget_row)
        tl.addWidget(self.chk_degrade)

        self.lbl_usage_summary = QLabel("今日汇总：--")
        self.lbl_usage_summary.setStyleSheet("color:#60a5fa; font-size:12px;")
        tl.addWidget(self.lbl_usage_summary)
        lay.addWidget(top)

        for p in ("deepseek", "openai", "gemini"):
            meta = DEFAULT_PROVIDER_CONFIGS[p]
            card = QFrame()
            card.setObjectName("Card")
            cl = QVBoxLayout(card)

            hdr = QHBoxLayout()
            lbl = QLabel(f"{meta['name']}（{meta['role']}）")
            lbl.setObjectName("SectionTitle")
            chk = QCheckBox("启用该模型")
            hdr.addWidget(lbl)
            hdr.addStretch()
            hdr.addWidget(chk)
            cl.addLayout(hdr)

            form = QFormLayout()
            ed_key = QLineEdit()
            ed_key.setEchoMode(QLineEdit.Password)
            ed_key.setPlaceholderText("输入 API Key（保存于 Windows 安全凭据，不写入数据库）")
            ed_url = QLineEdit()
            ed_model = QLineEdit()
            lbl_key_status = QLabel("Key状态：未配置")
            lbl_metrics = QLabel("最近调用：-- | Token：0 | 费用：$0.0000")
            lbl_metrics.setObjectName("Muted")
            lbl_err = QLabel("")
            lbl_err.setStyleSheet("color:#f59e0b; font-size:12px;")

            form.addRow("API Key:", ed_key)
            form.addRow("Base URL:", ed_url)
            form.addRow("模型 ID:", ed_model)
            cl.addLayout(form)
            cl.addWidget(lbl_key_status)
            cl.addWidget(lbl_metrics)
            cl.addWidget(lbl_err)

            btns = QHBoxLayout()
            btn_save = QPushButton("保存配置")
            btn_save.setObjectName("PrimaryBtn")
            btn_test = QPushButton("测试连接")
            btn_del = QPushButton("删除 Key")
            btn_save.clicked.connect(lambda _, prov=p: self._save_provider(prov))
            btn_test.clicked.connect(lambda _, prov=p: self._test_provider(prov))
            btn_del.clicked.connect(lambda _, prov=p: self._delete_key(prov))
            btns.addWidget(btn_save)
            btns.addWidget(btn_test)
            btns.addWidget(btn_del)
            btns.addStretch()
            cl.addLayout(btns)

            lay.addWidget(card)
            self._widgets[p] = {
                "chk": chk,
                "key": ed_key,
                "url": ed_url,
                "model": ed_model,
                "key_status": lbl_key_status,
                "metrics": lbl_metrics,
                "err": lbl_err,
            }

        lay.addStretch()

    def refresh_state(self) -> None:
        cfg = self.manager.load_config()
        self.sp_call_limit.setValue(int(cfg.get("daily_call_limit", 40)))
        self.sp_budget_usd.setValue(float(cfg.get("daily_budget_usd", 2.0)))
        self.chk_degrade.setChecked(bool(cfg.get("allow_degrade_on_failure", True)))
        idx = self.cmb_two_judge.findText(str(cfg.get("two_model_judge", "openai")))
        if idx >= 0:
            self.cmb_two_judge.setCurrentIndex(idx)

        usage = self.manager.today_usage_summary()
        self.lbl_usage_summary.setText(
            f"今日 AI 汇总：总调用 {usage['total_calls']} 次 · 总 Token {usage['total_tokens']} · 累计费用 ${usage['total_cost_usd']:.5f}"
        )
        by_p = {r["provider"]: r for r in usage.get("by_provider", [])}

        for p, w in self._widgets.items():
            pcfg = cfg["providers"].get(p, {})
            w["chk"].setChecked(bool(pcfg.get("enabled", p == "deepseek")))
            w["url"].setText(str(pcfg.get("base_url", DEFAULT_PROVIDER_CONFIGS[p]["base_url"])))
            w["model"].setText(str(pcfg.get("model_id", DEFAULT_PROVIDER_CONFIGS[p]["model_id"])))
            masked = self.manager.keystore.masked_key(p)
            w["key_status"].setText(f"Key状态：{masked}")
            m = by_p.get(p, {})
            w["metrics"].setText(
                f"今日调用 {m.get('calls', 0)} 次 · 失败 {m.get('failures', 0)} · "
                f"Token {m.get('total_tokens', 0)} · 费用 ${float(m.get('cost_usd', 0)):.5f} · "
                f"耗时 {float(m.get('avg_latency_ms', 0)):.0f}ms"
            )
            w["err"].setText(f"最近错误：{m['last_error']}" if m.get("last_error") else "")

    def _save_provider(self, provider: str) -> None:
        w = self._widgets[provider]
        cfg = self.manager.load_config()
        cfg["daily_call_limit"] = self.sp_call_limit.value()
        cfg["daily_budget_usd"] = self.sp_budget_usd.value()
        cfg["allow_degrade_on_failure"] = self.chk_degrade.isChecked()
        cfg["two_model_judge"] = self.cmb_two_judge.currentText()
        cfg["providers"][provider]["enabled"] = w["chk"].isChecked()
        cfg["providers"][provider]["base_url"] = w["url"].text().strip() or DEFAULT_PROVIDER_CONFIGS[provider]["base_url"]
        cfg["providers"][provider]["model_id"] = w["model"].text().strip() or DEFAULT_PROVIDER_CONFIGS[provider]["model_id"]
        self.manager.save_config(cfg)

        raw_key = w["key"].text().strip()
        if raw_key:
            self.manager.keystore.save_key(provider, raw_key)
            w["key"].clear()
        self.refresh_state()
        QMessageBox.information(self, "已保存", f"{DEFAULT_PROVIDER_CONFIGS[provider]['name']} 配置已保存")

    def _test_provider(self, provider: str) -> None:
        self._save_provider(provider)
        w = self._widgets[provider]
        w["err"].setText("正在连接测试...")

        def _done(res):
            self.refresh_state()
            if res.ok:
                QMessageBox.information(self, "连接成功", f"{provider} ({res.model_id}) 连接成功！耗时 {res.latency_ms}ms")
            else:
                QMessageBox.warning(self, "连接失败", f"{provider} 连接失败：{res.error}")

        self.run_bg(lambda: self.manager.test_connection(provider), _done)

    def _delete_key(self, provider: str) -> None:
        self.manager.keystore.delete_key(provider)
        self.refresh_state()


class SafeBuyAndStrategyPage(QWidget):
    """安心买入研究（7项检查 + S/A/B/C评级）与六大核心策略统计页。"""

    def __init__(self, db: Database, parent: QWidget | None = None):
        super().__init__(parent)
        self.db = db
        self._build_ui()
        self.refresh_data()

    def _build_ui(self) -> None:
        lay = QVBoxLayout(self)
        lay.setSpacing(10)

        hdr = QHBoxLayout()
        lbl = QLabel("六大核心选股策略表现 & 安心买入研究（7项检查 · S/A/B/C 评级）")
        lbl.setObjectName("SectionTitle")
        btn_ref = QPushButton("刷新数据")
        btn_ref.setObjectName("PrimaryBtn")
        btn_ref.clicked.connect(self.refresh_data)
        hdr.addWidget(lbl)
        hdr.addStretch()
        hdr.addWidget(btn_ref)
        lay.addLayout(hdr)

        self.tbl_strat = QTableWidget()
        self.tbl_strat.setMinimumHeight(210)
        lay.addWidget(QLabel("六大核心策略历史统计（独立记录，严禁仅凭名称判断有效）："))
        lay.addWidget(self.tbl_strat)

        self.tbl_safe = QTableWidget()
        self.tbl_safe.setMinimumHeight(240)
        lay.addWidget(QLabel("安心买入研究记录（交易条件质量评级，非上涨概率）："))
        lay.addWidget(self.tbl_safe)

    def refresh_data(self) -> None:
        stats = SixStrategyEngine.strategy_performance_stats(self.db)
        df_s = pd.DataFrame(stats)
        fill_table(
            self.tbl_strat,
            df_s,
            [
                ("strategy", "策略"), ("total_signals", "总信号"), ("settled", "已结算"),
                ("avg_ret_1d", "1日均收益%"), ("avg_ret_3d", "3日均收益%"), ("avg_ret_5d", "5日均收益%"),
                ("avg_mfe", "MFE%"), ("avg_mae", "MAE%"), ("win_rate_pct", "胜率%"), ("profit_factor", "盈亏比"),
            ],
        )
        rows = [dict(r) for r in self.db.query("SELECT * FROM safe_buy_research ORDER BY id DESC LIMIT 40")]
        for r in rows:
            r["zone"] = f"{float(r.get('entry_low', 0)):.2f}~{float(r.get('entry_high', 0)):.2f}"
            r["can_buy_txt"] = "是" if r.get("can_buy") else "否"
            r["chk_txt"] = f"{r.get('checks_passed', 0)}/7"
        fill_table(
            self.tbl_safe,
            pd.DataFrame(rows),
            [
                ("trade_date", "日期"), ("code", "代码"), ("name", "名称"),
                ("rating", "评级"), ("buy_mode", "买入模式"), ("chk_txt", "通过项"),
                ("can_buy_txt", "可买"), ("zone", "买区间"), ("stop_loss", "止损"),
                ("take_profit_1", "止盈1"), ("pause_reason", "暂停原因"),
            ],
        )


class JointResearchCenterPage(QWidget):
    """三大模型联合投研与 28 项完整研究报告展示页。"""

    def __init__(self, db: Database, repo, manager: MultiModelManager, orchestrator: JointResearchOrchestrator, run_bg: Callable, parent: QWidget | None = None):
        super().__init__(parent)
        self.db = db
        self.repo = repo
        self.manager = manager
        self.orchestrator = orchestrator
        self.run_bg = run_bg
        self._build_ui()
        self.refresh_history()

    def _build_ui(self) -> None:
        lay = QVBoxLayout(self)
        lay.setSpacing(10)

        top = QFrame()
        top.setObjectName("Card")
        tl = QVBoxLayout(top)
        row = QHBoxLayout()
        self.ed_code = QLineEdit()
        self.ed_code.setPlaceholderText("输入6位股票代码（如 600519）发起联合投研")
        self.btn_run = QPushButton("发起联合投研")
        self.btn_run.setObjectName("PrimaryBtn")
        self.btn_run.clicked.connect(self._on_run_research)
        row.addWidget(QLabel("三大模型联合投研："))
        row.addWidget(self.ed_code, 1)
        row.addWidget(self.btn_run)
        tl.addLayout(row)

        self.lbl_mode = QLabel("当前启用模型：检测中...")
        self.lbl_mode.setStyleSheet("color:#60a5fa; font-size:12px;")
        tl.addWidget(self.lbl_mode)
        lay.addWidget(top)

        self.txt_report = QPlainTextEdit()
        self.txt_report.setReadOnly(True)
        self.txt_report.setMinimumHeight(260)
        lay.addWidget(self.txt_report)

        self.tbl_hist = QTableWidget()
        self.tbl_hist.setMinimumHeight(180)
        lay.addWidget(QLabel("历史联合投研记录（保留全部成功与失败研究）："))
        lay.addWidget(self.tbl_hist)

    def refresh_history(self) -> None:
        enabled = self.manager.enabled_providers()
        self.lbl_mode.setText(
            f"当前启用模型（{len(enabled)}个）：{', '.join(enabled) if enabled else '全部关闭（纯量化模式）'}"
        )
        rows = [dict(r) for r in self.db.query("SELECT * FROM joint_research_reports ORDER BY id DESC LIMIT 25")]
        for r in rows:
            r["cost_usd_r"] = round(float(r.get("total_cost_usd") or 0), 5)
        fill_table(
            self.tbl_hist,
            pd.DataFrame(rows),
            [
                ("trade_date", "日期"), ("code", "代码"), ("name", "名称"),
                ("research_mode", "研究模式"), ("judge_model", "裁决模型"),
                ("verdict", "最终裁决"), ("total_tokens", "Token"),
                ("cost_usd_r", "费用($)"), ("data_source", "来源"),
            ],
        )

    def _on_run_research(self) -> None:
        code = self.ed_code.text().strip()
        if len(code) != 6 or not code.isdigit():
            QMessageBox.warning(self, "输入提示", "请输入6位 A 股代码")
            return
        self.btn_run.setEnabled(False)
        self.txt_report.setPlainText("正在获取行情与执行联合投研，请稍候...")

        def _task():
            bars = self.repo.load_cached_bars(code, limit=60)
            price = float(bars.iloc[-1]["close"]) if not bars.empty else 0.0
            ctx = {
                "code": code,
                "name": code,
                "trade_date": bars.iloc[-1]["date"] if not bars.empty else "",
                "price": price,
                "pct_chg": float(bars.iloc[-1].get("pct_chg", 0)) if not bars.empty else 0.0,
                "data_source": "本地缓存日线" if not bars.empty else "缺失",
                "data_timestamp": str(bars.iloc[-1]["date"]) if not bars.empty else "",
                "quant_score": 0,
                "quant_conclusion": "主动联合投研",
                "announcements": "未获取（未接入独立公告源，不得编造）",
                "fund_flow": "未获取（不得编造主力资金流入）",
            }
            return self.orchestrator.research_stock(ctx, force_refresh=True)

        def _done(rep: dict[str, Any]):
            self.btn_run.setEnabled(True)
            self.txt_report.setPlainText(json.dumps(rep, ensure_ascii=False, indent=2))
            self.refresh_history()

        self.run_bg(_task, _done)
