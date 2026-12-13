# 咪咪 AI 选股系统 — iOS 完整迁移总控计划（IOS_MIGRATION_MASTER_PLAN）

最后更新：2026-12-13  
总目标：以 Windows 电脑版为完整蓝本，自主连续完成 **Batch A → B → C → D → E** 迁移至 iPhone 原生 App（iOS 16.0+，TrollStore 安装，本地 SQLite，红涨绿跌，10,000 元模拟资金，2% 单笔风险，禁止真实下单）。

---

## 一、已完成基线（不重复开发）
- [x] **阶段 0**（`ece7423`）：独立 `ios/` 工程骨架、Stage 0 SQLite 测试、GitHub Actions 无签名 IPA 流水线
- [x] **阶段 1**（`27014c4`, `e0090c2`）：`MarketRules`、`TechnicalIndicators`、`StockScorer`（25/20/20/15/15/5）、`TradePlanner`（2%风险/2R止盈）、`StockSelectionEngine`（最多5只/允许空仓）及 32+1 组 Python/Swift 对照测试（CI Run #3 全部通过）
- [x] **Batch A**（`00fb652`, `d47df40`）：27 张表 + 6 索引 `MimiDatabase`、东财/新浪/腾讯直连 `MarketDataProvider`（600s 熔断）、`MarketRepository`、`HealthCheckService`、`MarketAutomationService`（自动刷新/断网缓存/恢复/BGAppRefreshTask）、红涨绿跌首页与设置页

---

## 二、当前与后续批次任务清单

### Batch A 修复与验收（进行中）
- [x] 修复 `MarketRepository.indexSpot` 并发去重锁竞态（`inFlightIndexTask` 原子检查与赋值）
- [ ] 推送并确认 GitHub Actions `swift test --parallel` 与 IPA 构建全部通过

### Batch B：全市场扫描 / 板块资金 / 自动驾驶 / 历史信号追踪（待开始）
- [ ] `SectorAnalyzer.swift`：东财/同花顺行业概念板块与资金净流入评分（涨幅50%+资金30%+涨跌比20%）落库 `sector_rank`
- [ ] `AutopilotEngine.swift`：大盘环境分级（适合操作/谨慎操作/不适合操作）、买入前状态机（A~G）与 7 要素解释、明日 3~5 只精选观察名单
- [ ] `FullMarketScreenerService.swift`：两阶段全市场扫描（`spotPage` 分页拉取 -> 初筛排序前 60 -> 批量拉取日线 -> 指标与评分 -> 精选最多 5 只 -> 落库 `candidates`）
- [ ] `SignalTrackerService.swift`：自动保存前 20 候选至 `signal_history`，基于真实日线追踪 T+1/T+3/T+5 收益、止盈止损命中及买入区间有效性
- [ ] UI：「股票推荐」完整页面（精选卡片、7 要素详情、K 线/指标明细、历史信号追踪子页、板块资金子页）
- [ ] 对照测试：Python vs Swift 自动驾驶 A~G、板块评分、信号追踪单元测试

### Batch C：10,000 元 T+1 模拟账户 / 个人持仓顾问（待开始）
- [ ] `PaperTradingEngine.swift`：10,000 元初始化/重置、买单冻结/成交/撤单、T+1（`avail_qty`）、100 股整数倍、双边税费滑点、防重复持仓、市值重估与资金曲线 `equity_curve`
- [ ] `PositionAdvisorService.swift`：个人持仓录入（手动 + iOS `Vision` 离线 OCR 截图识别）、加减仓/止盈止损操作记录（`user_holdings` + `user_trade_actions`，与信号/模拟表严格分离）、7 要素操作建议
- [ ] UI：「我的持仓」完整页面 & 「交易记录」完整页面（含 Swift Charts 收益曲线）
- [ ] 对照测试：T+1、涨跌停拒买/拒卖、税费、2% 仓位、三轨隔离单元测试

### Batch D：盘中监控 / 龙虎榜 / 一年回测 / ABC 对比 / 评估复盘 / 规则 AI（待开始）
- [ ] `IntradayMonitorService.swift`：交易时段（含集合竞价/模拟演练）异动扫描、本地通知提醒、落库 `intraday_alerts`
- [ ] `LHBAnalyzerService.swift`：东财龙虎榜日榜 + 前五买入/卖出营业部席位分析（机构净买/分歧度）+ T+1/3/5 追踪
- [ ] `BacktestEngine.swift` & `StrategyEvaluator.swift`：无未来函数 1 年历史回测、ABC 三策略对比、理论/计划模拟/实际模拟三轨统计
- [ ] `DailyReviewService.swift` & `RuleAIAnalyzer.swift`：12 项每日复盘报告生成与 Markdown 导出 + 本地规则引擎（可选用户自填 OpenAI Key）
- [ ] UI：补齐盘中监控、龙虎榜、历史回测与 ABC 对比、策略评估与每日复盘页面
- [ ] 对照测试：回测引擎与评估器 Python/Swift 对照测试

### Batch E：全量回归与最终 IPA 交付（待开始）
- [ ] 运行 Windows 29 项 `pytest` + 全部 Swift 对照与集成测试
- [ ] 核查全部页面红涨绿跌、无虚假数据、数据源/时间/状态标注、iOS 16.6 兼容
- [ ] GitHub Actions 生成最终版 IPA 并验证 Artifact

---

## 三、已知问题与风险记录
1. 东财 `clist/get` 与 `push2his` 在高频请求时会主动断开连接，已通过 600s 熔断自动切换新浪/腾讯兜底。
2. 电脑版 `settings.json` 当前 `risk_per_trade=0.03`，iOS 端统一严格使用 `0.02`。
