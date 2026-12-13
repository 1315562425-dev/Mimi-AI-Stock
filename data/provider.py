"""行情数据源适配层（AkShare，免费、开源）。

原则：
1. 每次请求都记录 来源/数据集/数据类型/行数/状态/时间 到 data_log 表。
2. 获取失败返回 ok=False 和空表，绝不编造数据。
3. 明确区分数据类型：
   - realtime : 交易时段内的实时快照（东财/新浪接口本身约有数秒~数十秒延迟）
   - delayed  : 非交易时段获取的快照（即最近一次收盘/盘后数据）
   - history  : 历史日线
"""
from __future__ import annotations

import time
from dataclasses import dataclass, field
from datetime import datetime

import pandas as pd

from core.logger import get_logger
from core.market_rules import in_trading_session, market_prefix

log = get_logger("data.provider")


@dataclass
class DataResult:
    df: pd.DataFrame
    source: str
    dataset: str
    data_type: str
    fetched_at: str = field(default_factory=lambda: datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    ok: bool = True
    error: str = ""
    source_time: str = ""
    recv_time: str = field(default_factory=lambda: datetime.now().strftime("%Y-%m-%d %H:%M:%S"))
    granularity: str = "snapshot"
    latency_sec: float | None = None
    resp_ms: int = 0
    status_label: str = "未知"  # 实时 / 延迟 / 历史 / 缺失

    @property
    def empty(self) -> bool:
        return self.df is None or self.df.empty


def _ak():
    import akshare as ak  # 延迟导入，加快界面启动
    return ak


def _fn(ak, *names):
    """兼容 AkShare 接口更名：返回第一个存在的函数。"""
    for n in names:
        try:
            return getattr(ak, n)
        except AttributeError:
            continue
    raise AttributeError(f"AkShare 中不存在接口: {names}")


def snapshot_type(now: datetime | None = None, is_trading_day: bool = True) -> str:
    now = now or datetime.now()
    return "realtime" if (is_trading_day and in_trading_session(now)) else "delayed"


def _num(df: pd.DataFrame, cols: list[str]) -> pd.DataFrame:
    for c in cols:
        if c in df.columns:
            df[c] = pd.to_numeric(df[c], errors="coerce")
    return df


# 限流熔断：某个数据源被限流后在冷却期内不再请求（避免延长限流），直接走备用源
_BLOCK_UNTIL: dict[str, float] = {}
_BLOCK_SECONDS = 600


def blocked_sources() -> dict[str, int]:
    now = time.time()
    return {k: int(v - now) for k, v in _BLOCK_UNTIL.items() if v > now}


class AkShareProvider:
    """AkShare 数据接口封装。db 用于记录数据日志（可为 None）。"""

    def __init__(self, db=None, retries: int = 1, pause: float = 0.8):
        self.db = db
        self.retries = retries
        self.pause = pause
        self._telemetry = {
            "total_requests": 0,
            "success_requests": 0,
            "outage_count": 0,
            "last_resp_ms": 0,
            "last_latency_sec": None,
            "last_source_time": "",
            "last_recv_time": "",
            "last_status": "未知",
            "last_source": "",
        }

    def get_telemetry(self) -> dict:
        t = dict(self._telemetry)
        tot = t["total_requests"]
        t["success_rate"] = round(t["success_requests"] / tot * 100, 1) if tot > 0 else 100.0
        t["blocked_sources"] = blocked_sources()
        return t

    @staticmethod
    def _calc_status(data_type: str, source_time: str, recv_dt: datetime) -> tuple[float | None, str]:
        if data_type == "history":
            return None, "历史"
        if not source_time:
            return None, "延迟"
        try:
            # 支持 HH:MM:SS 或 YYYY-MM-DD HH:MM:SS
            if len(source_time) <= 8:
                st = datetime.strptime(f"{recv_dt:%Y-%m-%d} {source_time}", "%Y-%m-%d %H:%M:%S")
            else:
                st = datetime.strptime(source_time[:19], "%Y-%m-%d %H:%M:%S")
            lat = max(0.0, (recv_dt - st).total_seconds())
            if data_type == "realtime" and lat <= 35.0:
                return round(lat, 1), "实时"
            return round(lat, 1), "延迟"
        except Exception:
            return None, "延迟"

    # ------------------------------------------------------------------
    def _call(self, dataset: str, source: str, data_type: str, funcs: list, normalizer,
              granularity: str = "snapshot") -> DataResult:
        """依次尝试多个 (source_name, callable[, block_key])，任何一个成功即返回。"""
        errors = []
        self._telemetry["total_requests"] += 1
        for item in funcs:
            src_name, fn = item[0], item[1]
            block_key = item[2] if len(item) > 2 else src_name
            if _BLOCK_UNTIL.get(block_key, 0) > time.time():
                errors.append(f"{src_name}: 限流冷却中，已跳过")
                continue
            for attempt in range(self.retries + 1):
                t0 = time.perf_counter()
                try:
                    raw = fn()
                    resp_ms = int((time.perf_counter() - t0) * 1000)
                    if raw is None or len(raw) == 0:
                        raise ValueError("接口返回空数据")
                    df = normalizer(raw.copy(), src_name)
                    if df is None or df.empty:
                        raise ValueError("标准化后为空")
                    recv_dt = datetime.now()
                    recv_str = recv_dt.strftime("%Y-%m-%d %H:%M:%S")
                    src_time = str(df.attrs.get("source_time", "") or "")
                    if not src_time and "date" in df.columns:
                        src_time = str(df["date"].iloc[-1])
                    lat, slabel = self._calc_status(data_type, src_time, recv_dt)
                    res = DataResult(
                        df=df.reset_index(drop=True), source=src_name, dataset=dataset, data_type=data_type,
                        fetched_at=recv_str, source_time=src_time, recv_time=recv_str,
                        granularity=granularity, latency_sec=lat, resp_ms=resp_ms, status_label=slabel,
                    )
                    self._telemetry["success_requests"] += 1
                    self._telemetry["last_resp_ms"] = resp_ms
                    self._telemetry["last_latency_sec"] = lat
                    self._telemetry["last_source_time"] = src_time
                    self._telemetry["last_recv_time"] = recv_str
                    self._telemetry["last_status"] = slabel
                    self._telemetry["last_source"] = src_name
                    self._log(res, "ok")
                    return res
                except Exception as e:  # noqa: BLE001
                    msg = f"{src_name}#{attempt + 1}: {type(e).__name__}: {str(e)[:160]}"
                    errors.append(msg)
                    log.warning("数据获取失败 %s %s", dataset, msg)
                    if "RateLimit" in type(e).__name__ or "限流" in str(e):
                        _BLOCK_UNTIL[block_key] = time.time() + _BLOCK_SECONDS
                        log.warning("数据源 %s 被限流，冷却 %d 秒", block_key, _BLOCK_SECONDS)
                        break
                    if isinstance(e, ValueError) and "仅支持" in str(e):
                        break
                    if attempt < self.retries:
                        time.sleep(self.pause * (attempt + 1))
        self._telemetry["outage_count"] += 1
        self._telemetry["last_status"] = "缺失"
        res = DataResult(df=pd.DataFrame(), source=source, dataset=dataset, data_type=data_type, ok=False,
                         error=" | ".join(errors)[-800:], granularity=granularity, status_label="缺失")
        self._log(res, "fail")
        return res

    def _log(self, res: DataResult, status: str) -> None:
        if self.db is None:
            return
        try:
            self.db.log_data(res.source, res.dataset, res.data_type, 0 if res.empty else len(res.df), status, res.error)
        except Exception:  # noqa: BLE001
            pass

    # ------------------------------------------------------------------ 交易日历
    def trade_calendar(self) -> DataResult:
        ak = _ak()

        def norm(df, _):
            df = df.rename(columns={"trade_date": "date"})
            df["date"] = pd.to_datetime(df["date"]).dt.strftime("%Y-%m-%d")
            return df[["date"]]

        return self._call("trade_calendar", "sina", "history", [("sina", _fn(ak, "calendar_trade_date_hist_sina", "tool_trade_date_hist_sina"))], norm)

    # ------------------------------------------------------------------ 股票列表
    def stock_list(self) -> DataResult:
        ak = _ak()

        def norm(df, _):
            df = df.rename(columns={"代码": "code", "名称": "name"})
            df["code"] = df["code"].astype(str).str.zfill(6)
            return df[["code", "name"]]

        return self._call("stock_list", "akshare", "snapshot", [("exchange", ak.stock_info_a_code_name)], norm)

    # ------------------------------------------------------------------ 全市场快照
    def spot(self, is_trading_day: bool = True) -> DataResult:
        ak = _ak()
        dtype = snapshot_type(is_trading_day=is_trading_day)

        def norm(df, src):
            if src == "eastmoney":
                df = df.rename(columns={
                    "代码": "code", "名称": "name", "最新价": "price", "涨跌幅": "pct_chg", "涨跌额": "change",
                    "成交量": "volume", "成交额": "amount", "振幅": "amplitude", "最高": "high", "最低": "low",
                    "今开": "open", "昨收": "prev_close", "量比": "volume_ratio", "换手率": "turnover",
                    "市盈率-动态": "pe", "市净率": "pb", "总市值": "total_mv", "流通市值": "float_mv",
                    "60日涨跌幅": "pct_60d",
                })
                df = _num(df, ["price", "pct_chg", "change", "volume", "amount", "amplitude", "high", "low", "open",
                               "prev_close", "volume_ratio", "turnover", "pe", "pb", "total_mv", "float_mv", "pct_60d"])
                df["volume"] = df["volume"] * 100  # 手 -> 股
            else:  # sina
                src_time = str(df["时间戳"].iloc[0]) if "时间戳" in df.columns and len(df) > 0 else ""
                df = df.rename(columns={
                    "代码": "code", "名称": "name", "最新价": "price", "涨跌幅": "pct_chg", "涨跌额": "change",
                    "成交量": "volume", "成交额": "amount", "最高": "high", "最低": "low", "今开": "open",
                    "昨收": "prev_close",
                })
                df["code"] = df["code"].astype(str).str[-6:]
                df = _num(df, ["price", "pct_chg", "change", "volume", "amount", "high", "low", "open", "prev_close"])
                for c in ("volume_ratio", "turnover", "amplitude", "pe", "pb", "total_mv", "float_mv"):
                    df[c] = float("nan")
                if src_time:
                    df.attrs["source_time"] = src_time
            df["code"] = df["code"].astype(str).str.zfill(6)
            df = df[df["price"].notna() & (df["price"] > 0)]
            keep = ["code", "name", "price", "pct_chg", "change", "volume", "amount", "amplitude", "high", "low",
                    "open", "prev_close", "volume_ratio", "turnover", "pe", "pb", "total_mv", "float_mv"]
            return df[[c for c in keep if c in df.columns]]

        return self._call("spot", "eastmoney", dtype,
                          [("eastmoney", ak.stock_zh_a_spot_em, "em_push2"),
                           ("sina", _fn(ak, "stock_zh_a_spot_sina", "stock_zh_a_spot"))], norm)

    # ------------------------------------------------------------------ 个股历史日线
    def daily_hist(self, code: str, start: str, end: str, adjust: str = "qfq") -> DataResult:
        """start/end: YYYYMMDD。返回 date, open, high, low, close, volume(股), amount, turnover(%), pct_chg。"""
        ak = _ak()
        code = str(code).zfill(6)
        sym = market_prefix(code) + code

        def em():
            return _fn(ak, "stock_zh_a_hist_em", "stock_zh_a_hist")(symbol=code, period="daily", start_date=start, end_date=end, adjust=adjust)

        def sina():
            return _fn(ak, "stock_zh_a_hist_sina", "stock_zh_a_daily")(symbol=sym, start_date=start, end_date=end, adjust=adjust)

        def tx():
            return ak.stock_zh_a_hist_tx(symbol=sym, start_date=start, end_date=end, adjust=adjust)

        def norm(df, src):
            if src == "eastmoney":
                df = df.rename(columns={"日期": "date", "开盘": "open", "收盘": "close", "最高": "high", "最低": "low",
                                        "成交量": "volume", "成交额": "amount", "换手率": "turnover", "涨跌幅": "pct_chg"})
                df = _num(df, ["open", "high", "low", "close", "volume", "amount", "turnover", "pct_chg"])
                df["volume"] = df["volume"] * 100
            elif src == "sina":
                df = _num(df, ["open", "high", "low", "close", "volume", "amount", "turnover"])
                if "turnover" in df.columns:
                    # 新浪 turnover 为比例（0.0123），转为百分比
                    df["turnover"] = df["turnover"] * 100 if df["turnover"].median() < 1 else df["turnover"]
                else:
                    df["turnover"] = float("nan")
                df["pct_chg"] = df["close"].pct_change() * 100
            else:  # tencent
                for c in ("volume", "amount", "turnover"):
                    if c not in df.columns:
                        df[c] = float("nan")
                df = _num(df, ["open", "high", "low", "close", "volume", "amount", "turnover"])
                df["pct_chg"] = df["close"].pct_change() * 100
            df["date"] = pd.to_datetime(df["date"]).dt.strftime("%Y-%m-%d")
            df = df.dropna(subset=["open", "high", "low", "close"])
            return df[["date", "open", "high", "low", "close", "volume", "amount", "turnover", "pct_chg"]]

        return self._call(f"daily_hist:{code}", "eastmoney", "history",
                          [("eastmoney", em), ("sina", sina), ("tencent", tx)], norm)

    # ------------------------------------------------------------------ 指数
    def index_spot(self, is_trading_day: bool = True) -> DataResult:
        ak = _ak()
        dtype = snapshot_type(is_trading_day=is_trading_day)
        wanted = {"000001": "上证指数", "399001": "深证成指", "399006": "创业板指", "000300": "沪深300", "000688": "科创50"}

        def em():
            return _fn(ak, "index_zh_spot_em", "stock_zh_index_spot_em")(symbol="沪深重要指数")

        def sina():
            return _fn(ak, "index_zh_spot_sina", "stock_zh_index_spot_sina")()

        def norm(df, src):
            df = df.rename(columns={"代码": "code", "名称": "name", "最新价": "price", "涨跌幅": "pct_chg",
                                    "涨跌额": "change", "成交额": "amount", "昨收": "prev_close"})
            df["code"] = df["code"].astype(str)
            if src == "sina":
                df["full"] = df["code"]
                df = df[df["full"].isin(["sh000001", "sz399001", "sz399006", "sh000300", "sh000688"])]
                df["code"] = df["full"].str[-6:]
            else:
                df["code"] = df["code"].str[-6:]
                df = df[df["code"].isin(list(wanted))]
                # 东财“沪深重要指数”同时包含 399001 等，按代码去重
                df = df.drop_duplicates("code")
            df = _num(df, ["price", "pct_chg", "change", "amount", "prev_close"])
            df["name"] = df["code"].map(wanted).fillna(df["name"])
            return df[["code", "name", "price", "pct_chg", "change", "amount"]]

        return self._call("index_spot", "eastmoney", dtype, [("eastmoney", em, "em_push2"), ("sina", sina)], norm)

    def index_hist(self, code: str, start: str, end: str) -> DataResult:
        ak = _ak()
        sym = ("sh" if code.startswith("000") else "sz") + code

        def em():
            return _fn(ak, "index_zh_daily_em", "stock_zh_index_daily_em")(symbol=sym, start_date=start, end_date=end)

        def sina():
            df = _fn(ak, "index_zh_daily_sina", "stock_zh_index_daily")(symbol=sym)
            df["date"] = pd.to_datetime(df["date"])
            return df[(df["date"] >= pd.to_datetime(start)) & (df["date"] <= pd.to_datetime(end))]

        def norm(df, _):
            df = _num(df, ["open", "high", "low", "close", "volume", "amount"])
            if "amount" not in df.columns:
                df["amount"] = float("nan")
            df["date"] = pd.to_datetime(df["date"]).dt.strftime("%Y-%m-%d")
            return df[["date", "open", "high", "low", "close", "volume", "amount"]]

        return self._call(f"index_hist:{code}", "eastmoney", "history", [("eastmoney", em), ("sina", sina)], norm)

    # ------------------------------------------------------------------ 板块
    def sector_list(self, kind: str = "industry", is_trading_day: bool = True) -> DataResult:
        """kind: industry / concept。返回 name, pct_chg, turnover, up_count, down_count, leader, leader_pct, total_mv"""
        ak = _ak()
        dtype = snapshot_type(is_trading_day=is_trading_day)

        def em():
            return ak.stock_board_industry_name_em() if kind == "industry" else ak.stock_board_concept_name_em()

        def ths():
            if kind == "industry":
                return ak.stock_board_industry_summary_ths()
            df = _fn(ak, "stock_fund_flow_concept_ths", "stock_fund_flow_concept")(symbol="即时")
            df.attrs["ths_flow"] = True
            return df

        def norm(df, src):
            if src == "eastmoney":
                df = df.rename(columns={"板块名称": "name", "板块代码": "board_code", "涨跌幅": "pct_chg", "换手率": "turnover",
                                        "上涨家数": "up_count", "下跌家数": "down_count", "领涨股票": "leader",
                                        "领涨股票-涨跌幅": "leader_pct", "总市值": "total_mv"})
            elif "行业-涨跌幅" in df.columns:  # 同花顺概念资金流（概念板块备用）
                df = df.rename(columns={"行业": "name", "行业-涨跌幅": "pct_chg", "领涨股": "leader",
                                        "领涨股-涨跌幅": "leader_pct", "净额": "net_inflow_ths", "公司家数": "members"})
                df["net_inflow_ths"] = pd.to_numeric(df["net_inflow_ths"], errors="coerce") * 1e8
                for c in ("board_code", "turnover", "total_mv", "up_count", "down_count"):
                    df[c] = float("nan") if c != "board_code" else ""
            else:  # 同花顺行业一览
                df = df.rename(columns={"板块": "name", "涨跌幅": "pct_chg", "上涨家数": "up_count", "下跌家数": "down_count",
                                        "领涨股": "leader", "领涨股-涨跌幅": "leader_pct", "净流入": "net_inflow_ths"})
                df["board_code"] = ""
                df["turnover"] = float("nan")
                df["total_mv"] = float("nan")
                if "net_inflow_ths" in df.columns:
                    df["net_inflow_ths"] = pd.to_numeric(df["net_inflow_ths"], errors="coerce") * 1e8
            df = _num(df, ["pct_chg", "turnover", "up_count", "down_count", "leader_pct", "total_mv"])
            cols = ["name", "board_code", "pct_chg", "turnover", "up_count", "down_count", "leader", "leader_pct", "total_mv"]
            if "net_inflow_ths" in df.columns:
                cols.append("net_inflow_ths")
            return df[[c for c in cols if c in df.columns]]

        return self._call(f"sector_{kind}", "eastmoney", dtype, [("eastmoney", em, "em_push2"), ("ths", ths)], norm)

    def sector_fund_flow(self, kind: str = "industry", is_trading_day: bool = True) -> DataResult:
        """返回 name, pct_chg, net_inflow(元), net_inflow_pct, top_stock"""
        ak = _ak()
        dtype = snapshot_type(is_trading_day=is_trading_day)
        stype = "行业资金流" if kind == "industry" else "概念资金流"

        def em():
            return _fn(ak, "stock_fund_flow_sector_rank_em", "stock_sector_fund_flow_rank")(indicator="今日", sector_type=stype)

        def ths():
            if kind == "industry":
                return _fn(ak, "stock_fund_flow_industry_ths", "stock_fund_flow_industry")(symbol="即时")
            return _fn(ak, "stock_fund_flow_concept_ths", "stock_fund_flow_concept")(symbol="即时")

        def norm(df, src):
            if src == "ths":
                df = df.rename(columns={"行业": "name", "行业-涨跌幅": "pct_chg", "净额": "net_inflow", "领涨股": "top_stock",
                                        "流入资金": "inflow", "流出资金": "outflow"})
                df = _num(df, ["pct_chg", "net_inflow", "inflow", "outflow"])
                df["net_inflow"] = df["net_inflow"] * 1e8  # 亿元 -> 元
                tot = (df["inflow"] + df["outflow"]).replace(0, float("nan")) * 1e8
                df["net_inflow_pct"] = df["net_inflow"] / tot * 100
            else:
                df = df.rename(columns={"名称": "name", "今日涨跌幅": "pct_chg", "今日主力净流入-净额": "net_inflow",
                                        "今日主力净流入-净占比": "net_inflow_pct", "今日主力净流入最大股": "top_stock",
                                        "主力净流入-净额": "net_inflow", "主力净流入-净占比": "net_inflow_pct",
                                        "主力净流入最大股": "top_stock"})
                df = _num(df, ["pct_chg", "net_inflow", "net_inflow_pct"])
            return df[[c for c in ["name", "pct_chg", "net_inflow", "net_inflow_pct", "top_stock"] if c in df.columns]]

        return self._call(f"fund_flow_{kind}", "eastmoney", dtype, [("eastmoney", em, "em_push2"), ("ths", ths)], norm)

    def market_activity(self) -> DataResult:
        """乐咕乐股市场赚钱效应：上涨/下跌/涨停/跌停家数（含统计时间）。"""
        ak = _ak()

        def norm(df, _):
            m = dict(zip(df["item"].astype(str), df["value"]))
            def f(k):
                try:
                    return float(str(m.get(k)).replace("%", ""))
                except (TypeError, ValueError):
                    return float("nan")
            return pd.DataFrame([{
                "up": f("上涨"), "down": f("下跌"), "flat": f("平盘"), "limit_up": f("涨停"), "limit_down": f("跌停"),
                "real_limit_up": f("真实涨停"), "real_limit_down": f("真实跌停"), "suspended": f("停牌"),
                "activity": f("活跃度"), "stat_time": str(m.get("统计日期", "")),
            }])

        return self._call("market_activity", "legu", "snapshot", [("legu", ak.stock_market_activity_legu)], norm)

    def sector_constituents(self, name: str, kind: str = "industry") -> DataResult:
        ak = _ak()

        def em():
            if kind == "industry":
                return ak.stock_board_industry_cons_em(symbol=name)
            return ak.stock_board_concept_cons_em(symbol=name)

        def norm(df, _):
            df = df.rename(columns={"代码": "code", "名称": "name"})
            df["code"] = df["code"].astype(str).str.zfill(6)
            return df[["code", "name"]]

        return self._call(f"sector_cons:{name}", "eastmoney", "snapshot", [("eastmoney", em, "em_push2")], norm)

    # ------------------------------------------------------------------ 个股行业映射（新浪行业）
    def industry_map(self, progress=None) -> DataResult:
        """遍历新浪行业板块成分，返回 code, industry。约 50 次请求。"""
        ak = _ak()

        def sina():
            sec = ak.stock_sector_spot(indicator="新浪行业")
            rows = []
            n = len(sec)
            for i, r in enumerate(sec.itertuples()):
                try:
                    d = ak.stock_sector_detail(sector=r.label)
                    for c in d["code"].astype(str):
                        rows.append({"code": c.zfill(6), "industry": r.板块})
                except Exception as e:  # noqa: BLE001
                    log.warning("行业成分获取失败 %s: %s", r.板块, e)
                if progress:
                    progress(i + 1, n)
                time.sleep(0.15)
            return pd.DataFrame(rows)

        def norm(df, _):
            return df.drop_duplicates("code")

        return self._call("industry_map", "sina", "snapshot", [("sina", sina)], norm)

    # ------------------------------------------------------------------ 龙虎榜 / 涨停池
    def lhb(self, date: str) -> DataResult:
        """date: YYYYMMDD"""
        ak = _ak()

        def em():
            return ak.stock_lhb_detail_em(start_date=date, end_date=date)

        def norm(df, _):
            df = df.rename(columns={"代码": "code", "名称": "name", "上榜日": "date", "收盘价": "close", "涨跌幅": "pct_chg",
                                    "龙虎榜净买额": "net_buy", "龙虎榜买入额": "buy_amt", "龙虎榜卖出额": "sell_amt",
                                    "市场总成交额": "amount", "上榜原因": "reason", "解读": "comment", "换手率": "turnover"})
            df["code"] = df["code"].astype(str).str.zfill(6)
            df = _num(df, ["close", "pct_chg", "net_buy", "buy_amt", "sell_amt", "amount", "turnover"])
            cols = ["code", "name", "date", "close", "pct_chg", "amount", "net_buy", "buy_amt", "sell_amt", "turnover", "reason", "comment"]
            return df[[c for c in cols if c in df.columns]]

        return self._call(f"lhb:{date}", "eastmoney", "history", [("eastmoney", em)], norm)

    def lhb_stock_seats(self, code: str, date: str, flag: str = "买入") -> DataResult:
        """获取个股龙虎榜前五买入/卖出营业部席位。date: YYYYMMDD, flag: 买入/卖出。"""
        ak = _ak()
        code = str(code).zfill(6)

        def em():
            return ak.stock_lhb_stock_detail_em(symbol=code, date=date, flag=flag)

        def norm(df, _):
            df = df.rename(columns={
                "序号": "rank", "交易营业部名称": "seat_name",
                "买入金额": "buy_amt", "买入金额-占总成交比例": "buy_ratio",
                "卖出金额": "sell_amt", "卖出金额-占总成交比例": "sell_ratio",
                "净额": "net_amt", "类型": "reason",
            })
            df = _num(df, ["rank", "buy_amt", "buy_ratio", "sell_amt", "sell_ratio", "net_amt"])
            return df

        return self._call(f"lhb_seats:{code}:{date}:{flag}", "eastmoney", "history", [("eastmoney", em)], norm)

    def zt_pool(self, date: str) -> DataResult:
        ak = _ak()

        def norm(df, _):
            df = df.rename(columns={"代码": "code", "名称": "name", "涨跌幅": "pct_chg", "最新价": "price",
                                    "连板数": "boards", "所属行业": "industry", "封板资金": "seal_amt", "炸板次数": "open_times"})
            df["code"] = df["code"].astype(str).str.zfill(6)
            df = _num(df, ["pct_chg", "price", "boards", "seal_amt", "open_times"])
            return df[[c for c in ["code", "name", "pct_chg", "price", "boards", "industry", "seal_amt", "open_times"] if c in df.columns]]

        return self._call(f"zt_pool:{date}", "eastmoney", "history",
                          [("eastmoney", lambda: ak.stock_zt_pool_em(date=date), "em_push2")], norm)

    # ------------------------------------------------------------------ 指数成分（回测股票池）
    def index_constituents(self, index_code: str) -> DataResult:
        ak = _ak()

        def norm(df, _):
            df = df.rename(columns={"成分券代码": "code", "成分券名称": "name", "品种代码": "code", "品种名称": "name"})
            df["code"] = df["code"].astype(str).str.zfill(6)
            return df[["code", "name"]].drop_duplicates("code")

        return self._call(f"index_cons:{index_code}", "csindex", "snapshot",
                          [("csindex", lambda: ak.index_stock_cons_csindex(symbol=index_code)),
                           ("sina", lambda: ak.index_stock_cons(symbol=index_code))], norm)

    # ------------------------------------------------------------------ 分钟级K线 (1/5/15m)
    def intraday_hist(self, code: str, period: str = "5", is_trading_day: bool = True) -> DataResult:
        """获取 1/5/15 分钟 K 线，主源东财，备用新浪。返回 time, open, high, low, close, volume, amount。"""
        ak = _ak()
        code = str(code).zfill(6)
        sym = market_prefix(code) + code
        dtype = snapshot_type(is_trading_day=is_trading_day)

        def em():
            return ak.stock_zh_a_hist_min_em(symbol=code, period=str(period), adjust="")

        def sina():
            return _fn(ak, "stock_zh_a_hist_min_sina", "stock_zh_a_minute")(symbol=sym, period=str(period), adjust="")

        def norm(df, src):
            if src == "eastmoney":
                df = df.rename(columns={"时间": "time", "开盘": "open", "收盘": "close", "最高": "high",
                                        "最低": "low", "成交量": "volume", "成交额": "amount"})
                df = _num(df, ["open", "high", "low", "close", "volume", "amount"])
                df["volume"] = df["volume"] * 100
            else:
                df = df.rename(columns={"day": "time"})
                df = _num(df, ["open", "high", "low", "close", "volume", "amount"])
            df["time"] = pd.to_datetime(df["time"]).dt.strftime("%Y-%m-%d %H:%M:%S")
            df = df.dropna(subset=["open", "high", "low", "close"]).sort_values("time")
            if not df.empty:
                df.attrs["source_time"] = str(df["time"].iloc[-1])
            return df[["time", "open", "high", "low", "close", "volume", "amount"]]

        return self._call(
            f"intraday_{period}m:{code}", "eastmoney", dtype,
            [("eastmoney", em, "em_push2"), ("sina", sina)], norm, granularity=f"{period}m",
        )

    # ------------------------------------------------------------------ 个股资金流向
    def individual_fund_flow(self, code: str) -> DataResult:
        ak = _ak()
        code = str(code).zfill(6)
        mkt = market_prefix(code)

        def em():
            return _fn(ak, "stock_fund_flow_individual_hist_em", "stock_individual_fund_flow")(stock=code, market=mkt) if False else \
                _fn(ak, "stock_fund_flow_individual_hist_em", "stock_individual_fund_flow")(symbol=code, market=mkt)

        def norm(df, _):
            df = df.rename(columns={"日期": "date", "收盘价": "close", "涨跌幅": "pct_chg",
                                    "主力净流入-净额": "main_net_inflow", "主力净流入-净占比": "main_net_pct"})
            df = _num(df, ["close", "pct_chg", "main_net_inflow", "main_net_pct"])
            df["date"] = pd.to_datetime(df["date"]).dt.strftime("%Y-%m-%d")
            return df[["date", "close", "pct_chg", "main_net_inflow", "main_net_pct"]].sort_values("date")

        return self._call(f"fund_flow_stock:{code}", "eastmoney", "history", [("eastmoney", em, "em_push2")], norm, granularity="1d")
