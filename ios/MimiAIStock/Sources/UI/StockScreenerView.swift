import SwiftUI

struct StockScreenerView: View {
    @ObservedObject var vm: AppViewModel
    @State private var quickStockQuery: String = ""
    @State private var navigateToSingleStock: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 个股智能分析入口卡
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("个股研究 · 智能分析")
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Spacer()
                            NavigationLink {
                                SingleStockAnalysisView(vm: vm)
                            } label: {
                                Text("进入个股研究（自选\(vm.watchlistCenterItems.count) / 历史\(vm.stockAnalysisHistory.count)）>")
                                    .font(.caption2.bold())
                                    .foregroundColor(MimiTheme.accentBlue)
                            }
                        }
                        HStack(spacing: 8) {
                            TextField("输入任意A股代码或名称（如 600519）", text: $quickStockQuery)
                                .textFieldStyle(.roundedBorder)
                                .autocapitalization(.allCharacters)
                                .disableAutocorrection(true)

                            Button("分析") {
                                navigateToSingleStock = true
                            }
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(MimiTheme.accentBlue)
                            .foregroundColor(.white)
                            .cornerRadius(8)
                        }
                    }
                    .cardStyle()
                    .navigationDestination(isPresented: $navigateToSingleStock) {
                        SingleStockAnalysisView(vm: vm, initialCode: quickStockQuery)
                    }

                    // 顶部全市场扫描控制卡
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AI 短线选股")
                                    .font(.headline)
                                    .foregroundColor(.white)
                                Text(vm.screenerStatusText)
                                    .font(.caption)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                            Spacer()
                            Button {
                                Task { await vm.runFullScreener() }
                            } label: {
                                if vm.isScreening {
                                    ProgressView().scaleEffect(0.85)
                                } else {
                                    Label("全市场扫描", systemImage: "magnifyingglass")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(MimiTheme.accentBlue)
                                        .foregroundColor(.white)
                                        .cornerRadius(8)
                                }
                            }
                            .disabled(vm.isScreening)
                        }

                        if !vm.screenProgressText.isEmpty {
                            Text(vm.screenProgressText)
                                .font(.caption2)
                                .foregroundColor(MimiTheme.accentBlue)
                        }

                        if let reg = vm.lastRegime {
                            Divider().background(MimiTheme.border)
                            HStack {
                                Text("市场环境：\(reg.advice)（风险 \(reg.riskLevel)）")
                                    .font(.caption.bold())
                                    .foregroundColor(reg.allowTrade ? MimiTheme.okGreen : MimiTheme.warnAmber)
                                Spacer()
                            }
                        }

                        Text("规则：正式精选需 ≥80 分（最多 5 只，不达标允许空仓）；AI 独立投研与量化评分分离。")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)

                        NavigationLink {
                            QuantV2HubView(vm: vm)
                        } label: {
                            HStack {
                                Label("全市场漏斗 / 六策略 / 安心买入 / 联合投研", systemImage: "square.grid.2x2.fill")
                                    .font(.caption.bold())
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                            }
                            .padding(8)
                            .background(MimiTheme.bgMain)
                            .foregroundColor(MimiTheme.accentBlue)
                            .cornerRadius(8)
                        }
                    }
                    .cardStyle()

                    // 0. 盘中机会（前台定时扫描，严格 80 分门槛）
                    IntradayOpportunitySection(vm: vm)

                    // 0.25 同花顺主力异动策略（严格 7 项原始条件，未接入专有指标时如实标记）
                    THSMomentumSection(vm: vm)

                    // 0.5 Top5 观察股（自动量化筛选，最多5只，不自动调用AI）
                    Top5WatchReportsSection(vm: vm)

                    // 1. 正式精选（≥80分）
                    HStack {
                        Text("正式精选（≥80分）")
                            .font(.subheadline.bold())
                            .foregroundColor(MimiTheme.accentBlue)
                        Spacer()
                        Text("\(vm.formalPicks.count)/5 只")
                            .font(.caption.bold().monospacedDigit())
                            .foregroundColor(MimiTheme.textMuted)
                    }

                    if vm.formalPicks.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("今日空仓观察")
                                .font(.subheadline.bold())
                                .foregroundColor(MimiTheme.warnAmber)
                            Text(vm.screeningDiagnostics?.emptyReason.isEmpty == false
                                 ? (vm.screeningDiagnostics?.emptyReason ?? "")
                                 : (vm.watchlistMessage.isEmpty ? "暂无达到 80 分精选门槛的股票，严禁降标凑数。" : vm.watchlistMessage))
                                .font(.caption)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle()
                    } else {
                        ForEach(vm.formalPicks) { item in
                            PickDecisionCard(item: item, isFormal: true, vm: vm)
                        }
                    }

                    // 2. 全市场选股评分诊断与 Top 5 观察股（不自动触发 DeepSeek）
                    if let diag = vm.screeningDiagnostics {
                        ScoringDiagnosticsCard(diag: diag)

                        if !diag.top5WatchStocks.isEmpty {
                            HStack {
                                Text("评分最高 Top 5 观察股")
                                    .font(.subheadline.bold())
                                    .foregroundColor(MimiTheme.warnAmber)
                                Spacer()
                                Text("未达 80 分正式精选标准")
                                    .font(.caption2.bold())
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                            .padding(.top, 4)

                            ForEach(diag.top5WatchStocks) { w in
                                DiagnosticWatchStockCard(stock: w)
                            }
                        }
                    }

                    // 3. 候补观察（75~79分 · 默认量化 + 结构化结论 + 手动大模型分析）
                    if !vm.backupPicks.isEmpty {
                        HStack {
                            Text("候补观察（75~79分 · 默认量化）")
                                .font(.subheadline.bold())
                                .foregroundColor(MimiTheme.warnAmber)
                            Spacer()
                            Text("\(vm.backupPicks.count) 只")
                                .font(.caption.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        .padding(.top, 4)

                        ForEach(vm.backupPicks) { item in
                            BackupWatchStructuredCard(item: item, vm: vm)
                        }
                    }
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("AI选股")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PickDecisionCard: View {
    let item: WatchlistItem
    let isFormal: Bool
    @ObservedObject var vm: AppViewModel
    @State private var expandedAI: Bool = false

    private var aiResult: DeepSeekStockAnalysis? {
        vm.stockAIResults[item.code]
    }

    private var isAnalyzing: Bool {
        vm.analyzingCodes.contains(item.code)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 顶部：股票名称、代码、正式/候补徽章、现价、量化评分
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(isFormal ? "正式精选" : "候补")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((isFormal ? MimiTheme.accentBlue : MimiTheme.warnAmber).opacity(0.2))
                            .foregroundColor(isFormal ? MimiTheme.accentBlue : MimiTheme.warnAmber)
                            .cornerRadius(4)

                        Text("\(item.name) \(item.code)")
                            .font(.headline)
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Text("状态 \(item.evaluation.stateCode.rawValue): \(item.evaluation.stateLabel) · \(item.evaluation.conclusion)")
                        .font(.caption)
                        .foregroundColor(MimiTheme.accentBlue)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 3) {
                    Text(String(format: "%.2f 元", item.price))
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.stockUp)
                    Text(String(format: "量化 %.1f分", item.score))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(isFormal ? MimiTheme.stockUp : MimiTheme.warnAmber)
                }
            }

            // 中间：智能交易计划摘要（买入状态 / 区间 / 止损止盈 / 仓位与风险）
            SmartPlanSummaryBox(item: item, plan: vm.smartTradePlans[item.code])

            // DeepSeek 独立判断摘要栏（默认折叠详情）
            HStack {
                if let ai = aiResult {
                    Text("DeepSeek：\(ai.decision) · \(ai.alignment)")
                        .font(.caption.bold())
                        .foregroundColor(ai.decision == "买入" ? MimiTheme.stockUp : (ai.decision == "回避" ? MimiTheme.stockDown : MimiTheme.warnAmber))
                    Text("(\(ai.origin.rawValue))")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                } else {
                    Text(isFormal ? "DeepSeek：未分析" : "候补股可手动触发 DeepSeek 分析")
                        .font(.caption)
                        .foregroundColor(MimiTheme.textMuted)
                }

                Spacer()

                if isAnalyzing {
                    ProgressView().scaleEffect(0.75)
                } else {
                    Button(expandedAI ? "收起详情" : "AI 详情") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedAI.toggle()
                        }
                    }
                    .font(.caption.bold())
                    .foregroundColor(MimiTheme.accentBlue)
                }
            }

            // 折叠区：点击展开详细 AI 分析 + 手动触发/重测
            if expandedAI {
                VStack(alignment: .leading, spacing: 6) {
                    if let ai = aiResult {
                        if !ai.errorMessage.isEmpty {
                            Text("降级提示：\(ai.errorMessage)")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.warnAmber)
                        }
                        if !ai.summary.isEmpty {
                            Text("结论：\(ai.summary)")
                                .font(.caption)
                                .foregroundColor(.white)
                        }
                        if !ai.reasons.isEmpty {
                            Text("理由：\(ai.reasons.joined(separator: "；"))")
                                .font(.caption2)
                                .foregroundColor(MimiTheme.textMuted)
                        }
                        Text("AI 风险：\(ai.mainRisk)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.warnAmber)
                        Text("等待条件：\(ai.waitCondition)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                        Text("模型：\(ai.modelName) · 时间：\(ai.analyzedAt) · \(ai.origin.rawValue)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    } else {
                        Text("尚未请求 DeepSeek 分析，点击下方按钮可按需分析。")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.textMuted)
                    }

                    HStack(spacing: 8) {
                        Button(aiResult == nil ? "请求 DeepSeek 分析" : "重新分析") {
                            Task { await vm.analyzeStockWithDeepSeek(item, forceRefresh: aiResult != nil) }
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MimiTheme.accentBlue.opacity(0.2))
                        .foregroundColor(MimiTheme.accentBlue)
                        .cornerRadius(6)
                        .disabled(isAnalyzing)

                        Button("设买入提醒") {
                            vm.addPriceAlert(code: item.code, name: item.name, type: .idealEntryZone, targetPrice: item.evaluation.pullbackPrice, note: "智能交易计划理想区间")
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MimiTheme.border)
                        .foregroundColor(.white)
                        .cornerRadius(6)

                        Spacer()

                        Button("模拟买入") {
                            vm.submitPaperBuy(code: item.code, name: item.name, price: item.price)
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(MimiTheme.stockUp.opacity(0.2))
                        .foregroundColor(MimiTheme.stockUp)
                        .cornerRadius(6)
                    }
                    .padding(.top, 2)
                }
                .padding(10)
                .background(MimiTheme.bgElevated)
                .cornerRadius(8)
            }
        }
        .cardStyle()
    }
}

