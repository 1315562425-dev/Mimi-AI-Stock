# 咪咪 AI 选股系统 — 项目交接与 iOS 迁移规划（PROJECT_HANDOVER）

更新时间：2026-12-13  
当前目录：`C:\Users\cl\.gemini\antigravity\scratch\Mimi-AI-Stock`

---

## 一、当前项目状态（以实际源码为准）

### 1.1 桌面端（Windows Python + PySide6）现状
- **运行状态**：源码完整，单元测试全部通过（`.venv\Scripts\pytest.exe -q`：**29 passed in 1.22s**）。
- **版本说明**：实际源码已远超早期 `DEVELOPMENT_STATUS.md` 记录的 V2.0（13 tests）阶段，目前已包含盘中监控、龙虎榜、历史信号追踪、策略评估、优化建议、自动驾驶状态机（A~G）、实验性 7 维度评分（`scoring_v2.py`）与「我的持仓顾问」。
- **重要保留原则**：原有 Windows 电脑版**完整保留，不删除、不重建、不改变核心选股算法**。

### 1.2 发现的配置与文档差异（重要）
1. **`config/settings.json` 与 `DEFAULTS` 差异**：
   - `config/settings.py` 中 `DEFAULTS["account"]["risk_per_trade"] = 0.02`（2%）。
   - 但当前 `config/settings.json` 第 4 行为 `"risk_per_trade": 0.03`（3%）。
   - **要求**：iOS 端及后续策略严格遵守 **单笔计划风险 2%（0.02）**；桌面端如需恢复 2% 需在确认后修改 `settings.json`。
2. **`DEVELOPMENT_STATUS.md` 已过期**：仍记录早期 13 项测试与 10 大页面，实际已有 18 个测试文件（29 个用例）和 9 个一级导航页 + 多个子标签页。
3. **数据库与备份现状**：
   - 主库：`database/mimi.db`（约 5.3 MB，共 27 张表，WAL 模式）。
   - 备份目录：`backups/` 下有 7 个 `.db` 历史快照和 2 个 `.zip` 源码快照。

---

## 二、电脑版业务模块盘点

| 模块 | 核心文件 | 已实现功能 |
|---|---|---|
| 核心规则与配置 | `core/market_rules.py`, `core/health_check.py`, `core/logger.py`, `config/settings.py` | 板块识别（主板/创业板/科创板/北交所）、ST判断、涨跌停价计算、100股整手、交易时段/状态判断、启动健康检查 |
| 行情与缓存 | `data/provider.py`, `data/repository.py` | AkShare 封装（东财/新浪/腾讯/同花顺/乐咕/中证指数）、限流熔断冷却（600s）、SQLite 日历与日线缓存、实时/延迟/历史状态标记 |
| 技术指标与选股 | `strategies/indicators.py`, `strategies/screener.py`, `strategies/sectors.py`, `strategies/scoring_v2.py` | 无未来函数指标（MA/EMA/MACD/RSI14/ATR14/KDJ/BOLL/20日高点/量比）、两阶段全市场选股、25/20/20/15/15/5 正式评分、每日最多5只（允许<3或空仓）、买卖计划生成、实验性7维评分 |
| 自动驾驶与持仓顾问 | `strategies/autopilot.py`, `strategies/position_advisor.py` | 市场环境分级、3~5只精选观察名单、买入前决策状态机（A~G）与7要素解释、个人持仓录入/文本与截图解析/操作记录分离 |
| 盘中/龙虎榜/追踪/优化 | `strategies/intraday_monitor.py`, `strategies/lhb_analyzer.py`, `strategies/signal_tracker.py`, `strategies/optimizer.py` | 盘中异动扫描、龙虎榜及前五席位机构统计、T+1/T+3/T+5 历史信号追踪、策略版本与优化建议 |
| 风险与模拟交易 | `risk/manager.py`, `trading/engine.py` | 10000元初始资金、2%单笔风险仓位、T+1（`avail_qty`）、100股整数倍、万2.5佣金(最低5元)+0.05%印花税+0.001%过户费+0.1%滑点、防重复买入、重启恢复 |
| 回测与评估 | `backtest/engine.py`, `backtest/evaluator.py` | 无未来函数历史回测、ABC多策略对比、理论信号/计划模拟/实际模拟三轨分离评估 |
| AI 与每日复盘 | `ai/engine.py`, `ai/llm_client.py`, `reports/daily_review.py` | 本地规则引擎 + OpenAI 兼容/Ollama 接口（禁止编造行情）、12项每日复盘与 Markdown 导出 |
| 桌面 UI | `ui/main_window.py`, `ui/autopilot_page.py`, `ui/extra_pages.py`, `ui/widgets.py`, `ui/theme.py` | PySide6 深色终端：1.首页 2.股票推荐 3.我的持仓 4.交易记录 5.盘中监控 6.历史回测 7.龙虎榜 8.市场分析 9.系统设置 |

