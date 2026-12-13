"""技术指标（纯 pandas 实现，全部只使用当日及以前数据，不含未来函数）。"""
from __future__ import annotations

import numpy as np
import pandas as pd


def sma(s: pd.Series, n: int) -> pd.Series:
    return s.rolling(n, min_periods=n).mean()


def ema(s: pd.Series, n: int) -> pd.Series:
    return s.ewm(span=n, adjust=False).mean()


def macd(close: pd.Series, fast: int = 12, slow: int = 26, signal: int = 9):
    dif = ema(close, fast) - ema(close, slow)
    dea = ema(dif, signal)
    hist = (dif - dea) * 2
    return dif, dea, hist


def rsi(close: pd.Series, n: int = 14) -> pd.Series:
    delta = close.diff()
    up = delta.clip(lower=0)
    down = -delta.clip(upper=0)
    au = up.ewm(alpha=1 / n, adjust=False, min_periods=n).mean()
    ad = down.ewm(alpha=1 / n, adjust=False, min_periods=n).mean()
    rs = au / ad.replace(0, np.nan)
    out = 100 - 100 / (1 + rs)
    return out.where(ad != 0, 100.0)


def atr(df: pd.DataFrame, n: int = 14) -> pd.Series:
    prev_close = df["close"].shift(1)
    tr = pd.concat([(df["high"] - df["low"]),
                    (df["high"] - prev_close).abs(),
                    (df["low"] - prev_close).abs()], axis=1).max(axis=1)
    return tr.ewm(alpha=1 / n, adjust=False, min_periods=n).mean()


def kdj(df: pd.DataFrame, n: int = 9):
    low_n = df["low"].rolling(n, min_periods=n).min()
    high_n = df["high"].rolling(n, min_periods=n).max()
    rsv = (df["close"] - low_n) / (high_n - low_n).replace(0, np.nan) * 100
    k = rsv.ewm(com=2, adjust=False).mean()
    d = k.ewm(com=2, adjust=False).mean()
    j = 3 * k - 2 * d
    return k, d, j


def boll(close: pd.Series, n: int = 20, k: float = 2.0):
    mid = sma(close, n)
    std = close.rolling(n, min_periods=n).std()
    return mid + k * std, mid, mid - k * std


def add_indicators(df: pd.DataFrame) -> pd.DataFrame:
    """输入: date, open, high, low, close, volume ...（按日期升序）。返回带指标的新表。"""
    d = df.copy().sort_values("date").reset_index(drop=True)
    c = d["close"]
    for n in (5, 10, 20, 60):
        d[f"ma{n}"] = sma(c, n)
    d["vol_ma5"] = sma(d["volume"], 5)
    d["vol_ratio5"] = d["volume"] / d["vol_ma5"].shift(1)       # 今日量 / 前5日均量
    d["dif"], d["dea"], d["macd"] = macd(c)
    d["rsi14"] = rsi(c, 14)
    d["atr14"] = atr(d, 14)
    d["k"], d["d"], d["j"] = kdj(d)
    d["boll_up"], d["boll_mid"], d["boll_low"] = boll(c)
    d["high20_prev"] = d["high"].rolling(20, min_periods=20).max().shift(1)  # 前20日最高（不含当日）
    d["ma20_slope"] = d["ma20"] / d["ma20"].shift(5) - 1
    d["ret5"] = c / c.shift(5) - 1
    d["ret20"] = c / c.shift(20) - 1
    rng = (d["high"] - d["low"]).replace(0, np.nan)
    d["close_pos"] = (c - d["low"]) / rng                         # 收盘在当日振幅中的位置
    d["pct"] = c.pct_change() * 100
    return d
