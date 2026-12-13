# 咪咪 AI 选股系统 V2.0 开发进度与测试报告

更新时间：2026-12-13

## 1. 模块完成情况

| 阶段 | 模块 | 核心文件 | 状态 |
|---|---|---|---|
| 环境与架构 | 配置、日志、A股规则 | `config/settings.py`, `core/logger.py`, `core/market_rules.py` | 已完成 |
| 数据与存储 | SQLite 数据库、AkShare 数据源（含熔断与备用源）、缓存仓库 | `database/db.py`, `data/provider.py`, `data/repository.py` | 已完成 |
| V1.0 + V1.1 | 技术指标、板块与资金流分析、全市场强势股筛选 | `strategies/indicators.py`, `strategies/sectors.py`, `strategies/screener.py` | 已完成 |
| V1.2 | AI 个股与市场环境分析（规则/云端API/Ollama） | `ai/llm_client.py`, `ai/engine.py` | 已完成 |
| V1.5 | 2% 单笔风险控制、税费滑点、无未来函数历史回测 | `risk/manager.py`, `backtest/engine.py` | 已完成 |
| V2.0 交易 | 10000 元自动模拟交易、T+1、防重复买入、重启恢复 | `trading/engine.py` | 已完成 |
| V2.0 复盘 | 12 项每日复盘报告生成与 Markdown 导出 | `reports/daily_review.py` | 已完成 |
| 桌面软件 | PySide6 深色量化 10 大页面、入口与启动脚本 | `ui/theme.py`, `ui/widgets.py`, `ui/main_window.py`, `main.py`, `start.bat` | 已完成 |

## 2. 测试报告

运行 `.venv\Scripts\pytest.exe -v`：**13 passed in 2.04s**

- `tests/test_core_and_data.py`（5 项）：配置持久化、A股涨跌停与整手规则、SQLite 事务回滚、技术指标无未来函数验证、数据仓库缓存。
- `tests/test_screener_and_sectors.py`（2 项）：行业板块强度评分、全市场选股过滤（ST/北交所）与买入计划生成。
- `tests/test_ai.py`（1 项）：大盘环境评估、个股规则/AI分析、数据不足自动回避、交易复盘。
- `tests/test_risk_and_backtest.py`（2 项）：2% 风险仓位计算、佣金/印花税、回测严格 T+1 与数据库持久化。
- `tests/test_trading.py`（1 项）：10000 元账户初始化、涨停拒买、防重复持仓、T+1 限制、重启恢复、止盈自动平仓。
- `tests/test_review.py`（1 项）：每日 12 项完整复盘报告生成与入库。
- `tests/test_ui_smoke.py`（1 项）：PySide6 主窗口无头模式 10 大页面初始化与切换。