---

## 三、可迁移到 Swift 的核心算法清单（严格保留原规则）

以下模块为纯计算/状态机逻辑，可 100% 迁移至独立 Swift Package（`MimiCore`），并在 Windows 本地通过 `swift test` 与 Python 输出做数值对齐验证：

1. **A 股交易规则（`core/market_rules.py`）**：
   - `board_of`、`market_prefix`、`is_st`、`limit_pct`（主板10%、创业/科创20%、北交所30%、ST 5%）、`round_price`（四舍五入到分）、`limit_up_price` / `limit_down_price`、`floor_lot`（100股整数倍）、`market_status`。
2. **技术指标引擎（`strategies/indicators.py`）**：
   - `sma`、`ema`、`macd`、`rsi(14)`、`atr(14)`、`kdj(9)`、`boll(20, 2.0)`、`vol_ratio5`（当日量 / 前5日均量）、`high20_prev`（前20日最高，不含当日）、`ma20_slope`、`ret5`、`ret20`、`close_pos`。全部严格因果，无未来函数。
3. **正式选股评分与交易计划（`strategies/screener.py`）**：
   - 保留 `score_latest_bar_detail` 权重：**趋势 25% + 量额 20% + 板块 20% + 资金 15% + 形态 15% - 风险扣分 5%**（总分 0~100，`min_score = 60` 且 `close > ma20` 且 `close >= ma5 * 0.985`）。明确标注「评分不等于上涨概率」。
   - 保留三阶段筛选：全市场过滤（排除 ST、北交所等）-> 阶段1排序取前 60 -> 阶段2日线精筛 -> 阶段3最终精选（**每日目标 3~5 只，最多 5 只，不够可少选甚至空仓**）。
   - 保留 `build_trade_plan`：ATR 止损（1.5 * ATR14，限制在 3%~7%）、买入区间 `[0.99*C, 1.02*C]`、止盈 `2R`。
4. **风险控制与仓位计算（`risk/manager.py`）**：
   - 初始资金 10,000 元、单笔计划风险 **2%**、单票最大仓位 45%、最多 3 只持仓、最长持仓 5 个交易日、连续亏损保护、100 股整数倍及双边税费/滑点计算。
5. **自动驾驶与持仓诊断（`strategies/autopilot.py`, `strategies/position_advisor.py`）**：
   - 买入前状态机（A~G：等待买入/进入买入区间/条件确认/不追高/跌破区间/计划失效/重新评估）与 7 要素解释。
6. **模拟交易与回测/信号追踪（`trading/engine.py`, `backtest/engine.py`, `strategies/signal_tracker.py`）**：
   - 严格 T+1（当日买入 `avail_qty = 0`）、历史信号与实际交易严格分离、禁止真实券商下单。

---

## 四、免费行情接口 iPhone 直连评估

电脑版通过 AkShare 调用底层公开 HTTP/HTTPS 接口，iPhone 原生 `URLSession` **可直接请求**，无需云端中转服务器：

| 数据需求 | 推荐直连数据源 | iPhone 可行性与注意事项 |
|---|---|---|
| 全市场实时/收盘快照 | 东方财富 (`push2.eastmoney.com`) + 新浪 (`hq.sinajs.cn`) 备用 | **可行**。东财单次分页拉取全市场约 5000 只股票；需设置标准浏览器 `User-Agent`；新浪需带 `Referer: https://finance.sina.com.cn` 并处理 GBK 编码。需保留 600s 限流熔断机制。 |
| 个股/指数历史日线 | 东方财富 (`push2his.eastmoney.com`) + 腾讯 (`web.ifzq.gtimg.cn`) 备用 | **可行**。腾讯日线接口返回纯 JSON，对移动端极友好且抗限流强，建议作为日线主力/主力备用源。 |
| 大盘指数快照 | 东方财富 / 新浪 / 腾讯 | **可行**。单次请求即可获取上证/深证/创业板/沪深300/科创50。 |
| 板块热度与资金流 | 东方财富板块接口 (`push2.eastmoney.com`) | **可行**。需注意并发控制（建议串行或低并发限速请求，防止触发东财 IP 冷却）。 |
| 龙虎榜与营业部席位 | 东方财富数据中心 (`datacenter-web.eastmoney.com`) | **可行**。标准 JSON 接口，按需在查看龙虎榜页面时请求。 |
| AI 个股分析 | 本地规则引擎（离线免费）+ 可选用户自填 OpenAI 兼容 Key | **可行**。不依赖云端服务器，无月租；本地规则引擎默认可用。 |

