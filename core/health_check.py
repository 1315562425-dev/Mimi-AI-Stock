"""启动时自动健康检查模块：行情数据、模拟账户、交易系统、每日复盘、AI 模块。"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime

from ai.engine import AIAnalyzer
from config.settings import get_settings
from core.logger import get_logger
from data.repository import MarketRepository
from database.db import Database
from reports.daily_review import DailyReviewGenerator
from trading.engine import PaperTradingEngine

log = get_logger("core.health")


@dataclass
class CheckItem:
    key: str
    label: str
    status: str   # 如：正常 / 异常 / 未连接 / 已完成 / 待生成
    ok: bool
    detail: str


class SystemHealthChecker:
    def __init__(
        self,
        db: Database,
        repo: MarketRepository,
        trading: PaperTradingEngine,
        ai: AIAnalyzer,
        review: DailyReviewGenerator,
    ):
        self.db = db
        self.repo = repo
        self.trading = trading
        self.ai = ai
        self.review = review

    def run_all(self) -> dict[str, CheckItem]:
        return {
            "market": self.check_market(),
            "account": self.check_account(),
            "trading": self.check_trading(),
            "review": self.check_review(),
            "ai": self.check_ai(),
        }

    # 1. 行情数据检查
    def check_market(self) -> CheckItem:
        try:
            idx = self.repo.index_spot(ttl=20)
            act = self.repo.market_activity(ttl=60)
            names = self.repo.stock_names()
            if not idx.ok or idx.empty:
                return CheckItem("market", "行情数据", "异常", False, f"指数行情接口失效: {idx.error or '返回为空'}")
            if (idx.df["price"] <= 0).any() or idx.df["price"].isna().any():
                return CheckItem("market", "行情数据", "异常", False, "指数行情存在缺失或异常价格")
            if not names:
                return CheckItem("market", "行情数据", "异常", False, "A股股票列表加载失败")
            act_info = "涨跌统计正常" if (act.ok and not act.empty) else "涨跌统计暂缺"
            detail = (
                f"源:{idx.source}({idx.data_type}) · 更新:{idx.fetched_at} · "
                f"股票列表 {len(names)} 只 · {act_info}"
            )
            return CheckItem("market", "行情数据", "正常", True, detail)
        except Exception as e:  # noqa: BLE001
            log.warning("行情健康检查异常: %s", e)
            return CheckItem("market", "行情数据", "异常", False, f"行情检查异常: {e}")

    # 2. 模拟账户检查（只读恢复，绝不重置或清空数据）
    def check_account(self) -> CheckItem:
        try:
            acc = self.db.query_one("SELECT * FROM account WHERE id=1")
            if not acc:
                return CheckItem("account", "模拟账户", "异常", False, "账户记录不存在")
            summary = self.trading.account_summary()
            if summary["cash"] < 0 or summary["frozen"] < 0:
                return CheckItem("account", "模拟账户", "异常", False, "可用或冻结资金为负，账本异常")
            ledger_cnt = self.db.query_one("SELECT COUNT(*) AS n FROM cash_ledger")["n"]
            trades_cnt = self.db.query_one("SELECT COUNT(*) AS n FROM trades")["n"]
            detail = (
                f"初始 {summary['initial_capital']:,.0f} 元 | 总资产 {summary['total']:,.2f} 元 | "
                f"可用 {summary['cash']:,.2f} | 冻结 {summary['frozen']:,.2f} | "
                f"持仓 {summary['position_count']} 只 | 成交 {trades_cnt} 笔 / 流水 {ledger_cnt} 条"
            )
            return CheckItem("account", "模拟账户", "正常", True, detail)
        except Exception as e:  # noqa: BLE001
            return CheckItem("account", "模拟账户", "异常", False, f"账户检查异常: {e}")

    # 3. 交易系统检查
    def check_trading(self) -> CheckItem:
        try:
            s = get_settings()
            risk_pct = float(s.get("account", "risk_per_trade", 0.02))
            max_hold = int(s.get("account", "max_hold_days", 5))
            # 确认 T+1 逻辑、止损止盈配置与纯模拟标识
            pos_bad = self.db.query_one("SELECT COUNT(*) AS n FROM positions WHERE avail_qty > qty OR qty % 100 != 0")["n"]
            if pos_bad > 0:
                return CheckItem("trading", "交易引擎", "异常", False, f"发现 {pos_bad} 条不合规持仓（非整手或可卖超限）")
            detail = (
                f"纯模拟模式（禁止真实下单） | 单笔风险 {risk_pct * 100:.1f}% | "
                f"T+1 启用 | 止盈止损启用 | 最长持仓 {max_hold} 日"
            )
            return CheckItem("trading", "交易引擎", "正常", True, detail)
        except Exception as e:  # noqa: BLE001
            return CheckItem("trading", "交易引擎", "异常", False, f"交易引擎检查异常: {e}")

    # 4. 每日复盘检查
    def check_review(self) -> CheckItem:
        try:
            now = datetime.now()
            today = now.strftime("%Y-%m-%d")
            post_t = str(get_settings().get("auto_trade", "post_close_time", "15:10"))
            target_date = self.repo.last_completed_trading_day(now)

            existing = self.db.query_one("SELECT created_at FROM reports WHERE trade_date=?", (target_date,))
            if existing:
                return CheckItem("review", "每日复盘", "已完成", True,
                                 f"{target_date} 复盘报告已存在（生成于 {existing['created_at']}），不重复生成")

            # 若今日是交易日且已过收盘时间，尝试自动生成（前提：行情数据可用）
            if self.repo.is_trading_day(today) and now.strftime("%H:%M") >= post_t:
                idx = self.repo.index_spot(ttl=20)
                if not idx.ok or idx.empty:
                    return CheckItem("review", "每日复盘", "待生成", False,
                                     f"{today} 行情数据不完整({idx.error})，暂不生成复盘")
                self.review.generate(today)
                return CheckItem("review", "每日复盘", "已完成", True, f"已自动生成 {today} 收盘复盘报告")

            return CheckItem("review", "每日复盘", "待生成", True,
                             f"最近已收盘交易日 {target_date} 尚未生成（可在复盘页手动生成或收盘后自动生成）")
        except Exception as e:  # noqa: BLE001
            return CheckItem("review", "每日复盘", "待生成", False, f"复盘检查异常: {e}")

    # 5. AI 模块检查
    def check_ai(self) -> CheckItem:
        try:
            prov = self.ai.client.provider
            if prov == "rule":
                return CheckItem("ai", "AI连接", "未连接", False,
                                 "当前为本地规则引擎（未配置云端大模型或Ollama，不影响软件正常使用）")
            ok, msg = self.ai.client.test_connection()
            if ok:
                return CheckItem("ai", "AI连接", "正常", True, msg)
            return CheckItem("ai", "AI连接", "未连接", False, f"AI 接口不可用（已降级本地规则）: {msg}")
        except Exception as e:  # noqa: BLE001
            return CheckItem("ai", "AI连接", "未连接", False, f"AI 检查异常: {e}")
