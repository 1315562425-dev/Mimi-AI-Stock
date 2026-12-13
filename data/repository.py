"""数据仓库：交易日历 + 行情缓存（SQLite）+ 数据源调度。

所有上层模块只通过这里取数，保证：
- 能复用本地缓存，减少请求；
- 数据来源、获取时间可追溯；
- 获取失败时返回空数据并给出错误，而不是编造。
"""
from __future__ import annotations

import threading
import time
from datetime import date, datetime, timedelta

import pandas as pd

from core.logger import get_logger
from data.provider import AkShareProvider, DataResult
from database.db import Database, now_str

log = get_logger("data.repo")


def _d(x) -> str:
    if isinstance(x, (datetime, date)):
        return x.strftime("%Y-%m-%d")
    s = str(x)
    return f"{s[:4]}-{s[4:6]}-{s[6:8]}" if len(s) == 8 and s.isdigit() else s[:10]


class MarketRepository:
    def __init__(self, db: Database, provider: AkShareProvider | None = None):
        self.db = db
        self.provider = provider or AkShareProvider(db=db)
        self._cal: list[str] = []
        self._cal_set: set[str] = set()
        self._cal_is_fallback = False
        self._lock = threading.RLock()
        self._mem: dict[str, tuple[float, DataResult]] = {}

    # ================================================================ 交易日历
    def ensure_calendar(self) -> None:
        with self._lock:
            if self._cal:
                return
            rows = [r["date"] for r in self.db.query("SELECT date FROM trade_calendar ORDER BY date")]
            this_year_end = f"{datetime.now().year}-12-25"
            if not rows or rows[-1] < this_year_end:
                res = self.provider.trade_calendar()
                if res.ok:
                    dates = sorted(set(res.df["date"].tolist()))
                    self.db.executemany("INSERT OR IGNORE INTO trade_calendar(date) VALUES(?)", [(d,) for d in dates])
                    rows = sorted(set(rows) | set(dates))
            if rows:
                self._cal = rows
                self._cal_is_fallback = False
            else:
                # 无法获取官方日历时退化为“工作日”近似，并明确标记
                log.warning("交易日历获取失败，使用工作日近似（不含法定节假日）")
                start = date.today() - timedelta(days=800)
                self._cal = [(start + timedelta(days=i)).strftime("%Y-%m-%d") for i in range(1200)
                             if (start + timedelta(days=i)).weekday() < 5]
                self._cal_is_fallback = True
            self._cal_set = set(self._cal)

    @property
    def calendar_is_fallback(self) -> bool:
        self.ensure_calendar()
        return self._cal_is_fallback

    def is_trading_day(self, d=None) -> bool:
        self.ensure_calendar()
        return _d(d or date.today()) in self._cal_set

    def prev_trading_day(self, d=None, n: int = 1) -> str:
        self.ensure_calendar()
        ds = _d(d or date.today())
        import bisect
        i = bisect.bisect_left(self._cal, ds) - n
        return self._cal[max(i, 0)]

    def next_trading_day(self, d=None) -> str:
        self.ensure_calendar()
        ds = _d(d or date.today())
        import bisect
        i = bisect.bisect_right(self._cal, ds)
        return self._cal[min(i, len(self._cal) - 1)]

    def last_completed_trading_day(self, now: datetime | None = None) -> str:
        """最近一个已收盘的交易日。"""
        now = now or datetime.now()
        today = now.strftime("%Y-%m-%d")
        if self.is_trading_day(today) and now.time() >= datetime.strptime("15:00", "%H:%M").time():
            return today
        return self.prev_trading_day(today)

    def trading_days_between(self, start: str, end: str) -> int:
        """(start, end] 区间内的交易日数量。"""
        self.ensure_calendar()
        return sum(1 for d in self._cal if _d(start) < d <= _d(end))

    # ================================================================ 内存缓存
    def _cached(self, key: str, ttl: float, fn) -> DataResult:
        with self._lock:
            hit = self._mem.get(key)
            if hit and time.time() - hit[0] < ttl:
                return hit[1]
        res = fn()
        if res.ok:
            with self._lock:
                self._mem[key] = (time.time(), res)
        return res

    def clear_cache(self) -> None:
        with self._lock:
            self._mem.clear()

    # ================================================================ 快照类
    def spot(self, ttl: float = 20) -> DataResult:
        td = self.is_trading_day()
        return self._cached("spot", ttl, lambda: self.provider.spot(is_trading_day=td))

    def index_spot(self, ttl: float = 20) -> DataResult:
        td = self.is_trading_day()
        return self._cached("index_spot", ttl, lambda: self.provider.index_spot(is_trading_day=td))

    def sector_list(self, kind: str = "industry", ttl: float = 120) -> DataResult:
        td = self.is_trading_day()
        return self._cached(f"sector_{kind}", ttl, lambda: self.provider.sector_list(kind, is_trading_day=td))

    def sector_fund_flow(self, kind: str = "industry", ttl: float = 120) -> DataResult:
        td = self.is_trading_day()
        return self._cached(f"flow_{kind}", ttl, lambda: self.provider.sector_fund_flow(kind, is_trading_day=td))

    def sector_constituents(self, name: str, kind: str = "industry") -> DataResult:
        return self._cached(f"cons_{kind}_{name}", 3600, lambda: self.provider.sector_constituents(name, kind))

    def lhb(self, trade_date: str) -> DataResult:
        return self._cached(f"lhb_{trade_date}", 1800, lambda: self.provider.lhb(trade_date.replace("-", "")))

    def lhb_stock_seats(self, code: str, trade_date: str, flag: str = "买入") -> DataResult:
        return self._cached(
            f"lhb_seats_{code}_{trade_date}_{flag}", 3600,
            lambda: self.provider.lhb_stock_seats(code, trade_date.replace("-", ""), flag=flag),
        )

    def zt_pool(self, trade_date: str) -> DataResult:
        return self._cached(f"zt_{trade_date}", 600, lambda: self.provider.zt_pool(trade_date.replace("-", "")))

    def index_constituents(self, index_code: str) -> DataResult:
        return self._cached(f"idxcons_{index_code}", 86400, lambda: self.provider.index_constituents(index_code))

    def market_activity(self, ttl: float = 60) -> DataResult:
        return self._cached("activity", ttl, self.provider.market_activity)

    def get_intraday_hist(self, code: str, period: str = "5", ttl: float = 60) -> DataResult:
        td = self.is_trading_day()
        return self._cached(f"min_{period}_{code}", ttl, lambda: self.provider.intraday_hist(code, period=period, is_trading_day=td))

    def get_stock_fund_flow(self, code: str, ttl: float = 300) -> DataResult:
        return self._cached(f"sflow_{code}", ttl, lambda: self.provider.individual_fund_flow(code))

    def telemetry_summary(self) -> dict:
        if hasattr(self.provider, "get_telemetry"):
            return self.provider.get_telemetry()
        return {"total_requests": 0, "success_requests": 0, "outage_count": 0, "success_rate": 100.0,
                "last_resp_ms": 0, "last_latency_sec": None, "last_source_time": "", "last_recv_time": "",
                "last_status": "未知", "last_source": "", "blocked_sources": {}}

    def is_market_data_usable(self) -> tuple[bool, str]:
        """检查行情是否可用且未异常；行情异常时禁止生成新交易信号或模拟买卖。"""
        idx = self.index_spot(ttl=20)
        if not idx.ok or idx.empty:
            return False, f"行情接口异常或无数据: {idx.error}"
        if (idx.df["price"] <= 0).any() or idx.df["price"].isna().any():
            return False, "指数行情存在缺失或无效价格"
        return True, f"行情正常 ({idx.source} · {idx.status_label})"

    def industry_map(self, max_age_days: int = 7, progress=None) -> dict[str, str]:
        """code -> 行业。本地缓存，超过 max_age_days 天刷新。"""
        rows = self.db.query("SELECT code,industry,updated_at FROM stock_industry")
        stale = not rows or (datetime.now() - datetime.strptime(rows[0]["updated_at"], "%Y-%m-%d %H:%M:%S")).days >= max_age_days
        if stale:
            res = self.provider.industry_map(progress=progress)
            if res.ok and len(res.df) > 1000:
                ts = now_str()
                with self.db.transaction() as c:
                    c.execute("DELETE FROM stock_industry")
                    c.executemany("INSERT INTO stock_industry(code,industry,source,updated_at) VALUES(?,?,?,?)",
                                  [(r.code, r.industry, res.source, ts) for r in res.df.itertuples()])
                rows = res.df.to_dict("records")
        return {r["code"]: r["industry"] for r in rows}

    # ================================================================ 股票列表
    def stock_names(self) -> dict[str, str]:
        rows = self.db.query("SELECT code,name,updated_at FROM stock_list")
        fresh = rows and rows[0]["updated_at"][:10] == date.today().strftime("%Y-%m-%d")
        if not fresh:
            res = self.provider.stock_list()
            if res.ok:
                ts = now_str()
                self.db.executemany("INSERT OR REPLACE INTO stock_list(code,name,updated_at) VALUES(?,?,?)",
                                    [(r.code, r.name, ts) for r in res.df.itertuples()])
                rows = res.df.to_dict("records")
        return {r["code"]: r["name"] for r in rows}

    # ================================================================ 历史日线（带缓存）
    def get_hist(self, code: str, days: int = 120, start: str | None = None, end: str | None = None,
                 force: bool = False) -> pd.DataFrame:
        """返回前复权日线（升序）。end 默认最近已收盘交易日。数据不足/失败时返回已有缓存或空表。"""
        code = str(code).zfill(6)
        expected_last = _d(end) if end else self.last_completed_trading_day()
        if start:
            need_start = _d(start)
        else:
            need_start = (datetime.strptime(expected_last, "%Y-%m-%d") - timedelta(days=int(days * 1.6) + 15)).strftime("%Y-%m-%d")
        cached = self.db.query_df(
            "SELECT date,open,high,low,close,volume,amount,turnover,pct_chg,source,fetched_at FROM daily_bars "
            "WHERE code=? ORDER BY date", (code,))
        covered = (not cached.empty and cached["date"].iloc[0] <= need_start and cached["date"].iloc[-1] >= expected_last)
        if covered and not force:
            return self._slice(cached, need_start, end, days if not start else None)

        # 防止对“停牌/数据源未更新”的股票反复请求：30 分钟内不重复检查
        chk_key = f"hist_chk:{code}:{expected_last}:{need_start}"
        last_chk = self.db.get_kv(chk_key)
        if not force and last_chk and not cached.empty and (datetime.now() - datetime.strptime(last_chk, "%Y-%m-%d %H:%M:%S")).seconds < 1800 \
                and cached["date"].iloc[0] <= need_start:
            return self._slice(cached, need_start, end, days if not start else None)

        fetch_start = min(need_start, cached["date"].iloc[0]) if not cached.empty else need_start
        res = self.provider.daily_hist(code, fetch_start.replace("-", ""), datetime.now().strftime("%Y%m%d"))
        self.db.set_kv(chk_key, now_str())
        if not res.ok:
            log.warning("日线获取失败 %s，使用本地缓存(%d行)", code, len(cached))
            return self._slice(cached, need_start, end, days if not start else None)
        df = res.df.copy()
        df["source"] = res.source
        df["fetched_at"] = res.fetched_at
        # 前复权价格会随分红送转整体变化，因此整段替换，保证同一复权基准
        with self.db.transaction() as c:
            c.execute("DELETE FROM daily_bars WHERE code=?", (code,))
            c.executemany(
                "INSERT INTO daily_bars(code,date,open,high,low,close,volume,amount,turnover,pct_chg,source,fetched_at) "
                "VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
                [(code, r.date, r.open, r.high, r.low, r.close, r.volume, _nan(r.amount), _nan(r.turnover), _nan(r.pct_chg),
                  r.source, r.fetched_at) for r in df.itertuples()])
        return self._slice(df, need_start, end, days if not start else None)

    @staticmethod
    def _slice(df: pd.DataFrame, start: str, end: str | None, tail: int | None) -> pd.DataFrame:
        if df.empty:
            return df
        out = df[df["date"] >= start]
        if end:
            out = out[out["date"] <= _d(end)]
        if tail:
            out = out.tail(tail)
        return out.reset_index(drop=True)

    def get_index_hist(self, code: str, days: int = 120) -> pd.DataFrame:
        expected_last = self.last_completed_trading_day()
        cached = self.db.query_df("SELECT date,open,high,low,close,volume,amount FROM index_bars WHERE code=? ORDER BY date", (code,))
        need_start = (datetime.strptime(expected_last, "%Y-%m-%d") - timedelta(days=int(days * 1.6) + 15)).strftime("%Y-%m-%d")
        if not cached.empty and cached["date"].iloc[-1] >= expected_last and cached["date"].iloc[0] <= need_start:
            return cached[cached["date"] >= need_start].reset_index(drop=True)
        res = self.provider.index_hist(code, need_start.replace("-", ""), datetime.now().strftime("%Y%m%d"))
        if not res.ok:
            return cached.tail(days).reset_index(drop=True)
        df = res.df
        self.db.executemany(
            "INSERT OR REPLACE INTO index_bars(code,date,open,high,low,close,volume,amount,source,fetched_at) VALUES(?,?,?,?,?,?,?,?,?,?)",
            [(code, r.date, r.open, r.high, r.low, r.close, r.volume, _nan(r.amount), res.source, res.fetched_at) for r in df.itertuples()])
        return df.reset_index(drop=True)

    def data_logs(self, limit: int = 200) -> pd.DataFrame:
        return self.db.query_df("SELECT * FROM data_log ORDER BY id DESC LIMIT ?", (limit,))


def _nan(v):
    try:
        return None if pd.isna(v) else float(v)
    except (TypeError, ValueError):
        return None