private struct SmartPlanSummaryBox: View {
    let item: WatchlistItem
    let plan: SmartTradePlan?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let p = plan {
                HStack {
                    Text("买点状态：\(p.status.rawValue)")
                        .font(.caption.bold())
                        .foregroundColor(p.status == .ready ? MimiTheme.stockUp : (p.status == .forbidden ? MimiTheme.stockDown : MimiTheme.warnAmber))
                    Spacer()
                    Text(String(format: "距计划 %+.2f%% · %@", p.gapToPlanPct, p.holdCycle))
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(MimiTheme.textMuted)
                }

                HStack {
                    Text("买入：\(String(format: "%.2f~%.2f", p.entryLow, p.entryHigh))")
                    Spacer()
                    Text("突破：\(String(format: "%.2f", p.breakoutPrice))")
                    Spacer()
                    Text("止损：\(String(format: "%.2f", p.stopLoss))")
                        .foregroundColor(MimiTheme.stockDown)
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(.white)

                HStack {
                    Text("止盈1：\(String(format: "%.2f", p.takeProfit1))")
                        .foregroundColor(MimiTheme.stockUp)
                    Spacer()
                    Text("止盈2：\(String(format: "%.2f", p.takeProfit2))")
                        .foregroundColor(MimiTheme.stockUp)
                    Spacer()
                    Text(String(format: "盈亏比 %.2f:1", p.rewardRisk))
                        .foregroundColor(MimiTheme.accentBlue)
                }
                .font(.caption.monospacedDigit())

                Text(p.canAfford100Shares
                     ? String(format: "建议 %d 股 · 占用 ¥%.0f · 预计费 ¥%.1f · 最大亏 ¥%.0f", p.suggestedQty, p.capitalRequired, p.estimatedTotalFees, p.maxLossAmount)
                     : "仓位受限：按2%风险(200元含费)或可用资金无法买入100股，不建议交易")
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(p.canAfford100Shares ? .white : MimiTheme.warnAmber)

                if !p.cannotBuyReasons.isEmpty {
                    Text("限制说明：\(p.cannotBuyReasons.joined(separator: "；"))")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.warnAmber)
                }
            } else {
                HStack {
                    Text("买入区间：\(item.evaluation.entryZone)")
                    Spacer()
                    Text("止损：\(String(format: "%.2f", item.evaluation.stopLoss))")
                        .foregroundColor(MimiTheme.stockDown)
                    Text("止盈：\(String(format: "%.2f", item.evaluation.takeProfit))")
                        .foregroundColor(MimiTheme.stockUp)
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(.white)

                Text("主要风险：\(item.evaluation.riskHint)")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.warnAmber)
            }
        }
        .padding(10)
        .background(MimiTheme.bgMain)
        .cornerRadius(8)
    }
}

