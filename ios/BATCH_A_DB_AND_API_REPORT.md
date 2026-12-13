# 咪咪 AI 选股系统 iOS — Batch A 数据库与行情底座报告

更新时间：2026-12-13

---

## 一、27 张 SQLite 表与 6 个索引逐表核对报告

通过直接查询电脑版 `database/mimi.db` 的 `sqlite_master` 与核对 `database/db.py::SCHEMA`，确认电脑版实际共有 **27 张业务表** 与 **6 个索引**，iOS 端 `ios/MimiAIStock/Sources/Database/MimiSchema.swift` 已逐表逐字段完全对齐：

1. **行情与日历缓存（7 表）**：`daily_bars` (`PK(code, date)`)、`index_bars` (`PK(code, date)`)、`stock_list`、`stock_industry`、`trade_calendar`、`sector_rank` (`PK(trade_date, kind, name)`)、`data_log`
2. **选股、信号与监控（5 表）**：`candidates` (`PK(trade_date, code)`)、`signal_history` (`UNIQUE(trade_date, code)`)、`intraday_alerts`、`lhb_history` (`UNIQUE(trade_date, code)`)、`autopilot_alerts`
3. **模拟账户（6 表，独立账本）**：`account` (`CHECK(id = 1)`)、`cash_ledger`、`orders`、`trades`、`positions`、`equity_curve`
4. **个人持仓顾问（2 表，独立记录）**：`user_holdings`、`user_trade_actions`
5. **回测、复盘与系统（7 表）**：`backtest_runs`、`backtest_trades`、`reports`、`ai_analysis`、`strategy_versions`、`kv`、`events`
6. **6 个索引**：`idx_bars_code`、`idx_intra_date`、`idx_orders_status`、`idx_sig_hist_date`、`idx_trades_status`、`idx_user_actions_hid`

**隔离与备份保障**：
- iOS 主库存储于沙盒 `Documents/mimi.db`（WAL 模式，`PRAGMA foreign_keys=ON`），与阶段 0 的 `mimi_stage0_test.db` 完全隔离。
- 实现 `sqlite3_backup_init/step` 在线热备份至 `Documents/backups/mimi_YYYYMMDD_HHmmss_<tag>.db`，支持系统 `ShareLink` 导出。

---

## 二、免费行情接口实测结果与备用链路

在开发 Batch A 前对底层公开 HTTP/HTTPS 接口进行了直连实测（不经 AkShare、不经云端服务器）：

| 接口用途 | 主源 | 备用源 | 本机直连实测结果 | iOS 应对策略 |
|---|---|---|---|---|
| 大盘重要指数快照 | 东财 `push2.eastmoney.com/api/qt/ulist.np/get` | 新浪 `hq.sinajs.cn/list=s_sh000001,...` | 东财 **200 OK**（5 条指数）；新浪 **200 OK**（GBK） | 东财主力，新浪 GBK 自动兜底 |
| 全市场行情快照 | 东财 `push2.eastmoney.com/api/qt/clist/get` | 新浪 `Market_Center.getHQNodeData` | 东财 `clist` 高频易触发 `RemoteDisconnected` 限流；新浪 **200 OK**（含 `ticktime`/`turnoverratio`） | 保留 **600 秒限流熔断**，触发即切新浪 |
| 个股前复权日线 (`qfq`) | 东财 `push2his.eastmoney.com/.../kline/get` | 腾讯 `web.ifzq.gtimg.cn/appstock/app/fqkline/get` | 东财 `push2his` 易限流断开；腾讯 **200 OK**（纯 JSON，单位为手需 `×100`） | 东财主力 + 腾讯 `qfqday` 兜底 + SQLite `daily_bars` 缓存 |
| 龙虎榜明细 | 东财 `datacenter-web.eastmoney.com/api/data/v1/get` | — | **200 OK**（`success: true`） | 纳入 Batch D 业务接入 |

所有接口响应均通过 `DataResult` 严格记录 `source`、`dataType`（`realtime`/`delayed`/`history`）、`sourceTime`、`recvTime`、`respMs`、`statusLabel`（`实时`/`延迟`/`历史`/`缺失`），并写入 `data_log` 表。

---

## 三、UI 适配与测试状态

- **A 股红涨绿跌配色**：`MimiTheme` 已按要求设定上涨红（`#F85149`）、下跌绿（`#3FB950`）。
- **Windows 原有测试**：`.venv\Scripts\pytest.exe -q`（Batch A 提交前运行验证 **29 passed**）。
- **Swift 测试（`MimiCoreParityTests` + `MimiBatchATests`）**：验证 27 表 + 6 索引建表、事务回滚、热备份、东财/新浪/腾讯解析器及 600s 熔断，随推送由 GitHub Actions `swift test --parallel` 自动执行。
