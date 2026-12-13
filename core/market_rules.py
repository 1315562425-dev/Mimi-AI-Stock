"""A 股交易规则：板块识别、涨跌停价、交易时段、整手。"""
from __future__ import annotations

import math
from datetime import datetime, time
from decimal import ROUND_HALF_UP, Decimal

LOT_SIZE = 100

MORNING = (time(9, 30), time(11, 30))
AFTERNOON = (time(13, 0), time(15, 0))


def board_of(code: str) -> str:
    """返回 main/chinext/star/bj。"""
    code = str(code).zfill(6)
    if code.startswith(("300", "301", "302")):
        return "chinext"
    if code.startswith(("688", "689")):
        return "star"
    if code.startswith(("8", "4", "92")):
        return "bj"
    return "main"


def market_prefix(code: str) -> str:
    code = str(code).zfill(6)
    if code.startswith(("6", "9")) and not code.startswith("92"):
        return "sh"
    if code.startswith(("8", "4", "92")):
        return "bj"
    return "sz"


def is_st(name: str | None) -> bool:
    return bool(name) and ("ST" in name.upper() or "退" in name)


def limit_pct(code: str, name: str | None = None) -> float:
    b = board_of(code)
    if b in ("chinext", "star"):
        return 0.20
    if b == "bj":
        return 0.30
    if is_st(name):
        return 0.05
    return 0.10


def round_price(p: float) -> float:
    return float(Decimal(str(p)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def limit_up_price(prev_close: float, code: str, name: str | None = None) -> float:
    return round_price(prev_close * (1 + limit_pct(code, name)))


def limit_down_price(prev_close: float, code: str, name: str | None = None) -> float:
    return round_price(prev_close * (1 - limit_pct(code, name)))


def is_limit_up(price: float, prev_close: float, code: str, name: str | None = None) -> bool:
    return prev_close > 0 and price >= limit_up_price(prev_close, code, name) - 1e-9


def is_limit_down(price: float, prev_close: float, code: str, name: str | None = None) -> bool:
    return prev_close > 0 and price <= limit_down_price(prev_close, code, name) + 1e-9


def floor_lot(shares: float) -> int:
    """向下取整到 100 股整数倍。"""
    if shares <= 0:
        return 0
    return int(math.floor(shares / LOT_SIZE)) * LOT_SIZE


def in_trading_session(now: datetime) -> bool:
    t = now.time()
    return (MORNING[0] <= t <= MORNING[1]) or (AFTERNOON[0] <= t <= AFTERNOON[1])


def session_phase(now: datetime | None = None) -> str:
    """pre / morning / lunch / afternoon / closed（不判断是否交易日）。"""
    now = now or datetime.now()
    t = now.time()
    if t < MORNING[0]:
        return "pre"
    if t <= MORNING[1]:
        return "morning"
    if t < AFTERNOON[0]:
        return "lunch"
    if t <= AFTERNOON[1]:
        return "afternoon"
    return "closed"


def market_status(now: datetime | None = None, is_trading_day: bool = True) -> tuple[str, str, bool, bool]:
    """综合交易日与时段，返回 (status_code, status_label, can_monitor_live, can_trade_live)。
    - 周末/法定节假日 -> 休市中
    - 交易日 09:15~09:25 -> 集合竞价（仅观察，不可连续交易）
    - 交易日 09:30~11:30, 13:00~15:00 -> 盘中监控中
    - 交易日 11:30~13:00 -> 午间休市
    - 交易日 15:00 后 -> 已收盘
    - 交易日盘前 -> 非交易时段
    """
    now = now or datetime.now()
    if now.weekday() >= 5:
        return "closed_weekend", "休市中（周末）", False, False
    if not is_trading_day:
        return "closed_holiday", "休市中（法定节假日）", False, False

    t = now.time()
    if t < time(9, 15):
        return "pre_open", "非交易时段（盘前）", False, False
    if time(9, 15) <= t <= time(9, 25):
        return "auction", "集合竞价", True, False
    if time(9, 25) < t < time(9, 30):
        return "pre_open", "非交易时段（待开盘）", False, False
    if (MORNING[0] <= t <= MORNING[1]) or (AFTERNOON[0] <= t <= AFTERNOON[1]):
        return "trading", "盘中监控中", True, True
    if MORNING[1] < t < AFTERNOON[0]:
        return "lunch", "午间休市", False, False
    return "after_close", "已收盘", False, False