private struct ScoringDiagnosticsCard: View {
    let diag: ScoringDiagnosticsSummary
    @State private var expanded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("全市场选股评分诊断")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                Button(expanded ? "收起" : "展开") {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                }
                .font(.caption.bold())
                .foregroundColor(MimiTheme.accentBlue)
            }

            HStack {
                Text("扫描 \(diag.scannedCount) 只")
                Spacer()
                Text("有效 \(diag.validDataCount) 只")
                    .foregroundColor(MimiTheme.okGreen)
                Spacer()
                Text("失败 \(diag.failedDataCount) 只")
                    .foregroundColor(diag.failedDataCount > 0 ? MimiTheme.warnAmber : MimiTheme.textMuted)
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(.white)

            HStack {
                Text(String(format: "最高分：%.1f", diag.maxScore))
                    .foregroundColor(diag.maxScore >= 80 ? MimiTheme.stockUp : MimiTheme.warnAmber)
                Spacer()
                Text(String(format: "平均分：%.1f", diag.avgScore))
                    .foregroundColor(MimiTheme.textMuted)
                Spacer()
                Text("门槛：80.0分")
                    .foregroundColor(MimiTheme.accentBlue)
            }
            .font(.caption.bold().monospacedDigit())

            if expanded {
                Divider().background(MimiTheme.border)
                Text("评分分布（有效初筛 \(diag.validDataCount) 只）：")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
                HStack(spacing: 6) {
                    distBadge("80+", count: diag.distribution.ge80, color: MimiTheme.stockUp)
                    distBadge("75-79", count: diag.distribution.s75to79, color: MimiTheme.warnAmber)
                    distBadge("70-74", count: diag.distribution.s70to74, color: MimiTheme.accentBlue)
                    distBadge("60-69", count: diag.distribution.s60to69, color: MimiTheme.textMuted)
                    distBadge("<60", count: diag.distribution.lt60, color: MimiTheme.textMuted)
                }
            }
        }
        .cardStyle()
    }

    private func distBadge(_ label: String, count: Int, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(label).font(.caption2).foregroundColor(MimiTheme.textMuted)
            Text("\(count)").font(.caption.bold().monospacedDigit()).foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(MimiTheme.bgMain)
        .cornerRadius(6)
    }
}

