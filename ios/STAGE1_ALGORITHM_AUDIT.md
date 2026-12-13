# 咪咪 AI 选股系统 — 阶段 1 核心算法迁移前源码审计报告

审计时间：2026-12-13  
审计基准：当前仓库实际源码（未修改任何电脑版业务文件与配置）

---

## 1. 当前电脑版正式运行的选股算法

- **正式选股主入口**：`strategies/screener.py` 中的 `StrongStockScreener.scan()`、`score_latest_bar_detail()` 与 `build_trade_plan()`。
- **调用链路**：`ui/main_window.py`（L68）实例化 `StrongStockScreener` 执行扫描与缓存；`strategies/autopilot.py`（`build_tomorrow_watchlist` L187）基于 `StrongStockScreener` 输出的 `candidates` 表筛选最终 3~5 只观察名单。
- **原则**：所有指标与评分均严格基于当日及历史 K 线（因果计算，无未来函数），正式选股、回测、模拟交易共用同一套评分与买卖计划函数。

---

## 2. 正式评分公式及各项权重

`score_latest_bar_detail()`（`strategies/screener.py` L38-195）采用 **25 / 20 / 20 / 15 / 15 / 5** 权重模型，总分裁剪至 `[0.0, 100.0]` 并保留 1 位小数：

| 评分维度 | 权重/满分 | 实际源码计算规则 |
|---|---:|---|
| 1. 趋势强度 (`trend`) | 25 分 | `close > ma5 > ma10 > ma20` (+15.0) 或 `close > ma20 且 ma5 > ma20` (+9.0)；`ma20_slope > 0` (+5.0)；`close > ma60` (+5.0) |
| 2. 成交量及成交额 (`vol_amt`) | 20 分 | `vol_ratio5` 在 `[1.3, 4.0]` (+10.0) 或 `[1.05, 1.3)` (+5.0)；`amount >= 5e8` (+5.0) 或 `>= 1.5e8` (+3.0)；`turnover` 在 `[3.0, 18.0]` (+5.0)、`[1.5, 3.0)` 或 `(18.0, 25.0]` (+2.5)、`NaN` (+2.5) |
| 3. 板块热度 (`sector`) | 20 分 | `sector_rank <= 3` (20.0)；`<= 10` (14.0)；`<= 20` (8.0)；`None` (8.0 中性基准分) |
| 4. 资金流向 (`fund_flow`) | 15 分 | `lhb_net_buy > 0` (+8.0)；`sector_inflow_rank <= 10` (+7.0)，否则若 `vol_ratio5 >= 1.2 且 (pct 为 NaN 或 pct > 0)` (+7.0) |
| 5. 技术形态 (`pattern`) | 15 分 | `close >= high20_prev` (+6.0) 或 `>= 0.97 * high20_prev` (+3.0)；`dif > dea 且 macd > 0` (+5.0)；`52 <= rsi14 <= 75` (+4.0) |
| 6. 风险扣分 (`risk_deduct`) | -5 分基准(最高-7) | `ret5 > 0.22` (-3.0)；`rsi14 > 80` (-2.0)；`high > low 且 close_pos < 0.45` (-2.0) |

- **信号触发条件（`has_signal`）**：`score >= min_score (60.0)` 且 `close > ma20` 且 `(ma5 为 NaN 或 close >= ma5 * 0.985)`。
- **评分性质**：仅代表量价趋势综合质量，**不代表上涨概率**。

---

## 3. `scoring_v2.py` 的定位

- `strategies/scoring_v2.py` 文件头明确声明为：**「实验性 100 分 7 维度股票评分与推荐卡片生成器（不修改正式策略）」**（`SCORE_VERSION = "exp_100_v1"`）。
- 阶段 1 严格迁移正式算法（`screener.py`），**不使用 `scoring_v2.py` 替代正式评分**。

---

## 4. 候选过滤、分级与精选数量规则

1. **阶段 1 初筛（全市场快照）**：
   - 排除 ST/`退`（`exclude_st=True`）、排除北交所（`exclude_bj=True`）；科创板/创业板默认保留。
   - 价格 `[3.0, 80.0]`、成交额 `>= 1.5e8`、涨跌幅 `[2.0%, 9.8%]`；若快照含换手率/量比则过滤 `turnover ∈ [3.0, 25.0]`、`volume_ratio >= 1.2`。
   - 按 `0.6 * pct_chg_rank + 0.4 * amount_rank` 降序取前 `60` 只进入阶段 2。
2. **阶段 2 精筛**：要求日线样本 `>= 25` 条且 `ma20` 有效（非 NaN）。
3. **阶段 3 最终精选**：按 `(signal DESC, score DESC, amount DESC)` 排序，取 `signal == 1` 且 `score >= 60` 的前 **5** 只（目标 3~5 只，不足允许少选或 0 只，绝不凑数）。
4. **自动驾驶门槛联动**（`autopilot.py` L197）：当市场环境为「谨慎操作」时，观察名单门槛提升至 `72.0` 分；「不适合操作」时直接空仓。

