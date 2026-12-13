import SwiftUI

struct MineView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var stage0Store: Stage0SQLiteStore

    var body: some View {
        NavigationStack {
            List {
                // 1. 策略与复盘
                Section("策略验证与复盘") {
                    NavigationLink {
                        BacktestSubView(vm: vm)
                    } label: {
                        Label("历史回测（A/B/C 对比）", systemImage: "chart.bar.xaxis")
                    }

                    NavigationLink {
                        SignalEvalSubView(vm: vm)
                    } label: {
                        Label("AI 实战评估与历史信号", systemImage: "scope")
                    }

                    NavigationLink {
                        DailyReviewSubView(vm: vm)
                    } label: {
                        Label("每日交易复盘", systemImage: "doc.text.magnifyingglass")
                    }
                }
                .listRowBackground(MimiTheme.bgCard)

                // 2. DeepSeek 与行情设置
                Section("AI 模型与行情设置") {
                    NavigationLink {
                        DeepSeekSettingsView(vm: vm)
                    } label: {
                        HStack {
                            Label("DeepSeek 官方 API", systemImage: "brain.head.profile")
                            Spacer()
                            Text(vm.deepSeekConfigured ? "已配置" : "未配置")
                                .font(.caption)
                                .foregroundColor(vm.deepSeekConfigured ? MimiTheme.okGreen : MimiTheme.warnAmber)
                        }
                    }

                    if let auto = vm.automation {
                        NavigationLink {
                            MarketAutomationSubView(auto: auto)
                        } label: {
                            Label("行情刷新设置", systemImage: "antenna.radiowaves.left.and.right")
                        }
                    }
                }
                .listRowBackground(MimiTheme.bgCard)

                // 3. 数据备份与系统诊断
                Section("数据与系统") {
                    NavigationLink {
                        BackupSubView(vm: vm, stage0Store: stage0Store)
                    } label: {
                        HStack {
                            Label("数据备份与恢复", systemImage: "externaldrive.fill")
                            Spacer()
                            Text("\(vm.tableCounts.count)/27 表")
                                .font(.caption)
                                .foregroundColor(MimiTheme.okGreen)
                        }
                    }

                    NavigationLink {
                        SystemDiagSubView(vm: vm)
                    } label: {
                        Label("系统诊断与遥测", systemImage: "stethoscope")
                    }
                }
                .listRowBackground(MimiTheme.bgCard)
            }
            .scrollContentBackground(.hidden)
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - 1. DeepSeek 官方 API 设置（Keychain 安全存储 + 费用控制）

private struct DeepSeekSettingsView: View {
    @ObservedObject var vm: AppViewModel
    @State private var apiKeyInput: String = ""
    @State private var selectedModel: String = DeepSeekModelOption.flash.rawValue
    @State private var callLimit: Int = 15
    @State private var tokenLimit: Int = 50_000
    @State private var autoFormal: Bool = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 密钥管理卡片
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("DeepSeek API Key（Keychain 安全存储）")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Spacer()
                        Text(vm.deepSeekMaskedKey)
                            .font(.caption.monospaced())
                            .foregroundColor(vm.deepSeekConfigured ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    }

                    SecureField("输入 sk-... 密钥（仅存入 iOS Keychain）", text: $apiKeyInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(MimiTheme.bgMain)
                        .cornerRadius(8)
                        .foregroundColor(.white)

                    HStack(spacing: 10) {
                        Button("保存至 Keychain") {
                            if vm.saveDeepSeekAPIKey(apiKeyInput) {
                                apiKeyInput = ""
                            }
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)

                        Button {
                            Task { await vm.testDeepSeekConnection() }
                        } label: {
                            if vm.isTestingDeepSeek {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Text("测试连接")
                            }
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)
                        .disabled(vm.isTestingDeepSeek)

                        Spacer()

                        if vm.deepSeekConfigured {
                            Button("删除 Key") {
                                vm.deleteDeepSeekAPIKey()
                            }
                            .font(.caption.bold())
                            .foregroundColor(MimiTheme.stockUp)
                        }
                    }

                    if !vm.deepSeekTestMessage.isEmpty {
                        Text(vm.deepSeekTestMessage)
                            .font(.caption)
                            .foregroundColor(vm.deepSeekTestMessage.contains("成功") || vm.deepSeekTestMessage.contains("保存") ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    }
                }
                .cardStyle()

                // 模型与费用上限卡片
                VStack(alignment: .leading, spacing: 10) {
                    Text("模型与费用控制")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    Divider().background(MimiTheme.border)

                    HStack {
                        Text("DeepSeek 模型")
                            .font(.footnote)
                            .foregroundColor(.white)
                        Spacer()
                        Picker("模型", selection: $selectedModel) {
                            ForEach(DeepSeekModelOption.allCases, id: \.rawValue) { opt in
                                Text(opt.displayName).tag(opt.rawValue)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    Toggle("全市场扫描后自动分析正式精选 (3~5只)", isOn: $autoFormal)
                        .font(.footnote)
                        .foregroundColor(.white)
                        .tint(MimiTheme.accentBlue)

                    Stepper("每日调用上限：\(callLimit) 次", value: $callLimit, in: 1...100, step: 5)
                        .font(.footnote)
                        .foregroundColor(.white)

                    Stepper("每日 Token 上限：\(tokenLimit / 1000)k", value: $tokenLimit, in: 10_000...500_000, step: 10_000)
                        .font(.footnote)
                        .foregroundColor(.white)

                    Button("保存费用与模型设置") {
                        let cfg = DeepSeekBudgetConfig(
                            model: selectedModel,
                            dailyCallLimit: callLimit,
                            dailyTokenLimit: tokenLimit,
                            autoAnalyzeFormalPicks: autoFormal
                        )
                        vm.saveDeepSeekBudgetConfig(cfg)
                        vm.deepSeekTestMessage = "模型与费用上限配置已保存"
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(MimiTheme.accentBlue)
                    .foregroundColor(.white)
                    .cornerRadius(8)
                }
                .cardStyle()

                // 今日用量与隐私说明卡片
                VStack(alignment: .leading, spacing: 8) {
                    Text("今日用量与隐私保护")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    Divider().background(MimiTheme.border)
                    InfoRow(label: "直连地址", value: DeepSeekService.officialEndpoint)
                    InfoRow(label: "今日调用次数", value: "\(vm.deepSeekUsage.calls) / \(vm.deepSeekConfig.dailyCallLimit) 次")
                    InfoRow(label: "今日消耗 Token", value: "\(vm.deepSeekUsage.totalTokens) / \(vm.deepSeekConfig.dailyTokenLimit)")
                    InfoRow(label: "估算费用", value: String(format: "¥%.4f ($%.5f)", vm.deepSeekUsage.estimatedCostRMB, vm.deepSeekUsage.estimatedCostUSD))
                    Text("隐私声明：直连 DeepSeek 官方 HTTPS 接口，不使用第三方中转。仅发送必要的脱敏股票代码、价格、量化评分与分析上下文；API Key 仅存于 iOS Keychain，绝不写入源码、SQLite 或日志。")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                }
                .cardStyle()
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("DeepSeek 设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            vm.refreshDeepSeekState()
            selectedModel = vm.deepSeekConfig.model
            callLimit = vm.deepSeekConfig.dailyCallLimit
            tokenLimit = vm.deepSeekConfig.dailyTokenLimit
            autoFormal = vm.deepSeekConfig.autoAnalyzeFormalPicks
        }
    }
}

// MARK: - 2. 历史回测

private struct BacktestSubView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("一年无未来函数回测（ABC 对比）")
                            .font(.headline).foregroundColor(.white)
                        Spacer()
                        Button {
                            Task { await vm.runABCBacktest() }
                        } label: {
                            if vm.isBacktesting {
                                ProgressView().scaleEffect(0.85)
                            } else {
                                Label("运行对比", systemImage: "play.fill")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                            }
                        }
                        .disabled(vm.isBacktesting)
                    }
                    Text("严格遵循 T+1、涨跌停、100股整手、万2.5佣金、印花税与 0.1% 滑点。")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
                .cardStyle()

                ForEach(vm.abcOutcomes, id: \.metrics.strategyKey) { out in
                    let m = out.metrics
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("策略 \(m.strategyKey)" + (m.strategyKey == "A" ? "（原版综合评分）" : m.strategyKey == "B" ? "（高胜率精选）" : "（板块龙头回踩）"))
                                .font(.subheadline.bold()).foregroundColor(.white)
                            Spacer()
                            Text(String(format: "%+.2f%%", m.totalReturnPct))
                                .font(.subheadline.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.pnlColor(m.totalReturnPct))
                        }
                        HStack {
                            Text("终值 ¥\(String(format: "%.0f", m.finalEquity))")
                            Spacer()
                            Text("胜率 \(String(format: "%.1f%%", m.winRatePct))")
                            Spacer()
                            Text("回撤 \(String(format: "%.2f%%", m.maxDrawdownPct))")
                            Spacer()
                            Text("\(m.tradeCount)笔")
                        }
                        .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("历史回测")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 3. AI 实战评估与历史信号

private struct SignalEvalSubView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let ev = vm.evalReport {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("三轨分离策略评估")
                            .font(.headline).foregroundColor(.white)
                        Divider().background(MimiTheme.border)
                        Text("1. 理论信号：共 \(ev.theoretical.total) 条 · 已追踪 \(ev.theoretical.tracked) · 上涨率 \(String(format: "%.1f%%", ev.theoretical.upRatioPct)) · 均收益 \(String(format: "%+.2f%%", ev.theoretical.avgRetPct))")
                        Text("2. 计划模拟：合格 \(ev.plannedSim.eligible) 条 · 胜率 \(String(format: "%.1f%%", ev.plannedSim.winRatePct)) · 扣费均收益 \(String(format: "%+.2f%%", ev.plannedSim.avgNetRetPct))")
                        Text("3. 模拟实盘：\(ev.actualPaper.tradeCount) 笔 · 胜率 \(String(format: "%.1f%%", ev.actualPaper.winRatePct)) · 累计 \(String(format: "%+.2f%%", ev.actualPaper.cumReturnPct))")
                    }
                    .font(.caption).foregroundColor(MimiTheme.textMuted)
                    .cardStyle()
                }

                HStack {
                    Text("历史信号台账（共 \(vm.signalHistory.count) 条）")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    Spacer()
                    Button("追踪收益") {
                        Task { await vm.trackPendingSignals() }
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(MimiTheme.border).foregroundColor(.white).cornerRadius(6)
                }

                ForEach(vm.signalHistory.prefix(30)) { sig in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("\(sig.code) \(sig.name)")
                                .font(.subheadline.bold()).foregroundColor(.white)
                            Spacer()
                            Text("\(sig.tradeDate) · \(String(format: "%.1f", sig.score))分")
                                .font(.caption).foregroundColor(MimiTheme.accentBlue)
                        }
                        HStack(spacing: 12) {
                            Text(String(format: "信号价 %.2f", sig.price))
                            Text("T+1: \(sig.ret1d.map { String(format: "%+.2f%%", $0) } ?? "--")")
                                .foregroundColor(sig.ret1d.map { MimiTheme.pnlColor($0) } ?? MimiTheme.textMuted)
                            Text("T+5: \(sig.ret5d.map { String(format: "%+.2f%%", $0) } ?? "--")")
                                .foregroundColor(sig.ret5d.map { MimiTheme.pnlColor($0) } ?? MimiTheme.textMuted)
                            Spacer()
                            Text(sig.trackStatus)
                        }
                        .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                    }
                    .padding(12).background(MimiTheme.bgCard).cornerRadius(10)
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("AI实战评估与信号")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. 每日复盘

private struct DailyReviewSubView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button("生成今日量化复盘") { vm.generateDailyReview() }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)

                    Button("DeepSeek 复盘点评") {
                        Task { await vm.summarizeDailyReviewWithDeepSeek() }
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)
                    .disabled(vm.dailyReviewMarkdown.isEmpty)
                }

                if !vm.dailyReviewAI.isEmpty {
                    Text(vm.dailyReviewAI)
                        .font(.caption)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                }

                if !vm.dailyReviewMarkdown.isEmpty {
                    Text(vm.dailyReviewMarkdown)
                        .font(.caption.monospaced())
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                } else {
                    Text("点击「生成今日量化复盘」汇总大盘、候选、模拟成交与风险总结。")
                        .font(.caption).foregroundColor(MimiTheme.textMuted)
                        .cardStyle()
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("每日复盘")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. 行情刷新 / 备份 / 系统诊断

private struct MarketAutomationSubView: View {
    @ObservedObject var auto: MarketAutomationService

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("前台自动刷新行情", isOn: $auto.autoRefreshEnabled)
                    .font(.subheadline).foregroundColor(.white).tint(MimiTheme.accentBlue)
                HStack {
                    Text("刷新间隔").font(.subheadline).foregroundColor(.white)
                    Spacer()
                    Picker("刷新间隔", selection: $auto.refreshIntervalSeconds) {
                        Text("15 秒").tag(TimeInterval(15))
                        Text("30 秒").tag(TimeInterval(30))
                        Text("60 秒").tag(TimeInterval(60))
                        Text("120 秒").tag(TimeInterval(120))
                    }
                    .pickerStyle(.menu)
                }
                Text("断网时保留最后一次有效数据并标明延迟/过期，恢复后自动补齐。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            }
            .cardStyle()
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("行情设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct BackupSubView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var stage0Store: Stage0SQLiteStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("本地数据库（mimi.db）").font(.headline).foregroundColor(.white)
                        Spacer()
                        Text("\(vm.tableCounts.count)/27 表").font(.caption.bold()).foregroundColor(MimiTheme.okGreen)
                    }
                    HStack(spacing: 12) {
                        Button("立即备份数据库") { vm.createBackup() }
                            .font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                        Button("刷新统计") { vm.refreshLocalDiagnostics() }
                            .font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)
                    }
                    if !vm.backupMessage.isEmpty {
                        Text(vm.backupMessage).font(.caption).foregroundColor(MimiTheme.okGreen)
                    }
                    ForEach(vm.backups.prefix(3), id: \.path) { url in
                        HStack {
                            Text(url.lastPathComponent).font(.caption2).foregroundColor(.white)
                            Spacer()
                            ShareLink(item: url) {
                                Label("导出", systemImage: "square.and.arrow.up").font(.caption2.bold()).foregroundColor(MimiTheme.accentBlue)
                            }
                        }
                    }
                }
                .cardStyle()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("阶段 0 独立测试库").font(.subheadline.bold()).foregroundColor(.white)
                        Spacer()
                        Text("共 \(stage0Store.records.count) 条").font(.caption).foregroundColor(MimiTheme.accentBlue)
                    }
                    Button("写入 Stage 0 测试记录") { stage0Store.insertTestRecord() }
                        .font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(MimiTheme.border).foregroundColor(.white).cornerRadius(8)
                }
                .cardStyle()
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("数据备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SystemDiagSubView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("系统健康检查").font(.headline).foregroundColor(.white)
                    Divider().background(MimiTheme.border)
                    ForEach(vm.healthItems) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: item.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundColor(item.ok ? MimiTheme.okGreen : MimiTheme.warnAmber)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(item.name).font(.footnote.bold()).foregroundColor(.white)
                                    Spacer()
                                    Text(item.status).font(.caption.bold()).foregroundColor(item.ok ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                }
                                Text(item.detail).font(.caption).foregroundColor(MimiTheme.textMuted)
                            }
                        }
                    }
                }
                .cardStyle()

                VStack(alignment: .leading, spacing: 8) {
                    Text("行情源遥测").font(.headline).foregroundColor(.white)
                    Divider().background(MimiTheme.border)
                    InfoRow(label: "累计请求 / 成功率", value: "\(vm.telemetry.totalRequests) 次 / \(vm.telemetry.successRate)%")
                    InfoRow(label: "最近来源 / 状态", value: "\(vm.telemetry.lastSource.isEmpty ? "--" : vm.telemetry.lastSource) / \(vm.telemetry.lastStatus)")
                    InfoRow(label: "冷却熔断源", value: vm.telemetry.blockedSources.isEmpty ? "无" : vm.telemetry.blockedSources.keys.sorted().joined(separator: ", "))
                }
                .cardStyle()
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("系统诊断")
        .navigationBarTitleDisplayMode(.inline)
    }
}