private struct DiagnosticWatchStockCard: View {
    let stock: DiagnosticWatchStock

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("观察股，未达到正式精选标准")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(MimiTheme.warnAmber.opacity(0.2))
                        .foregroundColor(MimiTheme.warnAmber)
                        .cornerRadius(4)

                    Text("#\(stock.rank) \(stock.name) \(stock.code)")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(String(format: "%.2f 元 (%+.2f%%)", stock.close, stock.pctChg))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(MimiTheme.pnlColor(stock.pctChg))
                    Text(String(format: "总分 %.1f / 80", stock.score))
                        .font(.caption.bold().monospacedDigit())
                        .foregroundColor(stock.score >= 80 ? MimiTheme.stockUp : MimiTheme.warnAmber)
                }
            }

            // 6维度评分明细
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(String(format: "趋势 %.0f/25", stock.subScores.trend))
                    Spacer()
                    Text(String(format: "量价 %.0f/20", stock.subScores.volAmt))
                    Spacer()
                    Text(String(format: "板块 %.0f/20", stock.subScores.sector))
                }
                HStack {
                    Text(String(format: "资金 %.0f/15", stock.subScores.fundFlow))
                    Spacer()
                    Text(String(format: "形态 %.0f/15", stock.subScores.pattern))
                    Spacer()
                    Text(String(format: "风险扣 -%.0f", stock.subScores.riskDeduct))
                        .foregroundColor(stock.subScores.riskDeduct > 0 ? MimiTheme.stockDown : MimiTheme.textMuted)
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundColor(.white)
            .padding(8)
            .background(MimiTheme.bgMain)
            .cornerRadius(8)

            Text("未达80分原因：\(stock.below80Reason)")
                .font(.caption2)
                .foregroundColor(MimiTheme.warnAmber)
            Text("数据完整度：\(stock.dataMissingStatus)（不自动调用 DeepSeek）")
                .font(.caption2)
                .foregroundColor(MimiTheme.textMuted)
        }
        .cardStyle()
    }
}

