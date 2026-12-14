import Charts
import SwiftUI

// MARK: - 1. AI 模型中心

struct AIModelCenterView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        List {
            Section("三大模型独立配置与状态") {
                NavigationLink {
                    MultiAIManagementView(vm: vm)
                } label: {
                    Label("GPT / Gemini / DeepSeek Pro 管理与测试", systemImage: "cpu")
                }

                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .jointResearch)
                } label: {
                    HStack {
                        Label("联合投研报告中心（28项深度报告）", systemImage: "doc.text.magnifyingglass")
                        Spacer()
                        Text("\(vm.jointReports.count) 份")
                            .font(.caption).foregroundColor(MimiTheme.accentBlue)
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            if let pm = vm.providerMetricsSummary {
                Section("当日调用、Token 与费用预算") {
                    LabeledContent("今日调用 / 失败", value: "\(pm.totalCalls) / \(pm.totalFailures)")
                    LabeledContent("缓存命中率", value: String(format: "%.1f%%", pm.cacheHitRatePct))
                    LabeledContent("Token 消耗", value: "\(pm.totalTokens)")
                    LabeledContent("估算费用 / 上限", value: String(format: "$%.4f / $%.2f", pm.totalCostUSD, pm.dailyBudgetUSD))
                    ForEach(pm.byProvider) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(row.provider) (\(row.modelId))").font(.caption.bold())
                            Text(String(format: "调用%d · 失败%d · %d tok · $%.4f · 均耗时%.0fms",
                                        row.calls, row.failures, row.totalTokens, row.costUSD, row.avgLatencyMs))
                                .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            if !row.lastError.isEmpty {
                                Text("最近错误：\(row.lastError)").font(.caption2).foregroundColor(MimiTheme.stockUp)
                            }
                        }
                    }
                }
                .listRowBackground(MimiTheme.bgCard)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("AI 模型中心")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.refreshMultiAIState() }
    }
}

// MARK: - 2. 智能监控中心

struct SmartMonitoringCenterView: View {
    @ObservedObject var vm: AppViewModel

    private var paperAlerts: [AccountPositionAlert] {
        Stage4MonitoringService.evaluatePositionAlerts(
            positions: vm.paperLedgerOutcome?.positions ?? [], accountType: .paper
        )
    }

    private var liveAlerts: [AccountPositionAlert] {
        Stage4MonitoringService.evaluatePositionAlerts(
            positions: vm.liveLedgerOutcome?.positions ?? [], accountType: .live
        )
    }

    var body: some View {
        List {
            Section("持仓止盈/止损与风险监控（分账户标明）") {
                if liveAlerts.isEmpty && paperAlerts.isEmpty {
                    Text("当前实盘与模拟持仓均未触发止损/止盈预警")
                        .font(.caption).foregroundColor(MimiTheme.textMuted)
                } else {
                    ForEach(liveAlerts + paperAlerts) { al in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(al.alertKind)
                                .font(.caption.bold())
                                .foregroundColor(al.severity == "高" ? MimiTheme.stockUp : MimiTheme.warnAmber)
                            Text(al.detail).font(.caption2)
                        }
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            Section("价格突破与 Top5 / 潜力股监控") {
                NavigationLink {
                    PriceAlertsSubView(vm: vm)
                } label: {
                    HStack {
                        Label("智能价格提醒规则", systemImage: "bell.badge.fill")
                        Spacer()
                        Text("\(vm.alertRules.count) 条").font(.caption).foregroundColor(MimiTheme.accentBlue)
                    }
                }
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .potentialPool)
                } label: {
                    HStack {
                        Label("潜伏机会与 Top5 监控池", systemImage: "radar")
                        Spacer()
                        Text("\(vm.potentialPool.count) 只").font(.caption).foregroundColor(MimiTheme.warnAmber)
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            Section("iOS 后台与云端任务说明") {
                Text("受 iOS 系统限制，App 关闭后无法保证本地全天候持续轮询；当前支持前台定时监控与系统 Background App Refresh 辅助刷新，全天候监控需独立云端服务部署（当前未接入外部云端任务）。")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
            }
            .listRowBackground(MimiTheme.bgCard)
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("智能监控中心")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 3. 市场与策略中心

struct MarketAndStrategyCenterView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        List {
            Section("全市场扫描与六大选股策略") {
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .funnelAndCoverage)
                } label: {
                    Label("市场环境与五层选股漏斗", systemImage: "chart.line.uptrend.xyaxis")
                }
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .sixStrategies)
                } label: {
                    Label("六大核心策略共振选股", systemImage: "square.grid.2x2")
                }
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .potentialPool)
                } label: {
                    Label("潜伏机会雷达（五态分级）", systemImage: "scope")
                }
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .safeBuy)
                } label: {
                    Label("安心买入七项检查（S/A/B/C）", systemImage: "checkmark.shield")
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            Section("策略排行榜与失效检测") {
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .strategyPerf)
                } label: {
                    Label("六大策略历史表现排行榜", systemImage: "list.number")
                }
                NavigationLink {
                    SignalEvalSubView(vm: vm)
                } label: {
                    Label("策略实战评估中心", systemImage: "waveform.path.ecg")
                }
            }
            .listRowBackground(MimiTheme.bgCard)
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("市场与策略中心")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. AI 推荐成绩单