---

## 5. ATR 止损与 2R 止盈计算方式

`build_trade_plan()`（`strategies/screener.py` L205-234）：
- `atr14` 若为 NaN，回退为 `close * 0.03`。
- `stop_dist = max(close * 0.03, min(close * 0.07, 1.5 * atr14))`（即 `1.5 * ATR14` 限制在 `[3%, 7%]` 区间）。
- `entry_low = round_price(close * 0.99)`（-1%）
- `entry_high = round_price(close * 1.02)`（+2%）
- `stop_loss = round_price(close - stop_dist)`
- `take_profit = round_price(close + stop_dist * 2.0)`（严格 **2R** 止盈）

---

## 6. T+1、涨跌停、停牌、100 股整数倍规则

- **板块与涨跌幅**（`core/market_rules.py`）：
  - `300/301/302`（创业板 `chinext`）：`±20%`
  - `688/689`（科创板 `star`）：`±20%`
  - `8/4/92`（北交所 `bj`）：`±30%`
  - 主板 `main`：`±10%`；若名称含 `ST`（不区分大小写）或 `退`：`±5%`
- **价格修约**：`round_price` 使用 `ROUND_HALF_UP` 精确到 0.01 元（分）。
- **整手规则**：`floor_lot(shares) = floor(shares / 100) * 100`，低于 100 股返回 0。
- **T+1 规则**：`trading/engine.py` 中当日买入持仓 `avail_qty = 0`（不可卖出），下一交易日滚动更新为 `qty`。
- **停牌与涨跌停可成交性**：涨停价不可追买、跌停价不可卖出；成交量 `volume <= 0` 视为停牌不可成交。
- **仓位与费用**（`risk/manager.py`）：
  - `buy_exec_price = round_price(price * 1.001)`，`sell_exec_price = round_price(price * 0.999)`（0.1% 滑点）。
  - 买入手续费：`max(5.0, amount * 0.00025) + amount * 0.00001`（保留 2 位小数）。
  - 卖出税费：佣金+过户费同上，外加印花税 `amount * 0.0005`（保留 2 位小数）。
  - 仓位计算：`risk_budget = total_equity * risk_per_trade`，`per_share_risk = max(buy_price * 0.02, buy_price - stop_loss)`，`by_risk = floor_lot(risk_budget / per_share_risk)`，`by_cash = floor_lot(min(avail_cash * 0.995, total_equity * 0.45) / buy_price)`，`qty = min(by_risk, by_cash)`；若 `qty == 0` 且 `by_cash >= 100` 且 `100 * per_share_risk <= risk_budget * 2.0`，允许 `100` 股试仓；最后循环减手确保 `amt + buy_fee(amt) <= avail_cash`。

---

## 7. 单笔风险参数冲突检查（2% vs 3%）

- `config/settings.py` 第 22 行：`DEFAULTS["account"]["risk_per_trade"] = 0.02`（**2%**）。
- `config/settings.json` 第 4 行：`"risk_per_trade": 0.03`（**3%**）。
- **结论**：电脑版当前实际运行时因 `settings.json` 覆盖而生效 **3%**。按本阶段规范，**不修改电脑版 `settings.json`**；**iOS 正式配置严格采用用户确认的 2%（`0.02`）**，并在交付报告中标明此配置差异。

---

## 8. 边界条件与异常输入约定

- **股票代码**：统一保留 6 位前导零字符串（如 `"000001"`）。
- **数据不足**：K 线不足 20 日（`ma20` 为 NaN）时，`score = 0.0`、`has_signal = False`、返回「历史K线不足20日」。
- **零值/异常值**：`close <= 0` 或 `volume <= 0`（停牌）不生成有效买入计划；`high == low` 时 `close_pos` 视为 NaN，不触发除以零。
- **指标预热**：`sma(n)`/`rolling(n)` 均要求 `min_periods = n`；`ema(n)` 使用 `ewm(span=n, adjust=False)`；`rsi(14)` 与 `atr(14)` 使用 Wilder 平滑 `alpha = 1/14, adjust=False, min_periods=14`；`kdj(9)` 使用 `com=2, adjust=False`。

---

## 9. 电脑版现有测试覆盖范围

- 共 18 个测试文件、29 个测试用例（`pytest -q` 全部通过：`29 passed in 1.19s`），覆盖核心规则、指标无未来函数、选股筛选、板块、AI、风险与回测、T+1 模拟交易、信号追踪、龙虎榜、市场状态、复盘与 UI 冒烟。
