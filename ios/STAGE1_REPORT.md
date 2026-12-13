# 咪咪 AI 选股系统 iOS 原生版 — 阶段 1 交付与验收报告

完成时间：2026-12-13  
当前状态：**本地算法与对照基准已完成，待推送 GitHub Actions 执行 Swift 测试与 Stage 1 IPA 云端编译**

---

## 1. 新增与修改文件清单

### 新增文件
- `ios/STAGE1_ALGORITHM_AUDIT.md` — 阶段 1 迁移前电脑版源码审计报告
- `ios/STAGE1_REPORT.md` — 本交付报告
- `ios/MimiAIStock/Package.swift` — `MimiCore` 与 `MimiCoreTests` Swift Package 配置
- `ios/MimiAIStock/Sources/Core/MarketRules.swift` — A 股基础交易规则
- `ios/MimiAIStock/Sources/Core/TechnicalIndicators.swift` — 纯 Double 技术指标计算引擎
- `ios/MimiAIStock/Sources/Core/StockScorer.swift` — 正式选股评分算法（25/20/20/15/15/5）
- `ios/MimiAIStock/Sources/Core/TradePlanner.swift` — ATR 止损、2R 止盈与 2% 单笔风控仓位计算
- `ios/MimiAIStock/Sources/Core/StockSelectionEngine.swift` — 本地选股总入口（最多 5 只，允许空仓）
- `ios/MimiAIStock/Tests/MimiCoreTests/parity_fixtures.json` — Python 原版生成的 32 组标准对照测试样本
- `ios/MimiAIStock/Tests/MimiCoreTests/MimiCoreParityTests.swift` — Swift XCTest 逐项对照测试（精度 `< 1e-4`）

### 修改文件（仅限 `ios/` 与 CI 工作流，未改动任何桌面端业务文件与数据库）
- `ios/MimiAIStock/Sources/ContentView.swift` — 升级为深色金融终端首页 + 5 栏底部导航（首页 / 股票推荐 / 我的持仓 / 交易记录 / 设置），保留阶段 0 SQLite 持久化测试卡片
- `ios/MimiAIStock/project.yml` — 版本升级为 `0.2.0 (Build 2)`
- `.github/workflows/build-ipa.yml` — 新增 `swift test --parallel` 门禁，输出 `MimiAIStock-Stage1.ipa`

---

## 2. Python 与 Swift 模块迁移对应关系

| 电脑版 Python 模块 | iOS Swift 模块 | 说明 |
|---|---|---|
| `core/market_rules.py` | `Sources/Core/MarketRules.swift` | 前导零代码、主板/创业/科创/北交所/ST涨跌幅、ROUND_HALF_UP、100股整手、T+1、停牌/涨跌停、交易时段 |
| `strategies/indicators.py` | `Sources/Core/TechnicalIndicators.swift` | MA(5/10/20/60)、EMA(12/26/9)、MACD、RSI(14)、ATR(14)、KDJ(9)、BOLL(20,2)、量比、20日高点、均线斜率 |
| `strategies/screener.py` (`score_latest_bar_detail`) | `Sources/Core/StockScorer.swift` | 严格保留 25/20/20/15/15/5 权重公式、阈值与扣分逻辑；未替代为实验性 `scoring_v2.py` |
| `strategies/screener.py` (`build_trade_plan`) + `risk/manager.py` | `Sources/Core/TradePlanner.swift` | 1.5×ATR 止损（限 3%~7%）、2R 止盈、买入区间、费用预留、100股整数倍 |
| `strategies/screener.py` (`StrongStockScreener.scan`) | `Sources/Core/StockSelectionEngine.swift` | 过滤 ST/北交所/停牌/异常值、排序、最多 5 只、不足允许少选或 0 只 |

---

## 3. 评分公式及配置差异说明

- **评分公式**：与电脑版 `score_latest_bar_detail` 完全一致（趋势 25% + 量价 20% + 板块 20% + 资金 15% + 形态 15% - 风险扣分 5% 基准），`min_score = 60.0`。
- **单笔风险配置差异**：
  - 电脑版 `config/settings.py` 默认为 `0.02`（2%），但 `config/settings.json` 覆盖为 `0.03`（3%）。按要求**未修改电脑版**。
  - iOS 版 `AccountRiskConfig.riskPerTrade` 严格采用用户确认的 **`0.02`（2%）**，初始模拟资金 `10,000.0` 元。

---

## 4. Python / Swift 对照测试设计

- 已使用电脑版 Python 实际引擎生成 **32 组标准测试样本**（`parity_fixtures.json`），覆盖：
  - 正常上涨、温和上涨、震荡、下跌、超买扣分、长上影线
  - 数据不足（15 日）、边界（20 日 / 25 日 / 120 日）
  - 停牌（`volume == 0`）、一字平盘（`high == low`）、缺失换手率（`NaN`）、无板块排名（`None`）
  - 主板/创业板(300)/科创板(688)/ST(5%)/北交所(830)/前导零代码(`000001`/`000009`)
  - 高价股/低价股/超高价股 100 股整数倍与 2% 风险仓位计算
- **本地运行情况**：
  - **Windows 电脑版原有测试**：已运行 `.venv\Scripts\pytest.exe -q`，结果 **`29 passed in 1.15s`**（零回归）。
  - **Swift 核心测试（`MimiCoreTests`）**：本机 Windows 未安装 Swift 工具链，因此已配置在 `.github/workflows/build-ipa.yml` 中由 macOS Runner 自动执行 `swift test --parallel`（作为 IPA 打包前置门禁）。

---

## 5. GitHub Actions IPA 构建与交付说明

- **保留记录**：阶段 0 本地提交 `ece7423` 与备份 `backups/*_pre_stage0.*` 均完整保留。
- **下一步操作**：将本仓库 `main` 分支推送至您的**私有 GitHub 仓库**后，Actions 将自动执行：
  1. `swift test --parallel`（运行全部 32+ 组 Python/Swift 对照测试）
  2. `xcodegen generate` + `xcodebuild archive`（无签名 `arm64` Release）
  3. 输出 Artifact **`MimiAIStock-Stage1-IPA`**（`MimiAIStock-Stage1.ipa`）供 TrollStore 安装测试。
