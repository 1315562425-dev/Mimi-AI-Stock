"""全局配置：默认值 + 用户配置文件(config/settings.json)覆盖。"""
from __future__ import annotations

import copy
import json
import threading
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = ROOT_DIR / "config" / "settings.json"
DB_FILE = ROOT_DIR / "database" / "mimi.db"
LOG_DIR = ROOT_DIR / "logs"
REPORT_DIR = ROOT_DIR / "reports" / "output"
BACKUP_DIR = ROOT_DIR / "backups"

APP_NAME = "咪咪 AI 选股系统"
APP_VERSION = "2.0.0"

DEFAULTS: dict = {
    "account": {
        "initial_capital": 10000.0,   # 初始资金
        "risk_per_trade": 0.02,       # 单笔计划风险 = 总资产 * 2%
        "max_positions": 3,           # 最大同时持仓数
        "max_position_pct": 0.45,     # 单票最大仓位占总资产比例
        "max_hold_days": 5,           # 最长持仓交易日
        "daily_loss_limit": 0.05,     # 当日亏损达总资产5%停止开新仓
        "max_drawdown_stop": 0.20,    # 回撤达20%暂停自动开仓
    },
    "fees": {
        "commission_rate": 0.00025,   # 佣金 万2.5（买卖双向）
        "commission_min": 5.0,        # 最低佣金 5 元
        "stamp_tax_rate": 0.0005,     # 印花税 0.05%（仅卖出，2023-08-28起）
        "transfer_fee_rate": 0.00001, # 过户费 0.001%（双向）
        "slippage": 0.001,            # 滑点 0.1%
    },
    "screener": {
        "min_price": 3.0,
        "max_price": 80.0,
        "min_amount": 1.5e8,          # 最低成交额（元）
        "min_turnover": 3.0,          # 换手率下限 %
        "max_turnover": 25.0,
        "min_pct": 2.0,               # 当日涨幅下限 %
        "max_pct": 9.8,
        "min_volume_ratio": 1.2,
        "exclude_st": True,
        "exclude_bj": True,           # 排除北交所
        "exclude_star": False,        # 排除科创板
        "exclude_chinext": False,     # 排除创业板
        "stage2_count": 60,           # 进入技术面精筛的数量
        "history_days": 120,
    },
    "strategy": {
        "atr_stop_mult": 1.5,
        "min_stop_pct": 0.03,
        "max_stop_pct": 0.07,
        "reward_risk": 2.0,           # 止盈 = 2R
        "breakeven_after_r": 1.0,     # 浮盈达1R后止损上移至成本
        "entry_zone_pct": 0.02,       # 买入区间上沿 = 信号收盘价 * (1+2%)
        "min_score": 60,              # 自动交易最低综合评分
    },
    "ai": {
        "provider": "dual",           # dual(Ollama主力+DeepSeek按需) / rule / ollama / openai
        "base_url": "https://api.deepseek.com/v1",
        "api_key": "",                # 严禁落盘，统一从环境变量 DEEPSEEK_API_KEY 读取
        "model": "deepseek-flash",
        "ollama_url": "http://127.0.0.1:11434",
        "ollama_model": "qwen3:8b",
        "ollama_optional_model": "gpt-oss:20b",
        "ollama_think": False,
        "deepseek_enabled": False,    # 默认关闭自动调用
        "deepseek_daily_auto_limit": 5,
        "deepseek_daily_budget_rmb": 0.50,
        "usd_to_rmb": 7.2,
        "timeout": 60,
        "temperature": 0.2,
        "ai_veto": True,              # AI 判断“回避”时否决自动买入
        "analyze_top_n": 8,
    },
    "auto_trade": {
        "enabled": False,             # 启动时是否自动运行
        "interval_seconds": 60,
        "post_close_time": "15:10",
        "eod_exit_time": "14:50",     # 到期持仓尾盘卖出时间
        "cancel_orders_time": "14:55",
    },
    "backtest": {
        "universe": "hs300",          # hs300 / zz500 / custom
        "custom_codes": "",
        "sample_size": 100,
        "start_date": "",
        "end_date": "",
    },
}


def _deep_merge(base: dict, override: dict) -> dict:
    out = copy.deepcopy(base)
    for k, v in (override or {}).items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _deep_merge(out[k], v)
        else:
            out[k] = v
    return out


class Settings:
    """线程安全的配置对象。"""

    def __init__(self, path: Path = CONFIG_FILE):
        self.path = Path(path)
        self._lock = threading.RLock()
        self.data = copy.deepcopy(DEFAULTS)
        self.load()

    def load(self) -> None:
        with self._lock:
            if self.path.exists():
                try:
                    user = json.loads(self.path.read_text(encoding="utf-8"))
                    self.data = _deep_merge(DEFAULTS, user)
                except Exception:
                    self.data = copy.deepcopy(DEFAULTS)

    def save(self) -> None:
        with self._lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            self.path.write_text(json.dumps(self.data, ensure_ascii=False, indent=2), encoding="utf-8")

    def get(self, section: str, key: str | None = None, default=None):
        with self._lock:
            sec = self.data.get(section, {})
            if key is None:
                return copy.deepcopy(sec)
            return sec.get(key, default)

    def set(self, section: str, key: str, value) -> None:
        with self._lock:
            self.data.setdefault(section, {})[key] = value


_settings: Settings | None = None


def get_settings() -> Settings:
    global _settings
    if _settings is None:
        _settings = Settings()
    return _settings