private struct IntradayOpportunitySection: View {
    @ObservedObject var vm: AppViewModel
    @State private var expanded: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("盘中机会（前台定时扫描）")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    Text("前台每3分钟扫描 · 后台受iOS系统调度限制")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                }
                Spacer()
                Button(expanded ? "收起" : "展开") {
                    withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                }
                .font(.caption.bold())
                .foregroundColor(MimiTheme.accentBlue)
            }

            if expanded {
                HStack(spacing: 10) {
                    Toggle("前台自动", isOn: $vm.intradayAutoScanEnabled)
                        .font(.caption2)
                        .foregroundColor(.white)
                        .tint(MimiTheme.accentBlue)
                    Toggle("模拟演练", isOn: $vm.intradaySimTest)
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                        .tint(MimiTheme.warnAmber)
                    Button {
                        Task { await vm.runIntradayOpportunityScan() }
                    } label: {
                        if vm.isScanningIntradayOpportunity {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Text("立即扫描")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(MimiTheme.accentBlue)
                                .foregroundColor(.white)
                                .cornerRadius(6)
                        }
                    }
                    .disabled(vm.isScanningIntradayOpportunity)
                }

                if let res = vm.intradayOpportunityResult {
                    Divider().background(MimiTheme.border)
                    HStack {
                        Text("源：\(res.source)（\(res.statusLabel)）")
                        Spacer()
                        Text("更新：\(res.updatedAt)")
                    }
                    .font(.caption2)
                    .foregroundColor(res.isDegraded ? MimiTheme.warnAmber : MimiTheme.textMuted)

                    Text(res.message)
                        .font(.caption)
                        .foregroundColor(res.formalPicks.isEmpty ? MimiTheme.warnAmber : MimiTheme.okGreen)

                    ForEach(res.riskWarnings, id: \.self) { w in
                        Text("⚠️ \(w)")
                            .font(.caption2)
                            .foregroundColor(MimiTheme.warnAmber)
                    }

                    if !res.formalPicks.isEmpty {
                        Text("盘中正式精选（≥80分 · \(res.formalPicks.count)/5只）")
                            .font(.caption.bold())
                            .foregroundColor(MimiTheme.stockUp)
                        ForEach(res.formalPicks) { item in
                            IntradayOpportunityCard(item: item)
                        }
                    }

                    if !res.watchPicks.isEmpty {
                        Text("盘中观察机会（<80分 · 未达正式标准，不伪装精选）")
                            .font(.caption.bold())
                            .foregroundColor(MimiTheme.warnAmber)
                        ForEach(res.watchPicks) { item in
                            IntradayOpportunityCard(item: item)
                        }
                    }
                } else {
                    Text("点击「立即扫描」或开启「前台自动」，在交易时段定时扫描 A 股盘中机会。")
                        .font(.caption2)
                        .foregroundColor(MimiTheme.textMuted)
                }
            }
        }
        .cardStyle()
    }
}

private struct IntradayOpportunityCard: View {
    let item: IntradayOpportunityItem

    var body: some View {
        let p = item.tradePlan
        let isBuyReady = (p.status == .ready)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.isFormal ? "正式精选" : "观察机会")
                    .font(.caption2.bold())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((item.isFormal ? MimiTheme.stockUp : MimiTheme.warnAmber).opacity(0.2))
                    .foregroundColor(item.isFormal ? MimiTheme.stockUp : MimiTheme.warnAmber)
                    .cornerRadius(4)

                Text("\(item.name) \(item.code)")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer()

                Text(String(format: "%.2f (%+.2f%%) · %.1f分", item.price, item.pctChg, item.score))
                    .font(.caption.bold().monospacedDigit())
                    .foregroundColor(MimiTheme.pnlColor(item.pctChg))
            }

            HStack {
                Text("买入：\(String(format: "%.2f~%.2f", p.entryLow, p.entryHigh)) · 突破：\(String(format: "%.2f", p.breakoutPrice))")
                Spacer()
                Text(isBuyReady ? "可以买入" : "等待（不追高）")
                    .font(.caption2.bold())
                    .foregroundColor(isBuyReady ? MimiTheme.stockUp : MimiTheme.warnAmber)
            }
            .font(.caption2.monospacedDigit())
            .foregroundColor(.white)

            HStack {
                Text("止损：\(String(format: "%.2f", p.stopLoss))")
                    .foregroundColor(MimiTheme.stockDown)
                Spacer()
                Text("止盈1：\(String(format: "%.2f", p.takeProfit1)) · 止盈2：\(String(format: "%.2f", p.takeProfit2))")
                    .foregroundColor(MimiTheme.stockUp)
            }
            .font(.caption2.monospacedDigit())

            Text("触发：\(item.triggerReason) | 风险：\(item.riskHint)")
                .font(.caption2)
                .foregroundColor(MimiTheme.textMuted)
        }
        .padding(10)
        .background(MimiTheme.bgMain)
        .cornerRadius(8)
    }
}

private struct Top5WatchReportsSection: View {
    @ObservedObject var vm: AppViewModel
    @State private var manualTarget: UnifiedStockEntity? = nil
    @State private var selectedJointReport: JointResearchReport? = nil

    var body: some View {
        let top5Entities = Array(vm.unifiedEntities.filter { $0.isTop5 }.prefix(5))
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Top5 量化观察池（自动量化 · 手动AI）")
                    .font(.subheadline.bold())
                    .foregroundColor(MimiTheme.warnAmber)
                Spacer()
                Text("\(top5Entities.count)/5 只")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundColor(MimiTheme.textMuted)
            }

            if !vm.top5StatusMessage.isEmpty {
                Text(vm.top5StatusMessage)
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
            }