struct AIReportCardCenterView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        List {
            Section("大模型历史胜率与收益对比") {
                NavigationLink {
                    AIModelArenaView(vm: vm)
                } label: {
                    Label("AI 模型竞技场（GPT / Gemini / DS）", systemImage: "trophy")
                }
                NavigationLink {
                    QuantV2HubView(vm: vm, initialTab: .strategyPerf)
                } label: {
                    Label("六大策略 1/3/5 日表现对比", systemImage: "chart.bar")
                }
            }
            .listRowBackground(MimiTheme.bgCard)
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("AI 推荐成绩单")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. 回测中心

struct BacktestCenterView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        List {
            Section("策略回测与多市场环境验证") {
                NavigationLink {
                    BacktestSubView(vm: vm)
                } label: {
                    Label("历史回测（A/B/C 对比）", systemImage: "chart.bar.xaxis")
                }
                NavigationLink {
                    StrategyLabView(vm: vm)
                } label: {
                    Label("量化策略实验室（样本外防过拟合）", systemImage: "flask")
                }
                NavigationLink {
                    ModelSelfEvalSubView(vm: vm)
                } label: {
                    Label("模型自我评估与实验", systemImage: "cpu")
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            if !vm.strategyPerfStats.isEmpty {
                Section("AI 辅助策略优化建议（需人工审批，不自动改正式规则）") {
                    let proposals = Stage5BacktestValidationService.generateOptimizationProposals(stats: vm.strategyPerfStats)
                    ForEach(proposals) { p in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.strategyName).font(.caption.bold())
                            Text(p.overfitWarning).font(.caption2).foregroundColor(MimiTheme.warnAmber)
                            Text(p.suggestedAdjustment).font(.caption2).foregroundColor(MimiTheme.textMuted)
                        }
                    }
                }
                .listRowBackground(MimiTheme.bgCard)
            }
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("回测中心")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 6. AI 复盘中心

struct AIReviewCenterView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        List {
            Section("市场与交易复盘") {
                NavigationLink {
                    DailyReviewSubView(vm: vm)
                } label: {
                    Label("每日市场自动复盘", systemImage: "calendar")
                }
                NavigationLink {
                    WeeklyButlerView(vm: vm)
                } label: {
                    Label("每周智能交易管家复盘", systemImage: "shield.checkered")
                }
                NavigationLink {
                    TradeReviewsSwipeListView(vm: vm, accountType: .live)
                } label: {
                    HStack {
                        Label("实盘交易复盘（支持左滑删除）", systemImage: "briefcase")
                        Spacer()
                        Text("\(vm.liveReviews.count) 条").font(.caption).foregroundColor(MimiTheme.warnAmber)
                    }
                }
                NavigationLink {
                    TradeReviewsSwipeListView(vm: vm, accountType: .paper)
                } label: {
                    HStack {
                        Label("模拟交易复盘（支持左滑删除）", systemImage: "arrow.left.arrow.right")
                        Spacer()
                        Text("\(vm.paperReviews.count) 条").font(.caption).foregroundColor(MimiTheme.accentBlue)
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("AI 复盘中心")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 7. 账户与资产分析

struct AccountAnalyticsCenterView: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedAcct: TradeAccountType = .paper

    private var outcome: AccountReplayOutcome? {
        selectedAcct == .paper ? vm.paperLedgerOutcome : vm.liveLedgerOutcome
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("账户选择", selection: $selectedAcct) {
                Text("模拟账户").tag(TradeAccountType.paper)
                Text("实盘账户").tag(TradeAccountType.live)
            }
            .pickerStyle(.segmented)
            .padding()
            .background(MimiTheme.bgCard)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let d = outcome?.dashboard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(selectedAcct.displayName)风险敞口与集中度")
                                .font(.subheadline.bold())
                            Text(String(format: "总资产 ¥%.2f · 仓位比例 %.1f%% · 最大回撤 %.2f%% · 连亏最大 %d 次",
                                        d.totalAssets, d.positionRatioPct, d.maxDrawdownPct, d.maxLossStreak))
                                .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            if d.currentStreak <= -2 {
                                Text("连续亏损提醒：当前已连续亏损 \(-d.currentStreak) 笔，建议降低仓位或暂停开仓复盘！")
                                    .font(.caption2.bold()).foregroundColor(MimiTheme.stockUp)
                            }
                        }
                        .cardStyle()
                    }
                    TradeStatisticsAndCurveView(outcome: outcome)
                }
                .padding()
            }
            .background(MimiTheme.bgMain)
        }
        .navigationTitle("账户与资产分析")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 9. 数据管理中心

struct DataManagementCenterView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var stage0Store: Stage0SQLiteStore
    @State private var dbHealth: DBHealthReport? = nil
    @State private var exportedCSV: String = ""
    @State private var exportTitle: String = ""
    @State private var showExportSheet: Bool = false
    @State private var logs: [OperationLogEntry] = []

