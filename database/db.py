"""SQLite 数据库：所有行情缓存、交易记录、复盘、回测结果都持久化在这里。"""
from __future__ import annotations

import shutil
import sqlite3
import threading
from datetime import datetime
from pathlib import Path

import pandas as pd

from config.settings import BACKUP_DIR, DB_FILE

SCHEMA = """
CREATE TABLE IF NOT EXISTS data_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    fetched_at TEXT NOT NULL,
    source TEXT NOT NULL,
    dataset TEXT NOT NULL,
    data_type TEXT,            -- realtime / delayed / snapshot / history
    rows INTEGER,
    status TEXT,               -- ok / fail / cache
    message TEXT
);
CREATE TABLE IF NOT EXISTS kv (
    key TEXT PRIMARY KEY,
    value TEXT,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS trade_calendar (
    date TEXT PRIMARY KEY
);
CREATE TABLE IF NOT EXISTS stock_list (
    code TEXT PRIMARY KEY,
    name TEXT,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS stock_industry (
    code TEXT PRIMARY KEY,
    industry TEXT,
    source TEXT,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS daily_bars (
    code TEXT NOT NULL,
    date TEXT NOT NULL,
    open REAL, high REAL, low REAL, close REAL,
    volume REAL, amount REAL, turnover REAL, pct_chg REAL,
    source TEXT, fetched_at TEXT,
    PRIMARY KEY (code, date)
);
CREATE TABLE IF NOT EXISTS index_bars (
    code TEXT NOT NULL,
    date TEXT NOT NULL,
    open REAL, high REAL, low REAL, close REAL, volume REAL, amount REAL,
    source TEXT, fetched_at TEXT,
    PRIMARY KEY (code, date)
);
CREATE TABLE IF NOT EXISTS candidates (
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    score REAL,
    rank INTEGER,
    close REAL,
    pct_chg REAL,
    turnover REAL,
    amount REAL,
    sector TEXT,
    signal INTEGER,
    details TEXT,
    created_at TEXT,
    PRIMARY KEY (trade_date, code)
);
CREATE TABLE IF NOT EXISTS sector_rank (
    trade_date TEXT NOT NULL,
    kind TEXT NOT NULL,        -- industry / concept
    name TEXT NOT NULL,
    pct_chg REAL,
    net_inflow REAL,
    up_count INTEGER,
    down_count INTEGER,
    leader TEXT,
    strength REAL,
    rank INTEGER,
    created_at TEXT,
    PRIMARY KEY (trade_date, kind, name)
);
CREATE TABLE IF NOT EXISTS ai_analysis (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT,
    code TEXT,
    name TEXT,
    provider TEXT,
    decision TEXT,             -- 买入 / 观望 / 回避
    plan TEXT,                 -- JSON（规则计算的价格计划）
    facts TEXT,                -- JSON（喂给 AI 的真实数据）
    ai_text TEXT,
    created_at TEXT
);
CREATE TABLE IF NOT EXISTS account (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    initial_capital REAL NOT NULL,
    cash REAL NOT NULL,        -- 可用资金
    frozen REAL NOT NULL,      -- 冻结资金
    created_at TEXT,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS cash_ledger (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts TEXT NOT NULL,
    change REAL NOT NULL,      -- 可用资金变动
    frozen_change REAL NOT NULL DEFAULT 0,
    cash_after REAL NOT NULL,
    frozen_after REAL NOT NULL,
    ref_type TEXT,             -- init / freeze / unfreeze / buy / sell
    ref_id INTEGER,
    note TEXT
);
CREATE TABLE IF NOT EXISTS orders (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at TEXT NOT NULL,
    trade_date TEXT NOT NULL,  -- 订单有效交易日
    code TEXT NOT NULL,
    name TEXT,
    side TEXT NOT NULL,        -- buy / sell
    limit_price REAL,
    qty INTEGER NOT NULL,
    frozen_amount REAL DEFAULT 0,
    stop_loss REAL,
    take_profit REAL,
    status TEXT NOT NULL,      -- pending / filled / cancelled / rejected
    reason TEXT,
    plan TEXT,
    updated_at TEXT,
    note TEXT
);
CREATE TABLE IF NOT EXISTS trades (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL,
    name TEXT,
    status TEXT NOT NULL,      -- open / closed
    buy_time TEXT, buy_date TEXT, buy_price REAL, qty INTEGER,
    buy_fee REAL DEFAULT 0, buy_slippage REAL DEFAULT 0,
    stop_loss REAL, take_profit REAL, init_stop REAL,
    sell_time TEXT, sell_date TEXT, sell_price REAL,
    sell_fee REAL DEFAULT 0, sell_tax REAL DEFAULT 0, sell_slippage REAL DEFAULT 0,
    pnl REAL, pnl_pct REAL,
    buy_reason TEXT, sell_reason TEXT,
    order_id INTEGER,
    review TEXT
);
CREATE TABLE IF NOT EXISTS positions (
    code TEXT PRIMARY KEY,
    name TEXT,
    trade_id INTEGER NOT NULL,
    qty INTEGER NOT NULL,
    avail_qty INTEGER NOT NULL,  -- 可卖数量（T+1）
    cost_price REAL NOT NULL,    -- 含费用成本价
    buy_price REAL NOT NULL,
    buy_date TEXT NOT NULL,
    stop_loss REAL,
    take_profit REAL,
    max_hold_days INTEGER,
    last_price REAL,
    prev_close REAL,
    last_update TEXT,
    hold_days INTEGER DEFAULT 0
);
CREATE TABLE IF NOT EXISTS equity_curve (
    date TEXT PRIMARY KEY,
    cash REAL, frozen REAL, market_value REAL, total REAL,
    day_pnl REAL, cum_return REAL, drawdown REAL,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS reports (
    trade_date TEXT PRIMARY KEY,
    content TEXT,
    summary TEXT,
    created_at TEXT
);
CREATE TABLE IF NOT EXISTS events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts TEXT, level TEXT, message TEXT
);
CREATE TABLE IF NOT EXISTS backtest_runs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at TEXT, params TEXT, metrics TEXT, equity TEXT, note TEXT
);
CREATE TABLE IF NOT EXISTS backtest_trades (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    run_id INTEGER, code TEXT, name TEXT,
    signal_date TEXT, buy_date TEXT, buy_price REAL, qty INTEGER,
    stop_loss REAL, take_profit REAL,
    sell_date TEXT, sell_price REAL, fees REAL, pnl REAL, pnl_pct REAL, exit_reason TEXT
);
CREATE TABLE IF NOT EXISTS intraday_alerts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    ts TEXT NOT NULL,
    phase TEXT,                -- auction / open_scan / morning / afternoon / tail
    code TEXT NOT NULL,
    name TEXT,
    price REAL,
    pct_chg REAL,
    amount REAL,
    turnover REAL,
    sector TEXT,
    alert_type TEXT NOT NULL,
    score REAL,
    reason TEXT,
    risk_hint TEXT,
    source TEXT,
    data_status TEXT,
    price_t1 REAL, price_t3 REAL, price_t5 REAL,
    ret_t1 REAL, ret_t3 REAL, ret_t5 REAL,
    tracked_at TEXT
);
CREATE TABLE IF NOT EXISTS signal_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    sector TEXT,
    rank INTEGER,
    score REAL,
    sub_scores TEXT,           -- JSON: 趋势/量额/板块/资金/形态/风险扣分
    price REAL,
    amount REAL,
    pct_chg REAL,
    entry_low REAL,
    entry_high REAL,
    stop_loss REAL,
    take_profit REAL,
    hold_days INTEGER DEFAULT 5,
    reason TEXT,
    risk_hint TEXT,
    no_buy_reason TEXT,
    strategy_ver TEXT DEFAULT 'v2.0',
    data_source TEXT,
    data_time TEXT,
    created_at TEXT,
    ret_1d REAL, ret_3d REAL, ret_5d REAL,
    max_gain_5d REAL, max_dd_5d REAL,
    hit_tp INTEGER DEFAULT 0,
    hit_sl INTEGER DEFAULT 0,
    hit_limit_up INTEGER DEFAULT 0,
    hit_limit_down INTEGER DEFAULT 0,
    suspended_days INTEGER DEFAULT 0,
    entry_valid INTEGER,
    track_status TEXT DEFAULT 'pending', -- pending / partial / completed / missing
    tracked_at TEXT,
    UNIQUE(trade_date, code)
);
CREATE TABLE IF NOT EXISTS strategy_versions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    version TEXT NOT NULL,
    created_at TEXT NOT NULL,
    reason TEXT,
    params TEXT NOT NULL,
    backtest_metrics TEXT,
    note TEXT
);
CREATE TABLE IF NOT EXISTS user_holdings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    code TEXT NOT NULL,
    name TEXT,
    buy_price REAL NOT NULL,
    qty INTEGER NOT NULL,
    buy_date TEXT NOT NULL,
    cost_price REAL NOT NULL,
    fees REAL DEFAULT 0,
    strategy_name TEXT DEFAULT '短线精选(1~5日)',
    stop_loss REAL,
    take_profit1 REAL,
    take_profit2 REAL,
    trailing_stop REAL,
    invalid_price REAL,
    plan_days INTEGER DEFAULT 5,
    status TEXT DEFAULT 'open',      -- open / closed
    notes TEXT,
    created_at TEXT,
    updated_at TEXT
);
CREATE TABLE IF NOT EXISTS autopilot_alerts (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    category TEXT,                   -- pre_buy / holding / market
    state_from TEXT,
    state_to TEXT,
    conclusion TEXT,
    price_ref REAL,
    reason TEXT,
    trigger_cond TEXT,
    reverse_cond TEXT,
    risk_hint TEXT,
    next_step TEXT,
    data_source TEXT,
    data_time TEXT,
    data_status TEXT,
    read_flag INTEGER DEFAULT 0
);
CREATE TABLE IF NOT EXISTS user_trade_actions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    holding_id INTEGER NOT NULL,
    ts TEXT NOT NULL,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    action_type TEXT NOT NULL,       -- buy / add / reduce / take_profit / stop_loss / sell
    price REAL NOT NULL,
    qty INTEGER NOT NULL,
    fees REAL DEFAULT 0,
    realized_pnl REAL,               -- 仅卖出/减仓/止盈/止损时有值
    realized_pnl_pct REAL,
    reason TEXT,
    advice_snapshot TEXT
);
CREATE INDEX IF NOT EXISTS idx_user_actions_hid ON user_trade_actions(holding_id, id);
CREATE TABLE IF NOT EXISTS lhb_history (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    close REAL,
    pct_chg REAL,
    amount REAL,
    buy_amt REAL,
    sell_amt REAL,
    net_buy REAL,
    reason TEXT,
    comment TEXT,
    buy_seats TEXT,
    sell_seats TEXT,
    inst_net REAL DEFAULT 0,
    conclusion TEXT,
    analysis_text TEXT,
    data_source TEXT,
    fetched_at TEXT,
    ret_1d REAL,
    ret_3d REAL,
    ret_5d REAL,
    track_status TEXT DEFAULT 'pending',
    UNIQUE(trade_date, code)
);
CREATE INDEX IF NOT EXISTS idx_bars_code ON daily_bars(code, date);
CREATE INDEX IF NOT EXISTS idx_trades_status ON trades(status);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status, trade_date);
CREATE INDEX IF NOT EXISTS idx_sig_hist_date ON signal_history(trade_date, rank);
CREATE INDEX IF NOT EXISTS idx_intra_date ON intraday_alerts(trade_date, ts);
CREATE TABLE IF NOT EXISTS ai_signal_eval (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    quant_score REAL,
    quant_signal INTEGER,
    rec_price REAL,
    data_source TEXT,
    data_time TEXT,
    ai_decision TEXT,
    ai_model TEXT,
    ai_alignment TEXT,
    ai_major_risk INTEGER DEFAULT 0,
    ai_elapsed_ms INTEGER DEFAULT 0,
    ai_cached INTEGER DEFAULT 0,
    created_at TEXT,
    UNIQUE(trade_date, code)
);
CREATE INDEX IF NOT EXISTS idx_ai_eval_date ON ai_signal_eval(trade_date, code);
CREATE TABLE IF NOT EXISTS funnel_pool (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    layer INTEGER NOT NULL,
    layer_name TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    score REAL DEFAULT 0,
    strategies TEXT DEFAULT '',
    entered_at TEXT NOT NULL,
    enter_reason TEXT DEFAULT '',
    eliminated_at TEXT DEFAULT '',
    eliminate_reason TEXT DEFAULT '',
    status TEXT DEFAULT 'active'
);
CREATE TABLE IF NOT EXISTS strategy_signals (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    strategy_name TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    price REAL NOT NULL,
    score REAL DEFAULT 0,
    stop_loss REAL DEFAULT 0,
    take_profit REAL DEFAULT 0,
    market_regime TEXT DEFAULT '',
    ret_1d REAL,
    ret_3d REAL,
    ret_5d REAL,
    mfe_pct REAL,
    mae_pct REAL,
    hit_sl INTEGER DEFAULT 0,
    hit_tp INTEGER DEFAULT 0,
    status TEXT DEFAULT 'pending',
    created_at TEXT NOT NULL,
    UNIQUE(trade_date, strategy_name, code)
);
CREATE TABLE IF NOT EXISTS potential_pool (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    price REAL NOT NULL,
    pattern TEXT DEFAULT '',
    potential_trigger TEXT DEFAULT '',
    watch_zone TEXT DEFAULT '',
    invalid_condition TEXT DEFAULT '',
    risk_factors TEXT DEFAULT '',
    updated_at TEXT NOT NULL,
    UNIQUE(trade_date, code)
);
CREATE TABLE IF NOT EXISTS safe_buy_research (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    rating TEXT NOT NULL,
    buy_mode TEXT DEFAULT '',
    checks_passed INTEGER DEFAULT 0,
    checks_json TEXT DEFAULT '{}',
    entry_low REAL DEFAULT 0,
    entry_high REAL DEFAULT 0,
    stop_loss REAL DEFAULT 0,
    take_profit_1 REAL DEFAULT 0,
    take_profit_2 REAL DEFAULT 0,
    reward_risk REAL DEFAULT 0,
    can_buy INTEGER DEFAULT 0,
    pause_reason TEXT DEFAULT '',
    created_at TEXT NOT NULL,
    UNIQUE(trade_date, code)
);
CREATE TABLE IF NOT EXISTS joint_research_reports (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    code TEXT NOT NULL,
    name TEXT,
    research_mode TEXT NOT NULL,
    enabled_models TEXT NOT NULL,
    judge_model TEXT DEFAULT '',
    verdict TEXT NOT NULL,
    total_tokens INTEGER DEFAULT 0,
    total_cost_usd REAL DEFAULT 0,
    report_json TEXT NOT NULL,
    data_source TEXT DEFAULT '',
    data_timestamp TEXT DEFAULT '',
    ret_1d REAL,
    ret_3d REAL,
    ret_5d REAL,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS ai_provider_metrics (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    trade_date TEXT NOT NULL,
    provider TEXT NOT NULL,
    model_id TEXT NOT NULL,
    calls INTEGER DEFAULT 0,
    failures INTEGER DEFAULT 0,
    cache_hits INTEGER DEFAULT 0,
    prompt_tokens INTEGER DEFAULT 0,
    completion_tokens INTEGER DEFAULT 0,
    total_tokens INTEGER DEFAULT 0,
    cost_usd REAL DEFAULT 0,
    avg_latency_ms REAL DEFAULT 0,
    last_error TEXT DEFAULT '',
    updated_at TEXT NOT NULL,
    UNIQUE(trade_date, provider, model_id)
);
"""