            if top5Entities.isEmpty {
                Text("当前 Top5 观察池为空（不强行凑数，点击「全市场扫描」更新）")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
            } else {
                ForEach(top5Entities) { ent in
                    let aiRep = vm.jointReports[ent.code]
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("#\(ent.candidateRank) \(ent.name) \(ent.code)")
                                .font(.subheadline.bold()).foregroundColor(.white)
                            Text(ent.isFormalPick ? "正式精选" : "Top5观察")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background((ent.isFormalPick ? MimiTheme.accentBlue : MimiTheme.warnAmber).opacity(0.22))
                                .foregroundColor(ent.isFormalPick ? MimiTheme.accentBlue : MimiTheme.warnAmber)
                                .cornerRadius(4)
                            Spacer()
                            Text(String(format: "量化 %.1f分", ent.quantScore))
                                .font(.caption.bold().monospacedDigit())
                                .foregroundColor(ent.isFormalPick ? MimiTheme.stockUp : .white)
                        }

                        HStack {
                            Text(String(format: "现价 %.2f (%+.2f%%)", ent.price, ent.pctChg))
                                .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.pnlColor(ent.pctChg))
                            Spacer()
                            if let aiRep {
                                Button("查看AI研究(\(aiRep.researchMode))") {
                                    selectedJointReport = aiRep
                                }
                                .font(.caption2.bold())
                                .foregroundColor(MimiTheme.okGreen)
                            } else {
                                Text("未执行AI研究（默认量化分析）")
                                    .font(.caption2)
                                    .foregroundColor(MimiTheme.textMuted)
                            }
                        }

                        HStack(spacing: 8) {
                            Button("选择模型启动AI研究") {
                                manualTarget = ent
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(MimiTheme.accentBlue)
                            .foregroundColor(.white)
                            .cornerRadius(6)

                            Button("+ 自选") {
                                vm.addStockToWatchlist(code: ent.code, name: ent.name, source: "Top5观察池", autoCategory: .breakoutWatch)
                            }
                            .font(.caption2.bold())
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(MimiTheme.bgMain)
                            .foregroundColor(MimiTheme.accentBlue)
                            .cornerRadius(6)
                        }
                    }
                    .padding(10)
                    .background(MimiTheme.bgElevated)
                    .cornerRadius(8)
                }
            }
        }
        .cardStyle()
        .sheet(item: $manualTarget) { ent in
            ManualModelPickerSheet(
                title: "Top5 手动 AI 研究：\(ent.code) \(ent.name)",
                vm: vm,
                onConfirm: { models in
                    await vm.runManualTop5AIResearch(entity: ent, selectedModels: models)
                }
            )
        }
        .sheet(item: $selectedJointReport) { rep in
            JointResearchDetailSheet(report: rep)
        }
    }
}

private struct BackupWatchStructuredCard: View {
    let item: WatchlistItem
    @ObservedObject var vm: AppViewModel
    @State private var showModelPicker = false
    @State private var showReport: JointResearchReport? = nil

    var body: some View {
        let ent = vm.unifiedEntities.first { $0.code == item.code }
        let structured = ent.map { StructuredWatchConclusion.buildFromQuant(entity: $0) }
        let aiRep = vm.jointReports[item.code]

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(item.code) \(item.name)")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Text(String(format: "%.2f元 · 量化 %.1f分", item.price, item.score))
                    .font(.caption.bold().monospacedDigit())
                    .foregroundColor(MimiTheme.warnAmber)
            }

            if let sc = structured {
                VStack(alignment: .leading, spacing: 4) {
                    Text("技术面方向：\(sc.technicalDirection) · 实时确认：\(sc.realtimeConfirmed ? "已确认" : "未确认")")
                        .font(.caption2.bold())
                        .foregroundColor(sc.realtimeConfirmed ? MimiTheme.okGreen : MimiTheme.warnAmber)
                    Text("当前依据：\(sc.currentBasis.joined(separator: "；"))")
                        .font(.caption2).foregroundColor(.white)
                    Text("缺失条件：\(sc.missingConditions.joined(separator: "；"))")
                        .font(.caption2).foregroundColor(MimiTheme.textMuted)
                    Text("下一步观察：\(sc.nextWatchCondition)")
                        .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                    Text("当前操作建议：\(sc.actionAdvice)")
                        .font(.caption2.bold()).foregroundColor(.white)
                }
                .padding(8)
                .background(MimiTheme.bgMain)
                .cornerRadius(8)
            }