    var body: some View {
        List {
            Section("备份、恢复与完整性") {
                NavigationLink {
                    BackupSubView(vm: vm, stage0Store: stage0Store)
                } label: {
                    Label("自动/手动备份与数据恢复", systemImage: "externaldrive.fill")
                }

                Button("执行数据库完整性与重复记录检查") {
                    if let db = vm.db {
                        dbHealth = DataManagementService.checkDatabaseHealth(db: db)
                    }
                }

                if let h = dbHealth {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(h.integrityMessage)
                            .font(.caption.bold())
                            .foregroundColor(h.integrityOk ? MimiTheme.okGreen : MimiTheme.stockUp)
                        Text("\(h.duplicateDetail) · 共 \(h.totalTables) 张表 · \(h.checkedAt)")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            Section("CSV 数据导出") {
                Button("导出全部成交记录（实盘+模拟 CSV）") {
                    if let db = vm.db {
                        exportTitle = "成交记录 CSV"
                        exportedCSV = DataManagementService.exportTradesCSV(db: db)
                        showExportSheet = true
                    }
                }
                Button("导出 AI 联合投研报告（CSV）") {
                    if let db = vm.db {
                        exportTitle = "AI 投研报告 CSV"
                        exportedCSV = DataManagementService.exportJointReportsCSV(db: db)
                        showExportSheet = true
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)

            Section("最近操作日志（\(logs.count)）") {
                if logs.isEmpty {
                    Text("暂无系统事件日志").font(.caption).foregroundColor(MimiTheme.textMuted)
                } else {
                    ForEach(logs.prefix(20)) { log in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("[\(log.level)] \(log.ts)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                            Text(log.message).font(.caption2)
                        }
                    }
                }
            }
            .listRowBackground(MimiTheme.bgCard)
        }
        .scrollContentBackground(.hidden)
        .background(MimiTheme.bgMain)
        .navigationTitle("数据管理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if let db = vm.db {
                logs = DataManagementService.fetchOperationLogs(db: db)
            }
        }
        .sheet(isPresented: $showExportSheet) {
            NavigationStack {
                ScrollView {
                    Text(exportedCSV)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .padding()
                }
                .navigationTitle(exportTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        ShareLink(item: exportedCSV) {
                            Label("分享/保存", systemImage: "square.and.arrow.up")
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("关闭") { showExportSheet = false }
                    }
                }
            }
        }
    }
}

// MARK: - 10. 系统设置中心

struct SystemSettingsCenterView: View {
    @ObservedObject var vm: AppViewModel
    @AppStorage("app_appearance_mode") private var appearanceMode: String = "system"

    var body: some View {
        Form {
            Section("外观主题（支持 iOS 浅色 / 深色模式）") {
                Picker("显示模式", selection: $appearanceMode) {
                    Text("跟随系统").tag("system")
                    Text("专业浅色").tag("light")
                    Text("金融深色").tag("dark")
                }
                .pickerStyle(.segmented)
            }

            if let auto = vm.automation {
                Section("行情数据源与自动刷新") {
                    NavigationLink {
                        MarketAutomationSubView(auto: auto)
                    } label: {
                        Label("行情刷新与数据源设置", systemImage: "antenna.radiowaves.left.and.right")
                    }
                }
            }

            Section("选股与风控核心规则（受保护）") {
                LabeledContent("正式精选门槛", value: "80.0 分（最多 5 只，不凑数）")
                LabeledContent("单笔计划风险", value: "2.0%（平衡型）")
                LabeledContent("实盘自动交易", value: "禁止（需人工录入确认）")
                LabeledContent("系统版本", value: "v2.0 (iPhone 原生控制中心)")
            }

            Section("系统诊断与健康检查") {
                NavigationLink {
                    SystemDiagSubView(vm: vm)
                } label: {
                    Label("系统健康与连通性诊断", systemImage: "stethoscope")
                }
            }
        }
        .navigationTitle("系统设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}
