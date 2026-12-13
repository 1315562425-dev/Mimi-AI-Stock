"""风险控制与费用/仓位计算（2% 单笔风险、100股整数倍、佣金/印花税/过户费/滑点）。"""
from __future__ import annotations

from config.settings import get_settings
from core.market_rules import floor_lot, round_price


class RiskManager:
    def __init__(self, cfg_account: dict | None = None, cfg_fees: dict | None = None):
        s = get_settings()
        self.acc = cfg_account or s.get("account")
        self.fees = cfg_fees or s.get("fees")

    def buy_exec_price(self, price: float) -> float:
        return round_price(price * (1.0 + float(self.fees.get("slippage", 0.001))))

    def sell_exec_price(self, price: float) -> float:
        return round_price(price * (1.0 - float(self.fees.get("slippage", 0.001))))

    def calc_buy_fee(self, amount: float) -> float:
        if amount <= 0:
            return 0.0
        comm = max(float(self.fees.get("commission_min", 5.0)), amount * float(self.fees.get("commission_rate", 0.00025)))
        trans = amount * float(self.fees.get("transfer_fee_rate", 0.00001))
        return round(comm + trans, 2)

    def calc_sell_costs(self, amount: float) -> tuple[float, float]:
        """返回 (fee_without_tax, stamp_tax)。"""
        if amount <= 0:
            return 0.0, 0.0
        comm = max(float(self.fees.get("commission_min", 5.0)), amount * float(self.fees.get("commission_rate", 0.00025)))
        trans = amount * float(self.fees.get("transfer_fee_rate", 0.00001))
        tax = amount * float(self.fees.get("stamp_tax_rate", 0.0005))
        return round(comm + trans, 2), round(tax, 2)

    def calc_position_size(self, total_equity: float, avail_cash: float, buy_price: float, stop_loss: float) -> int:
        """按单笔计划风险(2%)、单票最大仓位、可用资金计算买入股数（100股整数倍）。"""
        if total_equity <= 0 or avail_cash <= 0 or buy_price <= 0:
            return 0
        risk_budget = total_equity * float(self.acc.get("risk_per_trade", 0.02))
        per_share_risk = max(buy_price * 0.02, buy_price - stop_loss)
        by_risk = floor_lot(risk_budget / per_share_risk)

        max_pos_amt = total_equity * float(self.acc.get("max_position_pct", 0.45))
        # 预留至少 0.1% 手续费空间
        max_cash_amt = min(avail_cash * 0.995, max_pos_amt)
        by_cash = floor_lot(max_cash_amt / buy_price)

        qty = min(by_risk, by_cash)
        # 若按风险算恰好为 0 但资金允许买 1 手，且 1 手风险 <= 4%，允许 1 手试仓（适配 10000 元小账户）
        if qty == 0 and by_cash >= 100:
            one_lot_risk = 100 * per_share_risk
            if one_lot_risk <= total_equity * float(self.acc.get("risk_per_trade", 0.02)) * 2.0:
                qty = 100
        # 最终校验：含手续费不能超可用资金
        while qty >= 100:
            amt = qty * buy_price
            if amt + self.calc_buy_fee(amt) <= avail_cash:
                return qty
            qty -= 100
        return 0

    def can_open_position(
        self,
        code: str,
        current_positions: dict,
        pending_buy_codes: set[str],
        total_equity: float,
        day_pnl: float,
        drawdown_pct: float,
        consecutive_losses: int = 0,
        amount: float | None = None,
    ) -> tuple[bool, str]:
        if code in current_positions:
            return False, f"已持有 {code}，禁止重复买入"
        if code in pending_buy_codes:
            return False, f"{code} 已有待成交买单"
        max_pos = int(self.acc.get("max_positions", 3))
        if len(current_positions) >= max_pos:
            return False, f"持仓已达上限 ({max_pos} 只)"
        max_consec = int(self.acc.get("max_consecutive_losses", 3))
        if consecutive_losses >= max_consec:
            return False, f"触发连续亏损保护（已连亏 {consecutive_losses} 笔，暂停自动开新仓）"
        if amount is not None and amount < float(self.acc.get("min_liquidity_amount", 5e7)):
            return False, f"流动性不足（成交额 {amount/1e4:.0f} 万低于门槛）"
        loss_lim = float(self.acc.get("daily_loss_limit", 0.05)) * 100
        if total_equity > 0 and (-day_pnl / total_equity * 100) >= loss_lim:
            return False, f"触发当日最大亏损限制 ({loss_lim:.1f}%)"
        dd_stop = float(self.acc.get("max_drawdown_stop", 0.20)) * 100
        if drawdown_pct >= dd_stop:
            return False, f"触发账户最大回撤暂停线 ({dd_stop:.1f}%)"
        return True, ""