            HStack(spacing: 8) {
                Button("大模型分析") {
                    showModelPicker = true
                }
                .font(.caption2.bold())
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(MimiTheme.accentBlue)
                .foregroundColor(.white)
                .cornerRadius(6)

                if let aiRep {
                    Button("查看报告(\(aiRep.researchMode))") {
                        showReport = aiRep
                    }
                    .font(.caption2.bold())
                    .foregroundColor(MimiTheme.okGreen)
                }

                Spacer()
                Button("+ 自选") {
                    vm.addStockToWatchlist(code: item.code, name: item.name, source: "候补观察", autoCategory: .potentialWatch)
                }
                .font(.caption2.bold())
                .foregroundColor(MimiTheme.accentBlue)
            }
        }
        .cardStyle()
        .sheet(isPresented: $showModelPicker) {
            ManualModelPickerSheet(
                title: "候补观察大模型分析：\(item.code) \(item.name)",
                vm: vm,
                onConfirm: { models in
                    _ = await vm.runManualJointResearch(
                        code: item.code, name: item.name,
                        topic: "候补观察突破与确认条件分析",
                        selectedModels: models, forceRefresh: true
                    )
                }
            )
        }
        .sheet(item: $showReport) { rep in
            JointResearchDetailSheet(report: rep)
        }
    }
}

struct ManualModelPickerSheet: View {
    let title: String
    @ObservedObject var vm: AppViewModel
    let onConfirm: ([AIModelKind]) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<AIModelKind> = [.deepseek]
    @State private var isRunning = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(.white)
                Text("请选择一个或多个可用大模型（确认后才会调用真实 API）：")
                    .font(.caption)
                    .foregroundColor(MimiTheme.textMuted)

                let avail = vm.availableAIModels()
                ForEach(avail, id: \.kind) { item in
                    Button {
                        guard item.available else { return }
                        if chosen.contains(item.kind) { chosen.remove(item.kind) } else { chosen.insert(item.kind) }
                    } label: {
                        HStack {
                            Image(systemName: item.available ? (chosen.contains(item.kind) ? "checkmark.square.fill" : "square") : "xmark.circle")
                                .foregroundColor(item.available ? MimiTheme.accentBlue : MimiTheme.textMuted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.kind.displayName).font(.subheadline.bold()).foregroundColor(item.available ? .white : MimiTheme.textMuted)
                                Text(item.available ? "版本：\(item.reason)" : item.reason)
                                    .font(.caption2).foregroundColor(MimiTheme.textMuted)
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(MimiTheme.bgCard)
                        .cornerRadius(8)
                    }
                    .disabled(!item.available)
                }

                let validChosen = Array(chosen).filter { k in avail.first(where: { $0.kind == k })?.available == true }
                Button {
                    guard !validChosen.isEmpty else { return }
                    isRunning = true
                    Task {
                        await onConfirm(validChosen)
                        isRunning = false
                        dismiss()
                    }
                } label: {
                    HStack {
                        if isRunning { ProgressView().scaleEffect(0.8) }
                        Text(isRunning ? "正在调用模型..." : "确认启动研究（\(validChosen.count)个模型）")
                            .font(.subheadline.bold())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(validChosen.isEmpty ? MimiTheme.border : MimiTheme.accentBlue)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
                .disabled(validChosen.isEmpty || isRunning)

                Spacer()
            }
            .padding(16)
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct THSMomentumSection: View {
    @ObservedObject var vm: AppViewModel
    @State private var manualTarget: THSMomentumCandidate? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("同花顺主力异动策略")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                if let res = vm.thsMomentumResult {
                    Text(res.thsFeedAvailable ? "完全达标 \(res.fullMatchedCount) 只" : "基础初筛 \(res.basicMatchedCount) 只")
                        .font(.caption2.bold())
                        .foregroundColor(res.thsFeedAvailable ? MimiTheme.okGreen : MimiTheme.warnAmber)
                }
            }

            if let res = vm.thsMomentumResult {
                Text(res.thsFeedNote)
                    .font(.caption2)
                    .foregroundColor(res.thsFeedAvailable ? MimiTheme.textMuted : MimiTheme.warnAmber)

                ForEach(res.items.prefix(8)) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(item.code) \(item.name)")
                                .font(.caption.bold()).foregroundColor(.white)
                            if item.isDualHit {
                                Text("双策略命中")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(MimiTheme.stockUp.opacity(0.25))
                                    .foregroundColor(MimiTheme.stockUp)
                                    .cornerRadius(4)
                            }
                            Spacer()
                            Text(String(format: "¥%.2f (%+.2f%%)", item.price, item.pctChg))
                                .font(.caption2.bold().monospacedDigit())
                                .foregroundColor(MimiTheme.pnlColor(item.pctChg))
                        }
                        Text("流通市值 \(item.floatMvYi.map { String(format: "%.1f亿", $0) } ?? "--") · 增仓 \(item.mainInflowPct.map { String(format: "%.2f%%", $0) } ?? "未接入") · DDE \(item.ddeNetVolPct.map { String(format: "%.2f%%", $0) } ?? "未接入")")
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.textMuted)
                        HStack {
                            Text(item.thsDataAvailable ? item.secondaryNote : item.unavailableReason)
                                .font(.system(size: 10))
                                .foregroundColor(item.thsDataAvailable ? MimiTheme.okGreen : MimiTheme.warnAmber)
                            Spacer()
                            Button("手动AI研究") {
                                manualTarget = item
                            }
                            .font(.caption2.bold())
                            .foregroundColor(MimiTheme.accentBlue)
                        }
                    }
                    .padding(8)
                    .background(MimiTheme.bgMain)
                    .cornerRadius(8)
                }
            } else {
                Text("尚未执行同花顺主力异动扫描，点击上方「全市场扫描」或等待启动自动刷新。")
                    .font(.caption2)
                    .foregroundColor(MimiTheme.textMuted)
            }
        }
        .cardStyle()
        .sheet(item: $manualTarget) { item in
            ManualModelPickerSheet(
                title: "同花顺异动手动 AI 研究：\(item.code) \(item.name)",
                vm: vm,
                onConfirm: { models in
                    _ = await vm.runManualJointResearch(
                        code: item.code, name: item.name,
                        topic: "同花顺主力异动二次验证与短线买点分析",
                        selectedModels: models, forceRefresh: true
                    )
                }
            )
        }
    }
}

