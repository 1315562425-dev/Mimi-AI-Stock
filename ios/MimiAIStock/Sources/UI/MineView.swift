import Charts
import SwiftUI

struct MineView: View {
    @ObservedObject var vm: AppViewModel
    @ObservedObject var stage0Store: Stage0SQLiteStore

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 顶部系统状态总览卡
                    controlCenterHeaderCard

                    // 10 大分组卡片网格（每组进入独立二级页面）
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        NavigationLink {
                            WatchlistCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "自选股中心",
                                subtitle: "\(vm.watchlistCenterItems.count) 只 · 5大分类",
                                icon: "star.fill",
                                tint: MimiTheme.warnAmber
                            )
                        }

                        NavigationLink {
                            RefreshCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "分类刷新中心",
                                subtitle: "8类独立刷新/防重",
                                icon: "arrow.clockwise.circle.fill",
                                tint: MimiTheme.okGreen
                            )
                        }

                        NavigationLink {
                            AIModelCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "AI 模型中心",
                                subtitle: enabledModelsSummary,
                                icon: "cpu",
                                tint: MimiTheme.accentBlue
                            )
                        }

                        NavigationLink {
                            SmartMonitoringCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "智能监控中心",
                                subtitle: "提醒 \(vm.alertRules.count) · 潜力 \(vm.potentialPool.count)",
                                icon: "bell.badge.fill",
                                tint: MimiTheme.warnAmber
                            )
                        }

                        NavigationLink {
                            MarketAndStrategyCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "市场与策略中心",
                                subtitle: vm.marketEnvV2?.regimeLabel ?? "六大策略/漏斗",
                                icon: "chart.line.uptrend.xyaxis",
                                tint: MimiTheme.stockUp
                            )
                        }

                        NavigationLink {
                            AIReportCardCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "AI 推荐成绩单",
                                subtitle: "模型对比/胜率",
                                icon: "trophy.fill",
                                tint: MimiTheme.warnAmber
                            )
                        }

                        NavigationLink {
                            BacktestCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "回测中心",
                                subtitle: "样本外/多市场验证",
                                icon: "chart.bar.xaxis",
                                tint: MimiTheme.accentBlue
                            )
                        }

                        NavigationLink {
                            AIReviewCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "AI 复盘中心",
                                subtitle: "实盘\(vm.liveReviews.count) · 模拟\(vm.paperReviews.count)",
                                icon: "doc.text.magnifyingglass",
                                tint: MimiTheme.okGreen
                            )
                        }

                        NavigationLink {
                            AccountAnalyticsCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "账户与资产分析",
                                subtitle: "曲线/集中度/风险",
                                icon: "chart.pie.fill",
                                tint: MimiTheme.accentBlue
                            )
                        }

                        NavigationLink {
                            UnifiedTrashView(vm: vm)
                        } label: {
                            controlCard(
                                title: "垃圾桶",
                                subtitle: "\(vm.unifiedTrashItems.count) 项可恢复",
                                icon: "trash.fill",
                                tint: vm.unifiedTrashItems.isEmpty ? MimiTheme.textMuted : MimiTheme.stockUp
                            )
                        }

                        NavigationLink {
                            DataManagementCenterView(vm: vm, stage0Store: stage0Store)
                        } label: {
                            controlCard(
                                title: "数据管理",
                                subtitle: "\(vm.tableCounts.count) 表 · 备份/CSV",
                                icon: "externaldrive.fill",
                                tint: MimiTheme.okGreen
                            )
                        }

                        NavigationLink {
                            SystemSettingsCenterView(vm: vm)
                        } label: {
                            controlCard(
                                title: "系统设置",
                                subtitle: "80分门槛/主题/通知",
                                icon: "gearshape.fill",
                                tint: MimiTheme.textMuted
                            )
                        }
                    }
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("控制中心")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                vm.refreshMultiAIState()
                vm.refreshTradeLedgers()
            }
        }
    }

    private var enabledModelsSummary: String {
        let active = AIModelKind.allCases.filter { vm.multiAIConfig.isEnabled($0) }
        if active.isEmpty { return "纯量化（未开AI）" }
        return active.map { $0 == .deepseek ? "DS Pro" : $0.displayName }.joined(separator: "+")
    }

    private var controlCenterHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("咪咪 AI 选股系统 2.0")
                        .font(.headline)
                        .foregroundColor(MimiTheme.textPrimary)
                    Text("iPhone 全市场智能交易研究控制中心")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                }
                Spacer()
                Text("v2.0")
                    .font(.caption2.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(MimiTheme.navyPrimary.opacity(0.2))
                    .foregroundColor(MimiTheme.accentBlue)
                    .cornerRadius(6)
            }
            Divider().background(MimiTheme.border)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                statusPill("行情连接", value: vm.automation?.isOffline == true ? "离线/缓存" : "在线 (\(vm.telemetry.lastStatus))", ok: vm.automation?.isOffline != true)
                statusPill("AI 模型", value: enabledModelsSummary, ok: !AIModelKind.allCases.filter { vm.multiAIConfig.isEnabled($0) }.isEmpty)
                statusPill("最近扫描", value: vm.coverageReport?.updatedAt ?? "尚未扫描", ok: vm.coverageReport != nil)
                statusPill("系统健康", value: vm.initError.isEmpty ? "数据库正常(\(vm.tableCounts.count)表)" : "存在异常", ok: vm.initError.isEmpty)
            }
        }
        .cardStyle()
    }

    private func statusPill(_ title: String, value: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(MimiTheme.textMuted)
            Text(value)
                .font(.caption2.bold())
                .foregroundColor(ok ? MimiTheme.okGreen : MimiTheme.warnAmber)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(MimiTheme.bgMain)
        .cornerRadius(8)
    }

    private func controlCard(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(tint)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
            }
            Text(title)
                .font(.subheadline.bold())
                .foregroundColor(MimiTheme.textPrimary)
                .lineLimit(1)
            Text(subtitle)
                .font(.caption2)
                .foregroundColor(MimiTheme.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(MimiTheme.bgCard)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(MimiTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - 三大模型统一管理页面（OpenAI GPT / Google Gemini / DeepSeek）
struct MultiAIManagementView: View {
    @ObservedObject var vm: AppViewModel
    @State private var keyInputs: [AIModelKind: String] = [:]
    @State private var cfg: MultiAIConfig = MultiAIConfig()
    @State private var dsModelStatus: DeepSeekModelStatus? = nil
    @State private var isCheckingModels: Bool = false

    var body: some View {
        Form {
            Section("主力模型与调度策略") {
                Picker("当前主力模型", selection: $cfg.primary) {
                    ForEach(AIModelKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                Toggle("启用大模型分析（关闭则仅用本地量化）", isOn: $cfg.autoAIEnabled)
                Toggle("自动故障切换（仅尝试一次备用链）", isOn: $cfg.autoFailover)
                Toggle("复杂个股/策略允许开启深度思考", isOn: $cfg.allowDeepThinking)

                Stepper("深度思考单次上限：\(cfg.deepThinkingMaxTokens) tokens", value: $cfg.deepThinkingMaxTokens, in: 800...4800, step: 400)
                Stepper("每日总调用上限：\(cfg.dailyCallLimit) 次", value: $cfg.dailyCallLimit, in: 1...200)
                Stepper("每日总 Token 上限：\(cfg.dailyTokenLimit)", value: $cfg.dailyTokenLimit, in: 5000...500_000, step: 5000)
                Stepper(String(format: "每日费用预算上限：$%.2f", cfg.dailyBudgetUSD), value: $cfg.dailyBudgetUSD, in: 0.5...20.0, step: 0.5)

                let enabledCount = AIModelKind.allCases.filter { cfg.isEnabled($0) }.count
                let modeHint = enabledCount == 3 ? "三模型联合独立研究（GPT裁决）" : (enabledCount == 2 ? "双模型联合研究（主裁决模型）" : (enabledCount == 1 ? "单模型完整15项研究（非多模型）" : "未启用AI（纯量化独立运行）"))
                Text("当前联合投研模式：\(modeHint)")
                    .font(.caption2.bold())
                    .foregroundColor(MimiTheme.accentBlue)

                if let mgr = vm.aiManager {
                    let pm = mgr.metricsSummary()
                    Text(String(format: "今日汇总：%d 次 · 失败 %d · 缓存命中 %.1f%% · %d tok · $%.4f",
                                pm.totalCalls, pm.totalFailures, pm.cacheHitRatePct, pm.totalTokens, pm.totalCostUSD))
                        .font(.caption2.monospacedDigit()).foregroundColor(pm.budgetExceeded ? MimiTheme.stockUp : MimiTheme.accentBlue)
                }

                Button("保存调度配置") {
                    vm.saveMultiAIConfig(cfg)
                }
                .foregroundColor(MimiTheme.accentBlue)
            }

            Section("DeepSeek 官方模型与状态核查") {
                Picker("DeepSeek 模型", selection: Binding(
                    get: { cfg.modelId(for: .deepseek) },
                    set: { val in
                        cfg.modelIds[AIModelKind.deepseek.rawValue] = val
                        vm.saveMultiAIConfig(cfg)
                    }
                )) {
                    Text("deepseek-v4-pro (默认旗舰Pro)").tag("deepseek-v4-pro")
                    Text("deepseek-flash (仅手动选择)").tag("deepseek-flash")
                }

                Button(isCheckingModels ? "正在查询官方 /models..." : "检查官方模型可用状态") {
                    isCheckingModels = true
                    Task {
                        dsModelStatus = await vm.aiManager?.checkDeepSeekOfficialModels()
                        isCheckingModels = false
                    }
                }
                .disabled(isCheckingModels)

                if let st = dsModelStatus ?? vm.aiManager?.cachedDeepSeekModelStatus() {
                    Text(st.statusMessage)
                        .font(.caption2).foregroundColor(st.isProAvailable ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    Text("核查时间：\(st.checkedAt) · Pro可用：\(st.isProAvailable ? "是" : "否（禁止静默降级Flash）")")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
            }

            Section("备用模型顺序（故障切换优先级）") {
                ForEach(Array(cfg.fallbackOrder.enumerated()), id: \.element) { idx, kind in
                    HStack {
                        Text("\(idx + 1). \(kind.displayName)")
                            .font(.subheadline)
                        Spacer()
                        if idx > 0 {
                            Button {
                                cfg.fallbackOrder.swapAt(idx, idx - 1)
                                vm.saveMultiAIConfig(cfg)
                            } label: {
                                Image(systemName: "arrow.up.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                        if idx < cfg.fallbackOrder.count - 1 {
                            Button {
                                cfg.fallbackOrder.swapAt(idx, idx + 1)
                                vm.saveMultiAIConfig(cfg)
                            } label: {
                                Image(systemName: "arrow.down.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            ForEach(AIModelKind.allCases) { kind in
                providerSection(kind)
            }

            if !vm.multiAITestMessage.isEmpty {
                Section("最近测试结果") {
                    Text(vm.multiAITestMessage)
                        .font(.caption)
                        .foregroundColor(vm.multiAITestMessage.contains("成功") ? MimiTheme.okGreen : MimiTheme.warnAmber)
                }
            }

            Section("隐私、地区合规与安全说明") {
                Text("1. 所有 API Key 仅由您在本地输入，保存于 iOS Keychain，绝不写入源码、SQLite、日志或 GitHub。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text("2. 仅发送脱敏后的行情、量化评分与仓位参数，日志自动脱敏。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                Text("3. 请遵守 OpenAI、Google、DeepSeek 官方支持地区与服务条款；如某服务在当前地区不可用，系统会提示具体原因并切换至已配置的可合法使用模型。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
            }
        }
        .navigationTitle("大模型管理")
        .onAppear {
            vm.refreshMultiAIState()
            cfg = vm.multiAIConfig
        }
    }

    @ViewBuilder
    private func providerSection(_ kind: AIModelKind) -> some View {
        let st = vm.multiAIStatuses.first(where: { $0.kind == kind })
        let enabledBinding = Binding<Bool>(
            get: { cfg.isEnabled(kind) },
            set: { val in
                cfg.enabledProviders[kind.rawValue] = val
                vm.saveMultiAIConfig(cfg)
            }
        )
        let keyBinding = Binding<String>(
            get: { keyInputs[kind] ?? "" },
            set: { keyInputs[kind] = $0 }
        )

        Section(kind.displayName) {
            Toggle("启用 \(kind.displayName)", isOn: enabledBinding)

            HStack {
                Text("配置状态")
                Spacer()
                Text(st?.isConfigured == true ? "已配置 (\(st?.maskedKey ?? ""))" : "未配置")
                    .font(.caption)
                    .foregroundColor(st?.isConfigured == true ? MimiTheme.okGreen : MimiTheme.warnAmber)
            }

            if let st {
                HStack {
                    Text("最近调用：\(st.lastCallAt)")
                    Spacer()
                    Text(st.lastResult)
                }
                .font(.caption2).foregroundColor(MimiTheme.textMuted)

                HStack {
                    Text("今日调用：\(st.callsToday) 次")
                    Spacer()
                    Text("Token：\(st.totalTokensToday)")
                }
                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)

                if !st.lastError.isEmpty {
                    Text("错误原因：\(st.lastError)")
                        .font(.caption2).foregroundColor(MimiTheme.warnAmber)
                }
            }

            SecureField("输入 \(kind.displayName) API Key", text: keyBinding)
                .autocapitalization(.none)
                .disableAutocorrection(true)

            HStack {
                Button("保存 Key") {
                    if vm.saveMultiAIKey(keyInputs[kind] ?? "", for: kind) {
                        keyInputs[kind] = ""
                    }
                }
                .buttonStyle(.borderedProminent)

                Button("测试连接") {
                    Task { await vm.testMultiAIConnection(for: kind) }
                }
                .buttonStyle(.bordered)
                .disabled(vm.isTestingMultiAI)

                if st?.isConfigured == true {
                    Button("删除", role: .destructive) {
                        vm.deleteMultiAIKey(for: kind)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .font(.caption)

            Text(kind.regionAndComplianceNote)
                .font(.caption2).foregroundColor(MimiTheme.textMuted)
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

struct BacktestSubView: View {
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

// MARK: - 3. 策略实战评估中心（多周期、评分区间、策略风格、收益曲线、历史信号）

struct SignalEvalSubView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let c = vm.combatEvalReport {
                    // 收益曲线
                    if !c.cumulativeNetCurve.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("信号累计净收益曲线（扣 0.25% 成本）")
                                .font(.subheadline.bold()).foregroundColor(.white)
                            Chart(Array(c.cumulativeNetCurve.enumerated()), id: \.offset) { idx, val in
                                LineMark(x: .value("样本", idx + 1), y: .value("净收益%", val))
                                    .foregroundStyle(MimiTheme.stockUp)
                            }
                            .frame(height: 150)
                        }
                        .cardStyle()
                    }

                    // T+1 / T+3 / T+5 统计
                    VStack(alignment: .leading, spacing: 8) {
                        Text("多周期真实统计（未结算不统计 · 无未来数据）")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        Divider().background(MimiTheme.border)
                        ForEach([c.horizon1d, c.horizon3d, c.horizon5d], id: \.horizonLabel) { h in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text("\(h.horizonLabel) · \(h.sampleCount)笔")
                                        .font(.caption.bold()).foregroundColor(.white)
                                    Spacer()
                                    Text(String(format: "胜率 %.1f%% · 净均 %+.2f%%", h.winRatePct, h.avgNetRetPct))
                                        .font(.caption.bold().monospacedDigit())
                                        .foregroundColor(MimiTheme.pnlColor(h.avgNetRetPct))
                                }
                                Text(String(format: "均盈 %+.2f%% | 均亏 %+.2f%% | 盈亏比 %.2f | 回撤 %.2f%% | 连亏 %d · %@",
                                            h.avgWinPct, h.avgLossPct, h.profitFactor, h.maxDrawdownPct, h.maxConsecLosses, h.sampleWarning))
                                    .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .cardStyle()

                    // 评分区间对比（80~84 / 85~89 / 90+）
                    VStack(alignment: .leading, spacing: 6) {
                        Text("评分区间真实表现")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        ForEach(c.scoreBuckets) { b in
                            HStack {
                                Text(b.bucketLabel).font(.caption.bold()).foregroundColor(.white)
                                Spacer()
                                Text("样本 \(b.sampleCount) · 胜率 \(String(format: "%.1f%%", b.winRatePct)) · 净均 \(String(format: "%+.2f%%", b.avgNetRetPct))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(b.avgNetRetPct))
                            }
                        }
                    }
                    .cardStyle()

                    // 策略风格对比
                    VStack(alignment: .leading, spacing: 6) {
                        Text("不同策略风格表现")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        ForEach(c.strategyStyles) { st in
                            HStack {
                                Text(st.styleName).font(.caption.bold()).foregroundColor(.white)
                                Spacer()
                                Text("样本 \(st.sampleCount) · 胜率 \(String(format: "%.1f%%", st.winRatePct)) · 净均 \(String(format: "%+.2f%%", st.avgNetRetPct))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(st.avgNetRetPct))
                            }
                        }
                    }
                    .cardStyle()
                }

                if let ev = vm.evalReport {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("三轨分离总览（信号 ≠ 模拟成交）")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        Divider().background(MimiTheme.border)
                        Text("1. 理论信号：共 \(ev.theoretical.total) 条 · 已追踪 \(ev.theoretical.tracked) · 均收益 \(String(format: "%+.2f%%", ev.theoretical.avgRetPct))")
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

                ForEach(vm.signalHistory.prefix(25)) { sig in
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
        .navigationTitle("策略实战评估中心")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 4. 每日自动复盘

struct DailyReviewSubView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button("生成今日复盘") {
                        Task { await vm.generateDailyReviewWithAutoDeepSeek() }
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)

                    Button("手动重测 DeepSeek 点评") {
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
                    Text("点击「生成今日复盘」汇总大盘、精选、持仓、失败信号与明日观察计划。")
                        .font(.caption).foregroundColor(MimiTheme.textMuted)
                        .cardStyle()
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("每日自动复盘")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. 智能价格提醒管理

struct PriceAlertsSubView: View {
    @ObservedObject var vm: AppViewModel
    @State private var codeInput: String = ""
    @State private var nameInput: String = ""
    @State private var priceInput: String = ""
    @State private var selectedType: SmartAlertType = .idealEntryZone

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 通知权限卡
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("系统通知权限：\(vm.alertPermissionStatus)")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        Spacer()
                        Button("请求授权") {
                            Task { await vm.requestNotificationPermission() }
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(6)
                    }
                    Text("说明：使用 UNUserNotificationCenter 发送本地提醒；iOS 后台调度可能存在延迟，行情过期时严禁触发买入提醒。")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
                .cardStyle()

                // 添加提醒卡
                VStack(alignment: .leading, spacing: 8) {
                    Text("新增价格/风险提醒")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    HStack {
                        TextField("6位代码", text: $codeInput).keyboardType(.numberPad)
                            .padding(8).background(MimiTheme.bgMain).cornerRadius(6).foregroundColor(.white)
                        TextField("名称(可选)", text: $nameInput)
                            .padding(8).background(MimiTheme.bgMain).cornerRadius(6).foregroundColor(.white)
                        TextField("触发价", text: $priceInput).keyboardType(.decimalPad)
                            .padding(8).background(MimiTheme.bgMain).cornerRadius(6).foregroundColor(.white)
                    }
                    .font(.caption)

                    HStack {
                        Picker("类型", selection: $selectedType) {
                            ForEach(SmartAlertType.allCases, id: \.self) { t in
                                Text(t.rawValue).tag(t)
                            }
                        }
                        .pickerStyle(.menu)
                        Spacer()
                        Button("添加提醒") {
                            let p = Double(priceInput) ?? 0.0
                            vm.addPriceAlert(code: codeInput, name: nameInput.isEmpty ? codeInput : nameInput, type: selectedType, targetPrice: p)
                            codeInput = ""; nameInput = ""; priceInput = ""
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(6)
                    }
                    if !vm.alertStatusMessage.isEmpty {
                        Text(vm.alertStatusMessage).font(.caption2).foregroundColor(MimiTheme.okGreen)
                    }
                }
                .cardStyle()

                // 提醒列表
                Text("监控列表（\(vm.alertRules.count) 条）")
                    .font(.subheadline.bold()).foregroundColor(.white)
                ForEach(vm.alertRules) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.code) \(r.name) · \(r.alertType.rawValue)")
                                .font(.caption.bold()).foregroundColor(.white)
                            Text(String(format: "目标价 %.2f · %@", r.targetPrice, r.isPaused ? "已暂停" : "监控中"))
                                .font(.caption2).foregroundColor(r.isPaused ? MimiTheme.warnAmber : MimiTheme.okGreen)
                        }
                        Spacer()
                        Button(r.isPaused ? "恢复" : "暂停") { vm.togglePauseAlert(id: r.id) }
                            .font(.caption2.bold()).foregroundColor(MimiTheme.accentBlue)
                        Button("删除") { vm.deleteAlert(id: r.id) }
                            .font(.caption2.bold()).foregroundColor(MimiTheme.stockUp)
                    }
                    .padding(10).background(MimiTheme.bgCard).cornerRadius(8)
                }

                // 已触发历史
                if !vm.alertHistory.isEmpty {
                    Text("已触发记录（最近 \(vm.alertHistory.count) 条）")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    ForEach(vm.alertHistory.prefix(20)) { h in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.message).font(.caption).foregroundColor(.white)
                            Text("\(h.triggeredAt) · 数据时间 \(h.dataTime)")
                                .font(.caption2).foregroundColor(MimiTheme.textMuted)
                        }
                        .padding(10).background(MimiTheme.bgCard).cornerRadius(8)
                    }
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("智能价格提醒")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { vm.refreshAlertsState() }
    }
}

// MARK: - 6. 选股模型自我评估与独立参数实验

struct ModelSelfEvalSubView: View {
    @ObservedObject var vm: AppViewModel
    @State private var expName: String = "实验策略A"
    @State private var expMinScore: Double = 82.0
    @State private var expStopPct: Double = 0.04
    @State private var expRR: Double = 2.2
    @State private var expHoldDays: Int = 5

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let se = vm.selfEvalReport {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("评分因子有效性分析（样本 \(se.totalAnalyzed) 笔）")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        ForEach(se.factors) { f in
                            HStack {
                                Text(f.factorName).font(.caption.bold()).foregroundColor(.white)
                                Spacer()
                                Text(String(format: "高分 %+.2f%% vs 低分 %+.2f%% (差 %+.2f%%)", f.highFactorAvgRetPct, f.lowFactorAvgRetPct, f.spreadPct))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(MimiTheme.pnlColor(f.spreadPct))
                            }
                        }
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("模型错误归因统计")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        Text("高分下跌(≥80)：\(se.errors.highScoreDropped) | 低分上涨(<75)：\(se.errors.lowScoreRose)")
                        Text("突破失败：\(se.errors.breakoutFailed) | 假突破：\(se.errors.falseBreakout)")
                        Text("快速触及止损：\(se.errors.quickStopLossHit) | 数据不完整错误：\(se.errors.incompleteDataErrors)")
                    }
                    .font(.caption).foregroundColor(MimiTheme.textMuted)
                    .cardStyle()
                }

                // 独立参数实验（样本外验证，绝不修改正式算法）
                VStack(alignment: .leading, spacing: 10) {
                    Text("独立实验策略（样本外验证 · 禁止自动覆盖正式算法）")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    TextField("实验名称", text: $expName)
                        .padding(8).background(MimiTheme.bgMain).cornerRadius(6).foregroundColor(.white).font(.caption)
                    Stepper("实验门槛：\(Int(expMinScore)) 分", value: $expMinScore, in: 70...90, step: 1)
                        .font(.caption).foregroundColor(.white)
                    Stepper("止损比例：\(Int(expStopPct * 100))%", value: $expStopPct, in: 0.02...0.08, step: 0.01)
                        .font(.caption).foregroundColor(.white)
                    Stepper("目标盈亏比：\(String(format: "%.1f", expRR)):1", value: $expRR, in: 1.5...3.5, step: 0.1)
                        .font(.caption).foregroundColor(.white)
                    Stepper("最大持有：\(expHoldDays) 日", value: $expHoldDays, in: 2...10, step: 1)
                        .font(.caption).foregroundColor(.white)

                    Button {
                        Task {
                            await vm.runOutOfSampleExperiment(
                                name: expName, minScore: expMinScore,
                                stopLossPct: expStopPct, takeProfitRR: expRR, maxHoldDays: expHoldDays
                            )
                        }
                    } label: {
                        if vm.isRunningExperiment {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Text("运行样本外对照实验")
                                .font(.caption.bold()).frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                        }
                    }
                    .disabled(vm.isRunningExperiment)
                }
                .cardStyle()

                ForEach(vm.experimentalStrategies) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(e.name)（门槛 \(Int(e.minScore))分 · 止损 \(Int(e.stopLossPct*100))% · \(e.maxHoldDays)日）")
                            .font(.caption.bold()).foregroundColor(.white)
                        Text(String(format: "样本内 %+.2f%% | 样本外 %+.2f%% vs 正式策略 %+.2f%% | 胜率 %.1f%% | 回撤 %.2f%%",
                                    e.inSampleRet, e.outSampleRet, e.formalOutSampleRet, e.outSampleWinRate, e.outSampleDD))
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(MimiTheme.pnlColor(e.outSampleRet))
                    }
                    .padding(10).background(MimiTheme.bgCard).cornerRadius(8)
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("模型自我评估")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 5. 行情刷新 / 备份 / 系统诊断

struct MarketAutomationSubView: View {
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

struct BackupSubView: View {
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

struct SystemDiagSubView: View {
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

struct AIModelArenaView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("基于真实 1日/3日/5日后续走势对比各模型预测准确率，保留全部成功与失败记录。")
                    .font(.caption2).foregroundColor(MimiTheme.textMuted).cardStyle()

                if vm.arenaStats.isEmpty {
                    Text("暂无模型预测记录。运行全市场扫描或个股分析后将自动记录快照。")
                        .font(.caption).foregroundColor(MimiTheme.textMuted).cardStyle()
                } else {
                    ForEach(vm.arenaStats) { st in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(st.provider).font(.subheadline.bold()).foregroundColor(.white)
                                Spacer()
                                Text("方向准确率 \(String(format: "%.1f%%", st.directionAccuracyPct))")
                                    .font(.caption.bold().monospacedDigit()).foregroundColor(MimiTheme.accentBlue)
                            }
                            Text("样本 \(st.totalPredictions)（已结算 \(st.settledCount)）· 失效率 \(String(format: "%.1f%%", st.invalidRatePct))")
                                .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            Text(String(format: "均收益：1日 %+.2f%% | 3日 %+.2f%% | 5日 %+.2f%% | MFE %+.2f%% | MAE %.2f%%",
                                        st.avgRet1dPct, st.avgRet3dPct, st.avgRet5dPct, st.avgMfePct, st.avgMaePct))
                                .font(.caption2.monospacedDigit()).foregroundColor(.white)
                        }
                        .cardStyle()
                    }
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("AI 模型竞技场")
        .onAppear { vm.refreshButlerAndArena() }
    }
}

struct StrategyLabView: View {
    @ObservedObject var vm: AppViewModel
    @State private var minScore: Double = 75.0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Stepper("实验最低分阈值：\(Int(minScore)) 分", value: $minScore, in: 60...90, step: 5)
                        .foregroundColor(.white)
                    Button("运行 7 大策略样本外验证") {
                        vm.runStrategyLabSuite(minScore: minScore)
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(MimiTheme.accentBlue).foregroundColor(.white).cornerRadius(8)
                    Text("实验策略与正式 80 分策略严格隔离，禁止自动覆盖正式策略。")
                        .font(.caption2).foregroundColor(MimiTheme.warnAmber)
                }
                .cardStyle()

                ForEach(vm.strategyLabReports) { rep in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(rep.archetype.rawValue).font(.subheadline.bold()).foregroundColor(.white)
                            Spacer()
                            Text("样本外 \(String(format: "%+.2f%%", rep.outOfSampleReturnPct))")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.pnlColor(rep.outOfSampleReturnPct))
                        }
                        Text(String(format: "交易 %d次 · 胜率 %.1f%% · 盈亏比 %.2f · 最大回撤 %.2f%% · 连亏 %d次",
                                    rep.tradeCount, rep.winRatePct, rep.profitFactor, rep.maxDrawdownPct, rep.maxConsecutiveLosses))
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                        Text(rep.antiCheatNote).font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()
                }
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("量化策略实验室")
        .onAppear {
            if vm.strategyLabReports.isEmpty { vm.runStrategyLabSuite(minScore: minScore) }
        }
    }
}

struct WeeklyButlerView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let wk = vm.weeklyReport {
                    Text(wk.markdownSummary)
                        .font(.caption).foregroundColor(.white).cardStyle()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("盘中智能雷达规则说明")
                        .font(.subheadline.bold()).foregroundColor(.white)
                    Text(IntradayRadarService.capabilityDisclaimer)
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                }
                .cardStyle()
            }
            .padding(16)
        }
        .background(MimiTheme.bgMain.ignoresSafeArea())
        .navigationTitle("智能交易管家")
        .onAppear { vm.refreshButlerAndArena() }
    }
}