> **iOS 网络注意点**：部分老旧新浪/腾讯 HTTP 接口需配置 `Info.plist` 的 `NSAppTransportSecurity` 或优先使用 `https://` 域名。

---

## 五、iOS 本地 SQLite 数据库设计

- **存储引擎**：推荐 **GRDB.swift**（支持 Swift `Codable`、WAL 模式、多线程读写队列、版本迁移），数据库文件存放于 App 沙盒 `Documents/mimi.db`，支持通过 iOS 系统分享面板导出 `.db` 备份文件。
- **核心表结构（兼容电脑版 27 张表语义，严格分离信号与实盘/模拟交易）**：
  1. **行情缓存层**：`daily_bars` `(code, date)`、`index_bars`、`stock_list`、`stock_industry`、`trade_calendar`、`sector_rank`、`data_log`。
  2. **选股与信号追踪层（独立于交易）**：`candidates`、`signal_history`（记录每日推荐与 T+1/T+3/T+5 追踪结果）、`intraday_alerts`、`lhb_history`、`autopilot_alerts`。
  3. **模拟账户层（独立于信号与个人持仓）**：`account`（默认 `initial_capital = 10000.0`）、`cash_ledger`、`orders`、`trades`、`positions`（含 `avail_qty` 控制 T+1）、`equity_curve`。
  4. **个人实盘记录层（我的持仓顾问，与信号/模拟隔离）**：`user_holdings`、`user_trade_actions`（手动录入自己的实际买卖操作，绝不触发真实券商下单）。
  5. **回测、复盘与配置**：`backtest_runs`、`backtest_trades`、`reports`、`ai_analysis`、`strategy_versions`、`kv`、`events`。

---

## 六、iOS 16.6 兼容性评估（iPhone 13 Pro Max）

- **部署目标（Deployment Target）**：设为 **iOS 16.0**，完美覆盖 iPhone 13 Pro Max（iOS 16.6）。
- **SwiftUI 与框架兼容性**：
  - ✅ 可用：`NavigationStack`（iOS 16+）、`Swift Charts`（iOS 16+ 原生 K 线与收益曲线图表）、`URLSession` async/await、`Grid`/`Table`。
  - ⚠️ **避坑**：不可使用 `@Observable` 宏（需 iOS 17+），必须使用 `ObservableObject` + `@Published` + `@StateObject`/`@ObservedObject`；不可使用 iOS 17+ 的新 `onChange(of:initial:_:)` 双参数写法。
- **TrollStore 安装兼容性**：
  - iPhone 13 Pro Max（A15 芯片）+ iOS 16.6 支持 TrollStore 永久签名安装，无 7 天过期限制、无需 Apple 开发者年费。
  - IPA 打包只需生成**未签名或 ad-hoc 签名的 Release `.app` -> `Payload/MimiAIStock.app` -> `.ipa`**，由 TrollStore 直接安装即可。

---

## 七、Windows 构建 IPA 的安全可靠方案（无 Mac）