def now_str() -> str:
    return datetime.now().strftime("%Y-%m-%d %H:%M:%S")


class Database:
    """单连接 + 可重入锁，支持多线程访问（UI 线程 / 工作线程）。"""

    def __init__(self, path: Path | str = DB_FILE):
        self.path = str(path)
        if self.path != ":memory:":
            Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        self.lock = threading.RLock()
        self.conn = sqlite3.connect(self.path, check_same_thread=False, timeout=30)
        self.conn.row_factory = sqlite3.Row
        with self.lock:
            if self.path != ":memory:":
                self.conn.execute("PRAGMA journal_mode=WAL")
            self.conn.execute("PRAGMA foreign_keys=ON")
            self.conn.executescript(SCHEMA)
            self.conn.commit()

    # ---- 基础操作 ----
    def execute(self, sql: str, params=()) -> sqlite3.Cursor:
        with self.lock:
            cur = self.conn.execute(sql, params)
            self.conn.commit()
            return cur

    def executemany(self, sql: str, seq) -> None:
        with self.lock:
            self.conn.executemany(sql, seq)
            self.conn.commit()

    def query(self, sql: str, params=()) -> list[dict]:
        with self.lock:
            return [dict(r) for r in self.conn.execute(sql, params).fetchall()]

    def query_one(self, sql: str, params=()) -> dict | None:
        with self.lock:
            r = self.conn.execute(sql, params).fetchone()
            return dict(r) if r else None

    def query_df(self, sql: str, params=()) -> pd.DataFrame:
        with self.lock:
            return pd.read_sql_query(sql, self.conn, params=params)

    def transaction(self):
        """用法: with db.transaction() as c: c.execute(...)"""
        return _Tx(self)

    # ---- KV ----
    def set_kv(self, key: str, value: str) -> None:
        self.execute("INSERT OR REPLACE INTO kv(key,value,updated_at) VALUES(?,?,?)", (key, str(value), now_str()))

    def get_kv(self, key: str, default: str | None = None) -> str | None:
        r = self.query_one("SELECT value FROM kv WHERE key=?", (key,))
        return r["value"] if r else default

    def log_event(self, message: str, level: str = "INFO") -> None:
        self.execute("INSERT INTO events(ts,level,message) VALUES(?,?,?)", (now_str(), level, message))

    def log_data(self, source: str, dataset: str, data_type: str, rows: int, status: str, message: str = "") -> None:
        self.execute(
            "INSERT INTO data_log(fetched_at,source,dataset,data_type,rows,status,message) VALUES(?,?,?,?,?,?,?)",
            (now_str(), source, dataset, data_type, rows, status, message[:500]),
        )

    # ---- 备份 ----
    def backup(self, tag: str = "auto", keep: int = 15) -> Path | None:
        if self.path == ":memory:":
            return None
        BACKUP_DIR.mkdir(parents=True, exist_ok=True)
        dst = BACKUP_DIR / f"mimi_{datetime.now():%Y%m%d_%H%M%S}_{tag}.db"
        with self.lock:
            bconn = sqlite3.connect(str(dst))
            self.conn.backup(bconn)
            bconn.close()
        files = sorted(BACKUP_DIR.glob("mimi_*.db"))
        for f in files[:-keep]:
            try:
                f.unlink()
            except OSError:
                pass
        return dst

    def close(self) -> None:
        with self.lock:
            self.conn.close()


class _Tx:
    def __init__(self, db: Database):
        self.db = db

    def __enter__(self) -> sqlite3.Connection:
        self.db.lock.acquire()
        self.db.conn.execute("BEGIN")
        return self.db.conn

    def __exit__(self, exc_type, exc, tb):
        try:
            if exc_type is None:
                self.db.conn.commit()
            else:
                self.db.conn.rollback()
        finally:
            self.db.lock.release()
        return False


_db: Database | None = None


def get_db() -> Database:
    global _db
    if _db is None:
        _db = Database()
    return _db


def copy_file_backup(path: Path) -> None:
    if path.exists():
        BACKUP_DIR.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, BACKUP_DIR / f"{path.stem}_{datetime.now():%Y%m%d_%H%M%S}{path.suffix}")