private struct Top5WatchDetailSheet: View {
    let rep: Top5WatchAIReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("#\(rep.marketRank) \(rep.name) \(rep.code)")
                                .font(.headline).foregroundColor(.white)
                            Spacer()
                            Text(rep.isFormalPick ? "正式精选(≥80)" : "观察股(未达80分)")
                                .font(.caption.bold())
                                .foregroundColor(rep.isFormalPick ? MimiTheme.accentBlue : MimiTheme.warnAmber)
                        }
                        Text("现价：\(String(format: "%.2f", rep.price)) 元 · 来源：\(rep.dataSource) (\(rep.dataTime))")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text("量化评分：\(String(format: "%.1f", rep.quantScore)) 分 · AI结论：\(rep.aiConclusion.rawValue)")
                            .font(.caption.bold()).foregroundColor(MimiTheme.okGreen)
                        Text("模型：\(rep.usedProvider) · \(rep.modelName) · \(rep.analyzedAt)\(rep.fromCache ? " [缓存]" : "")")
                            .font(.caption2).foregroundColor(MimiTheme.accentBlue)
                        if rep.didFailover && !rep.failoverNotice.isEmpty {
                            Text("⚠️ \(rep.failoverNotice)").font(.caption2).foregroundColor(MimiTheme.warnAmber)
                        }
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("量化与技术面摘要").font(.subheadline.bold()).foregroundColor(.white)
                        Text("趋势：\(rep.trendSummary)").font(.caption2).foregroundColor(.white)
                        Text("强弱：\(rep.shortTermStrength)").font(.caption2).foregroundColor(.white)
                        Text("量价资金：\(rep.volumeCapitalNote)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text("板块：\(rep.sectorNote)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                        Text("技术：\(rep.technicalSummary)").font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("AI 看多 / 看空与风险").font(.subheadline.bold()).foregroundColor(.white)
                        Text("看多：\(rep.bullReasons.joined(separator: "；"))").font(.caption2).foregroundColor(MimiTheme.stockUp)
                        Text("看空：\(rep.bearReasons.joined(separator: "；"))").font(.caption2).foregroundColor(MimiTheme.stockDown)
                        Text("风险：\(rep.mainRisks.joined(separator: "；"))").font(.caption2).foregroundColor(MimiTheme.warnAmber)
                    }
                    .cardStyle()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("交易计划（\(rep.holdCycle)）").font(.subheadline.bold()).foregroundColor(.white)
                        Text(String(format: "买入区间：%.2f ~ %.2f · 回踩参考：%.2f", rep.entryLow, rep.entryHigh, rep.pullbackPrice))
                            .font(.caption2.monospacedDigit()).foregroundColor(.white)
                        Text("突破触发：\(rep.breakoutCondition)").font(.caption2).foregroundColor(.white)
                        Text(String(format: "止损：%.2f · 止盈1：%.2f · 止盈2：%.2f · 盈亏比 %.1f:1", rep.stopLoss, rep.takeProfit1, rep.takeProfit2, rep.rewardRisk))
                            .font(.caption2.monospacedDigit()).foregroundColor(MimiTheme.accentBlue)
                        Text("建议仓位：\(rep.suggestedQty) 股 · 失效条件：\(rep.invalidCondition)")
                            .font(.caption2).foregroundColor(MimiTheme.textMuted)
                    }
                    .cardStyle()
                }
                .padding(16)
            }
            .background(MimiTheme.bgMain.ignoresSafeArea())
            .navigationTitle("Top5 观察股报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }
}