- **技术事实澄清**：Windows 上**无法直接本地编译 SwiftUI / UIKit iOS 界面**，因为 `iPhoneOS.sdk`、SwiftUI、UIKit 仅随 macOS 版 Xcode 分发。
- **确定可行的零成本方案（Windows 主力开发 + GitHub Actions 免费云端打包）**：
  1. **Windows 本地开发与测试（90% 工作量）**：
     - 安装 **Swift for Windows** 工具链。
     - 将所有行情模型、技术指标、评分公式、风控、T+1 模拟交易、回测算法放在纯 Swift Package（`MimiCore`）中，在 Windows 本地直接运行 `swift test` 验证算法与 Python 版数值一致。
     - 在 Windows 使用 **XcodeGen** 配置文件（`project.yml`）管理 iOS 工程结构，无需手动维护 `.xcodeproj`。
  2. **GitHub Actions 免费 macOS Runner 自动编译 IPA**：
     - 推送代码到 GitHub 后，触发 `.github/workflows/build-ipa.yml`（使用 `macos-15` 或 `macos-14`）：
       - 运行 `xcodegen generate`
       - 运行 `xcodebuild -scheme MimiAIStock -configuration Release -sdk iphoneos -archivePath build/MimiAIStock.xcarchive archive CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO`
       - 打包 `Payload/MimiAIStock.app` 生成 `MimiAIStock.ipa` 并上传为 Workflow Artifact。
     - **费用说明**：GitHub 公开仓库（Public）macOS Runner **完全免费且不限时长**；私有仓库每月免费 2,000 分钟额度（macOS 按 10 倍消耗 = **每月 200 分钟免费编译时间**，单次构建约 3~5 分钟，足够日常开发且零月租）。
  3. **手机安装**：iPhone Safari 直接下载 GitHub Artifact 中的 `.ipa` -> 分享至 **TrollStore** 安装。

---

## 八、分阶段开发计划

- **阶段 0：Windows + GitHub Actions + TrollStore 链路验证（1~2 天）**
  - 建立独立子目录（如 `ios/MimiAIStock`），配置 `project.yml` 和 `.github/workflows/build-ipa.yml`。
  - 编译最小 SwiftUI 空壳 IPA，在 iPhone 13 Pro Max (iOS 16.6) 上通过 TrollStore 成功安装运行。
- **阶段 1：`MimiCore` 纯 Swift 算法库与数值对齐（3~5 天）**
  - 移植 `market_rules`、`indicators`、`screener`（25/20/20/15/15/5）、`risk/manager`（2% 风险）、`autopilot`（A~G 状态机）。
  - 在 Windows 本地跑通 `swift test`，并与 Python 版同组 K 线数据逐项对比（误差 < 1e-4）。
- **阶段 2：iOS 网络数据源与 GRDB 本地数据库（3~4 天）**
  - 实现东财/新浪/腾讯直连客户端（含熔断冷却、GBK/UTF-8 解析、超时重试）。
  - 完成 SQLite Schema 建表、WAL 模式配置及本地备份导出。
- **阶段 3：核心选股与行情 UI（4~5 天）**
  - 首页（大盘环境 + 精选状态）、股票推荐（收盘选股 3~5 只/空仓提示、7 要素详情、评分说明）、历史信号追踪页。
- **阶段 4：模拟交易与我的持仓顾问（4~5 天）**
  - 10,000 元模拟账户（T+1、100 股整数倍、交易流水、资金曲线）。
  - 「我的持仓顾问」（手动录入、操作记录、`user_holdings` 与 `signal_history` 严格分离）。
- **阶段 5：盘中监控、龙虎榜、回测与每日复盘（5~7 天）**
  - 盘中异动监控、龙虎榜、本地无未来函数回测与三轨评估、12 项每日复盘与可选 AI 接口配置。

---

## 九、重要风险与注意事项

1. **防误修改风险**：iOS 代码应放在独立目录（例如 `ios/`）或独立仓库，**严禁改动桌面版 Python 源码和现有 `database/mimi.db`**。
2. **行情接口限流风险**：东方财富 `push2` 接口在手机蜂窝/Wi-Fi 环境下若高频并发请求仍可能被临时封禁 IP，必须在 iOS 端严格实现「低并发队列 + 600 秒限流熔断 + 新浪/腾讯自动切换」。
3. **2% 风控参数一致性**：桌面端 `config/settings.json` 当前为 `0.03`，迁移 iOS 时务必以 **2%（0.02）** 为默认值，并在后续确认是否同步修正桌面端 `settings.json`。
4. **隐私与合规**：若使用 GitHub 公开仓库获取无限免费 macOS 构建时长，**切勿将个人 API Key 或实盘持仓数据提交到仓库**；个人数据仅存于手机本地 SQLite。
5. **iOS 16.6 API 限制**：开发时需在 `MimiCore` 和 `MimiApp` 中严格锁定 `iOS 16.0` 目标平台，避免误用 iOS 17+ API 导致编译失败或崩溃。
